extends RefCounted
## One World3D per region. M4 releases, transferred compounds, rocks and
## load-test boxes all contact the real building shapes in this world.
const Seam = preload("res://scripts/runtime/networked_gameplay/user1/user1_product_seam_gameplay_service.gd")
const Items = preload("res://scripts/runtime/networked_gameplay/m4/earth_regional_items.gd")
const Fragments = preload("earth_regional_fragments.gd")
var loose := preload("earth_loose_bodies.gd").new()
var role: String
var wire
var space
var hill
var buildings
var eyes := {}
var pages := []
var epochs := {}
var live := {}
var tokens := {}
var controlled := preload("earth_controlled_contacts.gd").new()
var active := true
var pending := false
var previous := {"op":"motion","rows":{}}


func setup(region: String,channel,objects,structures = null) -> void:
	buildings = structures
	role = region
	wire = channel
	space = objects
	space.solver_only = true
	space.regional = self


func crosses(p: Vector3) -> bool:
	var distance := Seam.range_distance(p.x,p.z)
	return distance>.12 if role=="B" else distance<-.12


func send(kind: String,data: Dictionary) -> void:
	wire.send({"op":kind,"data":data})


func observers() -> Dictionary:
	return eyes


func page(peer: String,packet: Dictionary,reliable: bool) -> bool:
	pages.append([peer,packet.duplicate(),reliable])
	return true


func _withdraw(token: int) -> void:
	if not live.has(token):
		return
	var row: Dictionary = live[token]
	var body: RigidBody3D = row.body
	if row.kind=="item":
		space.bodies.erase(row.id)
		space.soil.item_poses.erase(row.id)
		epochs.erase(row.id)
		tokens.erase(row.id)
	var center := body.position
	body.free()
	live.erase(token)
	space._wake(center,row.radius)
	space.support_removed.emit(center,row.radius)


func _insert(msg: Dictionary) -> void:
	var body: RigidBody3D
	var radius := 1.0
	if live.has(msg.token):
		if live[msg.token].epoch>=msg.epoch:
			return
		_withdraw(msg.token)
	if msg.kind=="item":
		if tokens.has(msg.id):
			_withdraw(tokens[msg.id])
		space._spawn(msg.id,msg.release)
		if not space.bodies.has(msg.id):
			wire.failed = true
			return
		var entry: Dictionary = space.bodies[msg.id]
		body = entry.body
		radius = entry.radius
		epochs[msg.id] = msg.epoch
		tokens[msg.id] = msg.token
		body.transform = msg.at
		space.project_body(msg.id)
		for key in Items.COUNTERS:
			entry[key] = msg[key]
	else:
		body = Fragments.make_body(msg.state)
		space.add_child(body)
		body.transform = msg.at
	body.linear_velocity = msg.velocity
	body.angular_velocity = msg.spin
	body.sleeping = msg.sleeping
	live[msg.token] = {"body":body,"epoch":msg.epoch,"id":msg.id,"kind":msg.kind,"radius":radius}


func _impulse(msg: Dictionary) -> void:
	if msg.has("rock"):
		if hill!=null and hill.h.revision==msg.revision and hill.bodies.has(msg.rock):
			space._push_round(hill.bodies[msg.rock],msg.direction,msg.mass,msg.speed,msg.point)
		return
	var row: Dictionary = live.get(msg.token,{})
	if row.get("epoch")==msg.epoch and row.kind=="item" and not row.body.freeze:
		space.apply_hit({"target":"item","point":msg.point,"id":row.id},
			msg.direction,msg.damage,msg.mass,msg.speed)


func command(msg: Dictionary) -> void:
	match msg.op:
		"insert":
			_insert(msg)
		"withdraw":
			if live.get(msg.token,{}).get("epoch")==msg.epoch:
				_withdraw(msg.token)
		"impulse":
			_impulse(msg)
		"motion_ack":
			pending = false
		"hill":
			if hill==null:
				hill = preload("hill/hill_session.gd").new()
				hill.setup(space.soil,space)
			var before: Dictionary = hill._copy()
			if not hill._decode(msg.data):
				wire.failed = true
				return
			hill._publish(space.soil,before)
			for body in hill.bodies.values():
				body.sleeping = false
		"context":
			eyes = msg.eyes
			if msg.has("actors"):
				controlled.next = {"stamp":msg.stamp,"rows":msg.actors}
			for packet in msg.get("terrain",[]):
				if not space.soil.receive(packet):
					wire.failed = true
					return
			if space.station!=null:
				if msg.has("mask"):
					space.station.sync(msg.mask)
				if msg.has("fixtures"):
					space.station.apply_damage(msg.fixtures)
			wire.send({"op":"seen"})
		"launch":
			if msg.generation!=loose.generation or msg.first!=loose.next_batch*loose.COUNT:
				wire.failed = true
				return
			loose.next_batch += 1
			loose.launch(self,msg.first,msg.pos,msg.yaw,msg.mode,msg.pitch)
		"batch","clear","loose":
			loose.accept(self,msg.op,msg.data)
		"pages_ack":
			loose.can_publish = true
		_:
			wire.failed = true


func _sample(entry: Dictionary) -> Dictionary:
	var body: RigidBody3D = entry.body
	var row := {"epoch":entry.epoch,"at":body.transform,"velocity":body.linear_velocity,
		"spin":body.angular_velocity,"sleeping":body.sleeping}
	if entry.kind=="item":
		row["pose"] = space.soil.item_poses[entry.id]
		for key in Items.COUNTERS:
			row[key] = space.bodies[entry.id][key]
	return row


func _motion() -> void:
	var rows := {}
	for token in live:
		var entry: Dictionary = live[token]
		rows[token] = entry.leaving if entry.has("leaving") else _sample(entry)
	var msg := {"op":"motion","rows":rows}
	if hill!=null:
		msg["revision"] = hill.h.revision
		msg["rocks"] = {}
		for id in hill.bodies:
			var b = hill.bodies[id]
			msg.rocks[id] = [b.transform,b.linear_velocity,b.angular_velocity,b.sleeping,b.contacts,b.rock_contacts]
	if msg!=previous or not controlled.impacts.is_empty():
		previous = msg.duplicate()
		if not controlled.impacts.is_empty():
			msg["impacts"] = controlled.impacts
			controlled.impacts = {}
		wire.send(msg)
		pending = true


func _wake_cubes() -> void:
	var rest := loose.rest
	for entry in live.values():
		rest.approach(entry.body)
	for entry in controlled.bodies.values():
		rest.approach(entry.body)
	if hill!=null:
		for body in hill.bodies.values():
			rest.approach(body)
	if buildings!=null:
		for home in buildings.houses:
			for group in home.moving:
				rest.approach(group.body)
		for tower in buildings.towers.models:
			for group in tower.debris.active:
				rest.approach(group.body)


func step(points: Array) -> void:
	if not active:
		return
	controlled.step(space)
	if not loose.rest.parked.is_empty():
		_wake_cubes()
	loose.step(self,points)
	if not pages.is_empty():
		wire.send({"op":"pages","pages":pages})
		pages.clear()
		loose.can_publish = false
	var transfer := false
	for entry in live.values():
		var body: RigidBody3D = entry.body
		if entry.has("leaving"):
			transfer = true
			continue
		var pos := body.position
		if entry.kind=="item":
			if not space.soil.item_poses.has(entry.id):
				continue
			pos = space.soil.item_poses[entry.id].origin
		else:
			points.append(pos)
			if entry.kind=="vehicle":
				pos = space.soil.map.inverse(pos)
				var up: Vector3 = space.soil.map.basis(pos.x,pos.z).y
				if (up+body.constant_force.normalized()).length_squared()>1e-12:
					body.constant_force = -up*9.81*body.mass
		if crosses(pos):
			# Preserve the exact last step while M3 orders the lease change.
			entry["leaving"] = _sample(entry)
			body.freeze = true
			body.collision_layer = 0
			body.collision_mask = 0
			transfer = true
	if not pending and (transfer or space._frame%3==0):
		_motion()


func metrics() -> Dictionary:
	return {"loose":loose.bodies.size(),"resting_cubes":loose.rest.parked.size(),"batches":loose.publications,"packets":loose.packets,
		"publish_us":loose.publish_us,"dynamic_items":tokens.size(),"dynamic_fragments":live.size()-tokens.size(),
		"controlled":controlled.bodies.size(),"pid":OS.get_process_id(),
		"active":int(Performance.get_monitor(Performance.PHYSICS_3D_ACTIVE_OBJECTS))}
