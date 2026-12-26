extends RefCounted
## M3 drives the controls. The worker advances finite-mass contact bodies
## between samples and returns only the velocity change from local contacts.
const Car = preload("res://scripts/research/vehicles/earth_kart.gd")
const Move = preload("res://scripts/runtime/networked_gameplay/services/player_movement_service.gd")
const Export = preload("earth_fragment_export.gd")
const Fragments = preload("earth_regional_fragments.gd")
const MAX_AGE_MS := 300
var bodies := {}
var impacts := {}
var hulls := {}
var next := {}
var stamp := -1
var expires := -1


static func _car_key(regions,car) -> Array:
	return [regions.car_epochs.get(car.rig.vehicle,0),car.epoch,car.rig.impacts.size(),car.rig.grid_revision]


static func _player_key(regions,id: String) -> Array:
	return [regions.generations.get(id,0),regions.bindings[id].peer]


static func sample(regions,map,known: Dictionary) -> Dictionary:
	var rows := {}
	var seated := {}
	for car in regions._cars():
		seated[car.driver] = true
		if not regions.owns_car(car):
			continue
		var rig = car.rig
		var s: Dictionary = rig.state
		var at := Car.Road.surface(map,s)
		var local_pose := Car.pose(s)
		local_pose.origin = Vector3.UP*local_pose.origin.y
		var v := Car.velocity(s)
		var key := _car_key(regions,car)
		var row := {"key":key,"kg":rig.driving_mass(),"vehicle":true,
			"at":at*local_pose.translated_local(rig.model.groups[0].center),
			"axes":at.basis,"velocity":at.basis*Vector3(v.x,0,v.y)}
		if known.get(rig.vehicle)!=key:
			known[rig.vehicle] = key
			row["shapes"] = Export.shapes_of(rig.main)
			for mounted in rig.mounts.values():
				var local: Vector3 = mounted.at-rig.model.groups[0].center
				row.shapes.append([Transform3D(Basis.IDENTITY,local),mounted.size])
		rows[rig.vehicle] = row
	for id in regions.bindings:
		if seated.has(id) or not regions._live(id) or not regions.owns(id):
			continue
		var row: Dictionary = regions.host._service.get_player(id)
		if not row.get("connected",false):
			continue
		var p: Dictionary = row.position
		var v: Dictionary = row.velocity
		var axes: Basis = map.basis(p.x,p.z)
		rows[id] = {"key":_player_key(regions,id),"kg":80.0,"axes":axes,
			"at":Transform3D(axes,map.point(p.x,p.y+.9,p.z)),"velocity":axes*Vector3(v.x,v.y,v.z)}
	return rows


static func apply(regions,rows: Dictionary) -> void:
	var now := Time.get_ticks_msec()
	for id in rows:
		var row: Dictionary = rows[id]
		if now-row.stamp>MAX_AGE_MS:
			continue
		var dv: Vector2 = row.delta
		var seated := false
		for car in regions._cars():
			if car.driver==id:
				seated = true
			if car.rig.vehicle!=id or not regions.owns_car(car) or row.key!=_car_key(regions,car):
				continue
			var s: Dictionary = car.rig.state
			if car.driver.is_empty():
				# The parked controller has no drive ticks to consume a velocity.
				var moved := s.duplicate()
				Car.Road.move(moved,dv.limit_length(2.)*.05)
				var at := Car.pose(moved).origin
				if Move.clear_of_walls(at,1.65,Vector2.ONE)==at:
					s.x = moved.x
					s.z = moved.z
					s.h = moved.h
			else:
				var local := dv.rotated(s.h)
				s.s = clampf(s.s+local.x,-7,14)
				s.side = clampf(s.side+local.y,-14,14)
			car.rig.show_state(s)
			car.dirty = true
			regions.due = 0
		if seated or not regions._live(id) or not regions.owns(id) or row.key!=_player_key(regions,id):
			continue
		# Apply knockback to the current pose, never rewind input or replay
		# the worker's old position after a handoff or a long physics step.
		var pose: Dictionary = regions._pose(id)
		var p: Dictionary = pose.position
		var before := Vector3(p.x,p.y,p.z)
		var shift := Vector3(dv.x,0,dv.y).limit_length(3.)*.05
		var after := Move.slide_walls(before,before+shift)
		pose.position = {"x":after.x,"y":after.y,"z":after.z}
		if regions.host._service.project_earth_motion(id,pose,true):
			regions.host._movement_snapshot_dirty = true


func _spawn(space,id: String,row: Dictionary) -> RigidBody3D:
	var body := RigidBody3D.new()
	body.mass = row.kg
	body.gravity_scale = 0
	body.lock_rotation = true
	body.linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	body.collision_layer = 1
	body.collision_mask = 1
	body.contact_monitor = true
	body.max_contacts_reported = 16
	if row.get("vehicle",false):
		Fragments.add_shapes(body,hulls[id])
	else:
		var shape := CollisionShape3D.new()
		var capsule := CapsuleShape3D.new()
		capsule.height = 1.76
		capsule.radius = .32
		shape.shape = capsule
		body.add_child(shape)
	body.transform = row.at
	space.add_child(body)
	# The driving and walking controllers already resolve terrain support.
	body.add_collision_exception_with(space.ground)
	# Driving resolves car pairs. Walking resolves vehicle support and pushes.
	# Applying a second worker impulse can move a parked car away from a
	# walking player. Keep contacts with loose bodies and between pedestrians.
	for other in bodies.values():
		if row.get("vehicle",false) or other.vehicle:
			body.add_collision_exception_with(other.body)
	return body


func step(space) -> void:
	var now := Time.get_ticks_msec()
	for id in bodies.keys():
		var entry: Dictionary = bodies[id]
		var body: RigidBody3D = entry.body
		if (not next.is_empty() and next.rows.get(id,{}).get("key")!=entry.key) or (next.is_empty() and now>expires):
			body.free()
			bodies.erase(id)
			impacts.erase(id)
			continue
		var dv: Vector3 = entry.axes.transposed()*(body.linear_velocity-entry.velocity)
		entry.velocity = body.linear_velocity
		var delta := Vector2(dv.x,dv.z)
		if delta.length_squared()<.0001:
			continue
		for other in body.get_colliding_bodies():
			if other is RigidBody3D and not other.freeze:
				var hit: Dictionary = impacts.get(id,{"stamp":stamp,"key":entry.key,"delta":Vector2.ZERO})
				hit.delta += delta
				impacts[id] = hit
				break
	if next.is_empty():
		return
	stamp = next.stamp
	expires = now+MAX_AGE_MS
	for id in next.rows:
		var row: Dictionary = next.rows[id]
		if row.has("shapes"):
			hulls[id] = row.shapes
		if not bodies.has(id):
			bodies[id] = {"key":row.key,"body":_spawn(space,id,row),"vehicle":row.get("vehicle",false)}
		var entry: Dictionary = bodies[id]
		var body: RigidBody3D = entry.body
		if body.transform!=row.at:
			body.transform = row.at
		body.linear_velocity = row.velocity
		entry.velocity = row.velocity
		entry.axes = row.axes
	next = {}
