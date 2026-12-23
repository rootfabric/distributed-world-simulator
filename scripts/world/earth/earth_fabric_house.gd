extends "res://scripts/research/fabric_planet/house.gd"
## Earth coupling. The FABRIC house owns support paths, the bonded material
## graph owns cracks inside a falling pier. Debris keeps its original part IDs.
const Bonds = preload("res://scripts/research/fabric_planet/fracture_graph.gd")
const Masonry = preload("res://scripts/research/fabric_planet/masonry_slab.gd")
var broken_joints := 0


# Filling a pit must not leave compacted colliders under the new plane.
# Free affected clusters and let the same solver settle their original IDs.
func lift_buried_debris(previous: Dictionary) -> bool:
	const Soil = preload("res://scripts/world/earth/earth_excavation.gd")
	var lift := 0.0
	var unpacked := false
	var buried: Array[RigidBody3D] = []
	for id in clusters.keys():
		if not clusters.has(id):
			continue
		var c: Dictionary = clusters[id]
		if id != c.ids[0]:
			continue
		var bounds: AABB = c.at * AABB(-c.dims*0.5,c.dims)
		if bounds.position.y < -0.015 and Soil.overlaps_cut(transform*bounds,previous):
			_unpack(c,-1,Vector3.ZERO,false)
			unpacked = true
	for group in moving:
		var box: AABB = group.body.transform * AABB(-group.dims*0.5,group.dims)
		if box.position.y < -0.015 and Soil.overlaps_cut(transform*box,previous):
			buried.append(group.body)
			lift = maxf(lift,-box.position.y)
	# Keep the relative offsets within the buried pile. Already airborne
	# sections keep their original motion, including during a collapse.
	for body in buried:
		body.position.y += lift + 0.02
		body.sleeping = false
	return unpacked or not buried.is_empty()


# A second pick strike crushes a detached part. Split a moving group
# around that one ID, preserving the velocity field of its neighbours.
func crush(id: int) -> void:
	hits += 1
	last_hit = id
	if clusters.has(id):
		_scatter(id,Vector3.ZERO,true)
		return
	for group in moving:
		if id not in group.ids:
			continue
		var remaining := []
		for i in group.ids.size():
			if group.ids[i] != id:
				remaining.append([i])
		taken[id] = true
		_split(group,remaining)
		_compile()
		return


func _spawn(ids: Array, loose_pose = null, kick := Vector3.ZERO) -> void:
	super._spawn(ids,loose_pose,kick)
	moving.back().body.physics_material_override = pile.physics_material_override
	if ids.size() < 2:
		return
	var group: Dictionary = moving.back()
	group.body.max_contacts_reported = 12
	group.body.contact_monitor = true
	group.prior = group.body.linear_velocity
	var graph := Bonds.new()
	var dims := plan.size[ids[0]]
	for i in ids.size():
		var p := Vector3.UP * Plan.H * (i - (ids.size()-1)*0.5)
		graph.add_part(p,plan.kg[ids[i]])
		if i:
			graph.connect_parts(i-1,i,p-Vector3.UP*Plan.H*0.5,Vector3.UP,
				dims.x*dims.z,Masonry.MORTAR)
	group.joints = graph


func _contacts() -> void:
	super._contacts()
	# Process only the bodies present at the start of the tick. New islands
	# inherit the pre-split rigid velocity field and cannot fracture twice here.
	for group in moving.duplicate():
		if not group.has("joints"):
			continue
		var body: RigidBody3D = group.body
		var previous: Vector3 = group.prior
		group.prior = body.linear_velocity
		if body.get_contact_count() == 0 or previous.length_squared() < 4.0:
			continue
		var lost_speed2 := previous.length_squared() - body.linear_velocity.length_squared()
		if lost_speed2 <= 0.0:
			continue
		# Only a fraction of the dissipated energy opens a mortar joint.
		# Apply it to the leading course, in the coordinates of the material.
		var axis := body.basis.transposed()*previous.normalized()
		var graph: Bonds = group.joints
		var end := 0 if axis.y < 0.0 else graph.parts.size()-1
		var crack := graph.load_front(range(graph.parts.size()),graph.parts[end].center,
			axis,0.5*body.mass*lost_speed2*0.35,end)
		if crack.get("severed",0) > 0:
			broken_joints += crack.severed
			_split(group,crack.groups)


func _split(group: Dictionary, islands: Array) -> void:
	var body: RigidBody3D = group.body
	moving.erase(group)
	for indices in islands:
		indices.sort()
		var ids := []
		for index in indices:
			ids.append(group.ids[index])
		var first: Transform3D = group.local[indices.front()]
		var last: Transform3D = group.local[indices.back()]
		var center := (first.origin+last.origin)*0.5
		var at := body.transform.translated_local(center)
		var offset := at.origin - body.position
		_spawn(ids,at,body.linear_velocity+body.angular_velocity.cross(offset))
		var child: Dictionary = moving.back()
		child.body.angular_velocity = body.angular_velocity
		for j in indices.size():
			child.local[j] = Transform3D(Basis.IDENTITY,group.local[indices[j]].origin-center)
	body.free()
