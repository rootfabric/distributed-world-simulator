extends RefCounted
## Independent of the test cassette. No timeout or deletion of actual rubble.
## B forwards exports from its structural solver. Returns land in B's item
## world as free compounds, with no reattachment to the original building.
var channel_name := "fragments"
var generation := 0
var bodies := {}
var leases := {}
var due := 0


func clear() -> void:
	for entry in bodies.values():
		entry.body.free()
	bodies.clear()
	leases.clear()


func export_from_building(owner, rows: Array, reset: bool) -> void:
	if reset:
		generation += 1
		clear()
		publish(owner,[],true)
	owner.send("fragments",{"generation":generation,"rows":rows})


func accept(owner,data: Dictionary) -> void:
	if data.generation < generation:
		return
	if data.generation > generation:
		generation = data.generation
		clear()
		publish(owner,[],true)
	var updates := []
	for row in data.rows:
		if bodies.has(row.id) or leases.get(row.id,0) >= row.epoch:
			continue
		var body := make_body(row)
		body.freeze = owner.space.query_only
		owner.space.add_child(body)
		leases[row.id] = row.epoch
		bodies[row.id] = {"state":row,"body":body,"asleep":body.sleeping}
		updates.append(_base(bodies[row.id]))
	if not updates.is_empty():
		publish(owner,updates,true)


func _base(entry: Dictionary) -> Array:
	var state: Dictionary = entry.state
	return [state.id,state.epoch,entry.body.transform,state.shapes,state.tint]


func join(owner,peer: String) -> void:
	if not bodies.is_empty():
		publish(owner,bodies.values().map(_base),true,peer)


func _crosses(owner,point: Vector3) -> bool:
	return owner.crosses(point)


func step(owner,points: Array) -> void:
	if bodies.is_empty():
		return
	var now := Time.get_ticks_msec()
	var moves := []
	var rest := []
	var rows := []
	for id in bodies.keys():
		var entry: Dictionary = bodies[id]
		var body: RigidBody3D = entry.body
		if _crosses(owner,body.position):
			var state: Dictionary = entry.state
			state.epoch += 1
			state.at = body.transform
			state.velocity = body.linear_velocity
			state.spin = body.angular_velocity
			state.sleeping = body.sleeping
			rows.append(state)
			body.free()
			bodies.erase(id)
			continue
		points.append(body.position)
		if entry.asleep != body.sleeping:
			entry.asleep = body.sleeping
			rest.append(_base(entry))
		elif not body.sleeping and now >= due:
			moves.append([id,leases[id],body.transform])
	if not rows.is_empty():
		owner.send(channel_name,{"generation":generation,"rows":rows})
	if not moves.is_empty():
		publish(owner,moves,false)
		due = now+75
	if not rest.is_empty():
		publish(owner,rest,true)


func publish(owner,rows: Array,reliable: bool,peer := "") -> void:
	var host = owner.regions.host
	if host._peer_to_player.is_empty():
		return
	var channel = host.RealtimeChannelPolicy.RESYNC if reliable else host.RealtimeChannelPolicy.SNAPSHOT
	var delivery := "RELIABLE_ORDERED" if reliable else "UNRELIABLE_SEQUENCED"
	var batch := 32 if reliable else 3
	for first in range(0,maxi(rows.size(),1),batch):
		var blob := Marshalls.raw_to_base64(var_to_bytes(rows.slice(first,first+batch)))
		for target in host._peer_to_player:
			if peer.is_empty() or peer == target:
				host._send_on_channel(target,"EARTH_FRAGMENTS",{"generation":generation,"blob":blob},channel,delivery)


static func add_shapes(body: RigidBody3D,shapes: Array) -> void:
	for spec in shapes:
		var col := CollisionShape3D.new()
		if spec[1] is Vector3:
			var box := BoxShape3D.new()
			box.size = spec[1]
			col.shape = box
		else:
			var hull := ConvexPolygonShape3D.new()
			hull.points = spec[1]
			col.shape = hull
		col.transform = spec[0]
		body.add_child(col)


static func make_body(row: Dictionary) -> RigidBody3D:
	var body := RigidBody3D.new()
	add_shapes(body,row.shapes)
	body.set_meta("earth_pile",true)
	body.mass = row.kg
	body.linear_damp = row.linear
	body.angular_damp = row.angular
	body.gravity_scale = 0
	body.constant_force = Vector3.DOWN*9.81*body.mass
	body.continuous_cd = true
	body.transform = row.at
	body.linear_velocity = row.velocity
	body.angular_velocity = row.spin
	body.sleeping = row.sleeping
	return body
