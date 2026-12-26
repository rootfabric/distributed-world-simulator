extends RefCounted
## The item graph commits existence once. Each release has one moving writer.
## B keeps only a query collider while A owns a world item. Private messages
## are ordered, so a revoke always precedes a later release on that stream.
const Space = preload("res://scripts/world/earth/earth_fabric_space.gd")
const Ground = preload("res://scripts/world/earth/earth_terrain_collider.gd")
const COUNTERS := ["terrain","wall","debris","other","strikes","quiet","anchor","stack"]
var regions
var physics
var role: String
var space: Space
var epochs := {}
var remote := {}
var received := 0
var sent := 0
var auth := preload("res://scripts/world/earth/earth_reset.gd").new()
var fragments := preload("res://scripts/world/earth/earth_regional_fragments.gd").new()
var parts := preload("res://scripts/world/earth/earth_vehicle_fragments.gd").new()
var loose = preload("res://scripts/world/earth/earth_loose_bodies.gd").new()


func setup(link, existing) -> void:
	regions = link
	role = link.role
	space = existing
	if space == null:
		var ground := Ground.new()
		link.host.add_child(ground)
		ground.setup()
		ground.set_meta("ground",true)
		space = Space.new()
		link.host.add_child(space)
		space.setup(link.host._earth_soil,ground)
		space.soil.rebuilt.connect(_rebuild)
		space.changed.connect(_publish_local)
	space.regional = self


func close() -> void:
	if physics!=null:
		physics.close()
	space.regional = null
	regions = null


func _publish_local(packet: Dictionary) -> void:
	# Client-side A projections keep moving even during a B stall.
	var host = regions.host
	for peer in host._peer_to_player:
		host._send_on_channel(peer,"EARTH_A_ITEMS",packet,host.RealtimeChannelPolicy.SNAPSHOT,"UNRELIABLE_SEQUENCED")


func _rebuild(updated: Dictionary) -> void:
	space.ground.rebuild(updated,space.soil.tiles)


func crosses(p: Vector3, margin := 0.12) -> bool:
	var distance: float = regions.host._service.range_distance(p.x,p.z)
	return distance > margin if role == "B" else distance < -margin


func send(kind: String, data: Dictionary) -> void:
	regions.wire.send({"op":"m4","kind":kind,"data":data})


func revoke(id: String) -> void:
	if remote.has(id):
		send("remove",{"id":id,"epoch":epochs[id]})
		remote.erase(id)
	epochs[id] = epochs.get(id,0)+1


func release_item(id: String) -> void:
	epochs[id] = epochs.get(id,0)+1
	if regions.ready and not regions.wire.failed and crosses(space.bodies[id].release.at.origin,0.0):
		_offer(id)


func graph_changed(changes: Dictionary,local: bool,releases: Dictionary) -> Dictionary:
	# A drop on A is born there even while B is suspended. A shadow on B
	# participates only in ray queries, never in integration.
	var world: Dictionary = regions.graph.graph.earth_world_items()
	var created := {}
	for id in changes:
		if not world.has(id):
			if space.bodies.has(id):
				_erase(id)
				remote.erase(id)
				epochs[id] = epochs.get(id,0)+1
			continue
		if role=="A" and local and not space.bodies.has(id):
			space._spawn(id,world[id])
			epochs[id] = epochs.get(id,0)+1
			created[id] = epochs[id]
		elif role=="B" and not local and releases.has(id):
			if space.bodies.has(id):
				_erase(id)
			space._spawn(id,world[id])
			epochs[id] = releases[id]
			_shadow(id)
		elif space.bodies.has(id):
			space.update_release(id, world[id])
	return created


func _shadow(id: String) -> void:
	var entry: Dictionary = space.bodies[id]
	var body: RigidBody3D = entry.body
	remote[id] = true
	body.freeze = true
	body.collision_mask = 0
	body.collision_layer = 2
	body.contact_monitor = false
	space.soil.item_poses[id] = space.soil.item_poses.get(id,entry.release.at)


func _erase(id: String) -> void:
	var entry: Dictionary = space.bodies[id]
	var center: Vector3 = entry.body.position
	entry.body.free()
	space.bodies.erase(id)
	space.soil.item_poses.erase(id)
	space._wake(center,entry.radius)


func _offer(id: String) -> void:
	var entry: Dictionary = space.bodies[id]
	var body: RigidBody3D = entry.body
	var state := {"id":id,"epoch":epochs[id]+1,"release":entry.release,"at":body.transform,
		"velocity":body.linear_velocity,"spin":body.angular_velocity,"sleeping":body.sleeping}
	for key in COUNTERS:
		state[key] = entry[key]
	epochs[id] = state.epoch
	if role == "B":
		_shadow(id)
	else:
		_erase(id)
	sent += 1
	send("take",state)


func _take(state: Dictionary) -> void:
	var id: String = state.id
	if state.epoch <= epochs.get(id,0):
		return
	if role == "B":
		if not remote.has(id) or state.epoch != epochs[id]+1:
			return
		remote.erase(id)
		space.update_release(id, state.release)
	elif space.bodies.has(id):
		return
	else:
		space._spawn(id,state.release)
	epochs[id] = state.epoch
	var entry: Dictionary = space.bodies[id]
	var body: RigidBody3D = entry.body
	entry.erase("projection")
	entry.erase("rest_at")
	entry.erase("lost_contact")
	for key in COUNTERS:
		entry[key] = state[key]
	body.transform = state.at
	space.project_body(id)
	body.freeze = physics!=null
	body.collision_layer = 1
	body.collision_mask = 1
	body.contact_monitor = physics==null
	body.linear_velocity = state.velocity
	body.angular_velocity = state.spin
	body.sleeping = state.sleeping
	received += 1


func forward_hit(contact: Dictionary, direction: Vector3, damage: int, mass: float, speed: float) -> void:
	if physics!=null and not remote.has(contact.id):
		physics.hit(contact,direction,damage,mass,speed)
		return
	send("hit",{"contact":contact,"epoch":epochs[contact.id],"direction":direction,
		"damage":damage,"mass":mass,"speed":speed})


func export_fragments(rows: Array, reset: bool) -> void:
	fragments.export_from_building(self,rows,reset)


func accept(msg: Dictionary) -> void:
	var data: Dictionary = msg.data
	match msg.kind:
		"take":
			_take(data)
		"remove":
			if role == "A" and data.epoch == epochs.get(data.id) and space.bodies.has(data.id):
				_erase(data.id)
		"hit":
			var id: String = data.contact.id
			if role == "A" and epochs.get(id) == data.epoch+1 and not space.bodies.has(id):
				# An impulse overtaken by a return travels back once with that lease.
				data.epoch += 1
				send("hit",data)
			elif epochs.get(id) == data.epoch and not remote.has(id):
				space.apply_hit(data.contact,data.direction,data.damage,data.mass,data.speed)
		"vehicle_parts":
			parts.accept(self,data)
		"fragments":
			fragments.accept(self,data)
		"loose","clear","batch":
			loose.accept(self,msg.kind,data)


func poses() -> Dictionary:
	var result := {}
	var rows: Dictionary = space.snapshot().objects
	for id in rows:
		result[id] = {"row":rows[id],"at":space.bodies[id].body.transform,"pose":space.soil.item_poses[id]}
	return result


func project(rows: Dictionary) -> void:
	for id in rows:
		var data: Dictionary = rows[id]
		if not remote.has(id) or epochs[id] != data.row.lease:
			continue
		var entry: Dictionary = space.bodies[id]
		entry.projection = data.row
		entry.body.transform = data.at
		space.soil.item_poses[id] = data.pose


func obstacles(rows: Dictionary) -> void:
	# A delayed view from B must never rewind A's local simulated positions.
	var local := space.soil.item_poses
	space.soil.receive_objects(rows)
	for id in space.bodies:
		if local.has(id):
			space.soil.item_poses[id] = local[id]


func step(points: Array) -> void:
	if not regions.ready or regions.wire.failed:
		for entry in fragments.bodies.values():
			points.append(entry.body.position)
		for entry in loose.bodies.values():
			points.append(entry.body.position)
		return
	for id in space.bodies.keys():
		if regions is Object and regions.graph!=null and (regions.graph.loan.get("item")==id or regions.graph.pending.get("id")==id):
			continue
		if not remote.has(id) and space.soil.item_poses.has(id) and crosses(space.soil.item_poses[id].origin):
			_offer(id)
	fragments.step(self,points)
	if physics!=null:
		parts.step(self,points)
		physics.sync()
	loose.step(self,points)


func request(peer: String, session: String, payload: Dictionary) -> void:
	var host = regions.host
	if host._peer_to_player.get(peer) != "a" or host._peer_to_session.get(peer) != session:
		return
	if not host._is_peer_compatible(peer,session):
		return
	var error: String = auth.authorize("a",session,payload,true)
	if error not in ["","BUSY"]:
		return
	if not regions.owns("a") or not regions.ready or regions.wire.failed:
		error = "NOT_READY"
	elif error.is_empty():
		var row: Dictionary = host._service.get_player("a")
		error = loose.request(self,row,payload.scope,float(payload.get("pitch_mrad",0))*0.001)
	var result := {"scope":payload.scope,"serial":payload.serial,"error":error,"region":role}
	print("[earth-load] ",JSON.stringify(result))
	host._send_on_channel(peer,"EARTH_LOAD_RESULT",result,host.RealtimeChannelPolicy.CONTROL,"RELIABLE_ORDERED")


func observers() -> Dictionary:
	var eyes := {}
	var host = regions.host
	for peer in host._peer_to_player:
		var row: Dictionary = host._service.get_player(host._peer_to_player[peer])
		if row.has("position"):
			eyes[peer] = Vector2(row.position.x,row.position.z)
	return eyes


func page(peer: String,packet: Dictionary,reliable: bool) -> bool:
	var host = regions.host
	if not host._peer_to_player.has(peer):
		return false
	var channel = host.RealtimeChannelPolicy.RESYNC if reliable else host.RealtimeChannelPolicy.SNAPSHOT
	return host._send_on_channel(peer,"EARTH_LOOSE",packet,channel,
		"RELIABLE_ORDERED" if reliable else "UNRELIABLE_SEQUENCED")


func stats() -> Dictionary:
	var totals := {"owned":space.bodies.size()-remote.size(),"received":received,"sent":sent,"loose":loose.bodies.size(),"rubble":fragments.bodies.size(),
		"batches":loose.publications,"packets":loose.packets,"publish_us":loose.publish_us}
	if loose.has_method("metrics"):
		totals.merge(loose.metrics(),true)
	return totals
