extends RefCounted
## M4 decides which bodies exist. M3 keeps frozen geometry for local ray
## queries and durable projections. Only the regional worker integrates.
const Items = preload("res://scripts/runtime/networked_gameplay/m4/earth_regional_items.gd")
var owner
var link
var known := {}
var rock_revision := -1


func setup(items,physics) -> void:
	owner = items
	link = physics
	items.space.query_only = true
	link.dynamics.connect(_receive)


func close() -> void:
	link.dynamics.disconnect(_receive)
	owner = null
	link = null


func _register(live: Dictionary,kind: String,id,entry: Dictionary,epoch: int) -> void:
	var body: RigidBody3D = entry.body
	var token := body.get_instance_id()
	live[token] = true
	if known.get(token,{}).get("epoch")==epoch:
		return
	var spec := {"op":"insert","kind":kind,"id":id,"token":token,"epoch":epoch,
		"at":body.transform,"velocity":body.linear_velocity,"spin":body.angular_velocity,
		"sleeping":body.sleeping}
	if kind=="item":
		spec["release"] = entry.release
		for key in Items.COUNTERS:
			spec[key] = entry[key]
	else:
		spec["state"] = entry.state
	known[token] = {"id":id,"epoch":epoch,"kind":kind}
	link.command(spec)


func sync() -> void:
	var live := {}
	for id in owner.space.bodies:
		if not owner.remote.has(id):
			_register(live,"item",id,owner.space.bodies[id],owner.epochs.get(id,0))
	for id in owner.fragments.bodies:
		var entry: Dictionary = owner.fragments.bodies[id]
		_register(live,"fragment",id,entry,entry.state.epoch)
	for id in owner.parts.bodies:
		var entry: Dictionary = owner.parts.bodies[id]
		_register(live,"vehicle",id,entry,entry.state.epoch)
	for token in known.keys():
		if not live.has(token):
			link.command({"op":"withdraw","token":token,"epoch":known[token].epoch})
			known.erase(token)
	if owner.role=="B":
		var hill = owner.regions.host._hill
		if hill.h.revision!=rock_revision:
			rock_revision = hill.h.revision
			link.command({"op":"hill","data":hill._encode()})


func hit(contact: Dictionary,direction: Vector3,damage: int,mass: float,speed: float) -> void:
	var msg := {"op":"impulse","point":contact.point,"direction":direction,
		"damage":damage,"mass":mass,"speed":speed}
	if contact.target=="rock":
		msg["rock"] = contact.body.key
		msg["revision"] = rock_revision
	else:
		sync()
		msg["token"] = owner.space.bodies[contact.id].body.get_instance_id()
		msg["epoch"] = owner.epochs[contact.id]
	link.command(msg)


func _receive(msg: Dictionary) -> void:
	if msg.op!="motion":
		return
	link.command({"op":"motion_ack"})
	if msg.has("impacts"):
		preload("earth_controlled_contacts.gd").apply(owner.regions,msg.impacts)
	for token in msg.rows:
		var row: Dictionary = msg.rows[token]
		var key: Dictionary = known.get(token,{})
		if key.get("epoch")!=row.epoch:
			continue
		var id = key.id
		var item: bool = key.kind=="item"
		if item and (owner.remote.has(id) or owner.epochs.get(id)!=row.epoch):
			continue
		var entries: Dictionary = owner.space.bodies if item else owner.fragments.bodies
		if key.kind=="vehicle":
			entries = owner.parts.bodies
		var entry: Dictionary = entries.get(id,{})
		if entry.is_empty() or entry.body.get_instance_id()!=token:
			continue
		var body: RigidBody3D = entry.body
		body.transform = row.at
		body.linear_velocity = row.velocity
		body.angular_velocity = row.spin
		body.sleeping = row.sleeping
		if item:
			for field in Items.COUNTERS:
				entry[field] = row[field]
			owner.space.soil.item_poses[id] = row.pose
	if owner.role=="B" and msg.get("revision",-1)==owner.regions.host._hill.h.revision:
		var hill = owner.regions.host._hill
		for id in msg.rocks:
			if not hill.bodies.has(id):
				continue
			var body = hill.bodies[id]
			var state: Array = msg.rocks[id]
			body.transform = state[0]
			body.linear_velocity = state[1]
			body.angular_velocity = state[2]
			body.sleeping = state[3]
			body.contacts = state[4]
			body.rock_contacts = state[5]
