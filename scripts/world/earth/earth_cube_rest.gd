extends RefCounted
## Godot puts an entire contact island to sleep at once. A single sliding
## box can keep thousands of supported neighbours in the constraint solver.
## Retain the exact shape at rest. Only ground-rooted chains qualify.
const INTERVAL := 6
const QUIET := 12
const REST_LAYER := 1<<20
var parked := {}
var above := {}
var wake := {}
var probe := PhysicsShapeQueryParameters3D.new()
var sensor := BoxShape3D.new()
var bounds := AABB()
var frame := 0
var terrain


func setup(space,box: Vector3) -> void:
	terrain = space.ground
	sensor.size = box+Vector3.ONE*.06
	probe.collision_mask = REST_LAYER
	space.soil.rebuilt.connect(_terrain_changed)


func _terrain_changed(changed: Dictionary) -> void:
	# Only invalidate roots that touch a rebuilt terrain tile.
	for id in above.get(-1,{}):
		var point: Vector3 = parked[id].body.position
		var lo: Vector3i = terrain.Field.tile_of(point-Vector3.ONE*.5)
		var hi: Vector3i = terrain.Field.tile_of(point+Vector3.ONE*.5)
		for x in range(lo.x,hi.x+1):
			for y in range(lo.y,hi.y+1):
				for z in range(lo.z,hi.z+1):
					if changed.has(Vector3i(x,y,z)):
						wake[id] = true


func clear() -> void:
	parked.clear()
	above.clear()
	wake.clear()


# Wake on the *next* pose, before contact. Only the dormant shapes
# have the additional query bit. Their normal collision layer stays on.
func _probe(at: Transform3D,rid: RID) -> void:
	probe.transform = at
	probe.shape_rid = rid
	for hit in terrain.get_world_3d().direct_space_state.intersect_shape(probe,32):
		var body: Node = hit.collider
		if body.has_meta("earth_cube"):
			wake[body.get_meta("earth_cube")] = true


func approach(body: RigidBody3D) -> void:
	if body.freeze or body.sleeping:
		return
	var v := body.linear_velocity
	var w := body.angular_velocity
	if v.length_squared()<.0004 and w.length_squared()<.001:
		return
	var at := body.global_transform
	at.origin += v/60.
	if w.length_squared()>.001:
		at.basis = Basis(w.normalized(),w.length()/60.)*at.basis
	for shape in body.get_children():
		if shape is CollisionShape3D and not shape.disabled and shape.shape!=null:
			var pose: Transform3D = at*shape.transform
			if shape.shape is BoxShape3D:
				var size: Vector3 = shape.shape.size
				if not (pose*AABB(-size*.5,size)).intersects(bounds.grow(v.length()/60.)):
					continue
			_probe(pose,shape.shape.get_rid())
			# Continuous collision detection can already shorten the last
			# step before contact. Release its target one step earlier.
			if body.continuous_cd:
				pose.origin += v/60.
				_probe(pose,shape.shape.get_rid())


func _incoming(body: RigidBody3D) -> void:
	if parked.is_empty() or body.linear_velocity.length_squared()<1.:
		return
	var at := body.transform
	at.origin += body.linear_velocity/60.
	if bounds.has_point(at.origin):
		_probe(at,sensor.get_rid())


func _release(id: int) -> void:
	if not parked.has(id):
		return
	var entry: Dictionary = parked[id]
	parked.erase(id)
	above[entry.base].erase(id)
	var body: RigidBody3D = entry.body
	body.collision_layer &= ~REST_LAYER
	body.freeze = false
	body.sleeping = false
	entry.erase("quiet")
	for upper in above.get(id,{}).keys():
		_release(upper)
	above.erase(id)


func flush() -> void:
	for id in wake:
		_release(id)
	wake.clear()


func _bearing(body: RigidBody3D) -> int:
	var state := PhysicsServer3D.body_get_direct_state(body.get_rid())
	if state==null:
		return -2
	for i in state.get_contact_count():
		if state.get_contact_local_normal(i).y<.45:
			continue
		var other := state.get_contact_collider_object(i)
		if other==terrain:
			return -1
		if is_instance_valid(other) and other.has_meta("earth_cube"):
			var base: int = other.get_meta("earth_cube")
			if parked.has(base) and other.position.y<body.position.y:
				return base
	return -2


func sample(id: int,entry: Dictionary) -> void:
	var body: RigidBody3D = entry.body
	_incoming(body)
	if (frame+id)%INTERVAL:
		return
	if body.linear_velocity.length_squared()>.04 or body.angular_velocity.length_squared()>.16:
		entry.erase("quiet")
		return
	if not entry.has("quiet") or body.position.distance_squared_to(entry.anchor)>.000225 or body.quaternion.angle_to(entry.rotation)>.06:
		entry.quiet = frame
		entry.anchor = body.position
		entry.rotation = body.quaternion
		return
	if frame-entry.quiet<QUIET:
		return
	var base := _bearing(body)
	if base==-2:
		return
	entry.base = base
	if not above.has(base):
		above[base] = {}
	above[base][id] = true
	parked[id] = entry
	body.linear_velocity = Vector3.ZERO
	body.angular_velocity = Vector3.ZERO
	body.sleeping = true
	body.freeze = true
	body.collision_layer |= REST_LAYER
	var region := AABB(body.position-Vector3.ONE,Vector3.ONE*2.)
	bounds = region if parked.size()==1 else bounds.merge(region)
