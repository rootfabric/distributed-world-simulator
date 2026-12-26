extends RefCounted
## Local pair of dedicated M3s. Each owns a distinct ENet endpoint, clock,
## input buffers and fixed tick. No frame barrier, including during transfer.
const Channel = preload("earth_building_channel.gd")
const Move = preload("res://scripts/runtime/networked_gameplay/services/player_movement_service.gd")
const FRESH_MS := 500
const SNAPSHOT_MS := 50
var host
var role := OS.get_environment("DWS_M3_PAIR_ROLE")
var listener := TCPServer.new()
var wire := Channel.new()
var key := OS.get_environment("DWS_M3_PAIR_KEY")
var ready := false
var sent := 0
var received := 0
var waiting := 0
var last_receive := -10000
var due := 0
var bindings := {}
var other := {}
var generations := {}
var departing := {}
var activating := {}
var notifications := {}
var simulated := {}
var car_owners := {}
var car_epochs := {}
var pages := []
var exterior_surface := ""
var objects := {}
var _sent_timber := []
var items
var graph
var folder := ""


func setup_items(space,physics = null) -> bool:
	items = preload("res://scripts/runtime/networked_gameplay/m4/earth_regional_items.gd").new()
	items.setup(self,space)
	items.loose = preload("earth_cube_link.gd").new()
	if physics==null:
		physics = preload("earth_building_link.gd").new()
		if not physics.open():
			return false
	items.loose.open(items,physics)
	items.physics = preload("earth_body_link.gd").new()
	items.physics.setup(items,physics)
	graph = preload("res://scripts/runtime/networked_gameplay/m4/earth_regional_graph.gd").new()
	graph.setup(self,folder)
	return true


# The snapshot may be waiting behind an outstanding view. Terrain resets
# use a separate ordered command and must never overtake a profile change.
func surface_confirmed() -> bool:
	return ready and not wire.failed and exterior_surface==host._earth_soil.map.relief.key


func refresh_ground() -> void:
	if ready and role == "B":
		pages = host._earth_soil.join_frames()


func ground_change(packet: Dictionary) -> void:
	if ready and role == "B":
		if pages.size() > 32:
			refresh_ground()
		else:
			pages.append(packet)


func object_view(packet: Dictionary) -> void:
	objects = packet


var reset_actors := {}
var teleport := preload("earth_teleport.gd").new()
var kart = null


func movement(region: String):
	var service := preload("res://scripts/runtime/networked_gameplay/spatial_lab/earth_link.gd").RemoteMovement.new()
	service.link = self if role == "A" else host._spatial_link
	service.region = region
	service.local_owner = true
	return service


func open(server) -> bool:
	host = server
	var port := int(OS.get_environment("DWS_M3_PAIR_PORT"))
	if key.length() != 64 or port < 1 or role not in ["A", "B"]:
		return false
	if role == "B":
		return listener.listen(port, "127.0.0.1") == OK
	var socket := StreamPeerTCP.new()
	if socket.connect_to_host("127.0.0.1", port) != OK:
		return false
	var deadline := Time.get_ticks_msec() + 5000
	while socket.get_status() == StreamPeerTCP.STATUS_CONNECTING and Time.get_ticks_msec() < deadline:
		socket.poll()
		OS.delay_msec(1)
	if socket.get_status() != StreamPeerTCP.STATUS_CONNECTED or socket.put_data(key.to_ascii_buffer()) != OK:
		return false
	wire.attach(socket)
	host._service.bind_spatial_link(self)
	return true


func close() -> void:
	if graph != null:
		graph.close()
		graph = null
	if items != null:
		items.close()
		items = null
	listener.stop()
	if wire.socket != null:
		wire.socket.disconnect_from_host()
	ready = false
	wire.failed = true


func _accept() -> void:
	if wire.socket == null:
		if listener.is_connection_available():
			wire.attach(listener.take_connection())
		return
	wire.socket.poll()
	if wire.socket.get_status() != StreamPeerTCP.STATUS_CONNECTED:
		wire.socket = null
		return
	if wire.socket.get_available_bytes() < 64:
		return
	if wire.socket.get_data(64)[1].get_string_from_ascii() != key:
		wire.socket.disconnect_from_host()
		wire.socket = null
		return
	listener.stop()
	wire.send({"op":"ready"})
	ready = true
	refresh_ground()
	object_view(host._earth_houses.objects.snapshot())
	print("[regions] linked ", role, " pid=", OS.get_process_id())


func owns(actor: String) -> bool:
	if departing.has(actor):
		return false
	return (int(generations.get(actor, 0)) % 2 == 0) == (role == "B")


func bind_client(peer: String, session: String, token: String) -> void:
	if token.length() != 32 or not token.is_valid_hex_number(false) or host._peer_to_session.get(peer) != session:
		return
	var actor: String = host._peer_to_player.get(peer, "")
	if actor.is_empty() or not host._is_peer_compatible(peer, session):
		return
	if bindings.has(actor) and bindings[actor].session == session:
		return
	bindings[actor] = {"peer":peer, "session":session, "token":token}
	due = 0


func _live(actor: String) -> bool:
	return bindings.has(actor) and host._peer_to_session.get(bindings[actor].peer) == bindings[actor].session


func _match(actor: String, token: String) -> bool:
	return _live(actor) and bindings[actor].token == token


func _pose(actor: String) -> Dictionary:
	var row: Dictionary = host._service.get_player(actor)
	var deck := {}
	for car in _cars():
		if car.deck_session.get(actor) == row.get("transport_session_id","") and car.deck_local.has(actor):
			deck = {"vehicle":car.rig.vehicle, "offset":car.deck_local[actor]}
			break
	return {"deck":deck,"position":row.position, "velocity":row.velocity, "orientation_yaw":row.orientation_yaw,
		"last_input_sequence":row.last_input_sequence, "epoch":generations.get(actor, 0),
		"token":bindings[actor].token}


func _apply(actor: String, pose: Dictionary, take: bool) -> bool:
	if not _match(actor, pose.token) or owns(actor) or pose.epoch != generations.get(actor, 0):
		return false
	if not host._service.project_earth_motion(actor, pose, take):
		return false
	# The player and the chassis may reach the boundary on different ticks.
	# Carry support with the player's epoch, not with the driver's lease.
	var deck: Dictionary = pose.get("deck",{})
	for car in _cars():
		car.set_deck(actor,bindings[actor].session,deck.offset if deck.get("vehicle") == car.rig.vehicle else null)
	host._movement_snapshot_dirty = true
	return true


func _claim(msg: Dictionary) -> void:
	# One retirement transfers the car and all occupied seats. Do not expose
	# ownership of either player until both projections are accepted by SM1.
	var poses: Dictionary = msg.poses
	for data in msg.cars:
		if car_owners.get(data.id,"B") == role or data.lease != car_epochs.get(data.id,0):
			return
	for actor in poses:
		if owns(actor) or poses[actor].epoch != generations.get(actor,0):
			activating.erase(msg.actor)
			return
	var disconnected := []
	for actor in poses:
		var pose: Dictionary = poses[actor]
		if not msg.cars.is_empty() and not _match(actor,pose.token):
			# A rider disconnected while the private ordered packet was in
			# flight. A replacement session must never inherit that seat.
			disconnected.append(actor)
		elif not _apply(actor,pose,true):
			activating[msg.actor] = msg
			return
	activating.erase(msg.actor)
	for actor in poses:
		if actor not in disconnected:
			generations[actor] = poses[actor].epoch + 1
	if not graph.save(true):
		return
	for data in msg.cars:
		_accept_car(data, true, disconnected)
	for actor in poses:
		var pose: Dictionary = poses[actor]
		if actor in disconnected:
			wire.send({"op":"unseated", "actor":actor, "epoch":pose.epoch+1})
			continue
		host._peer_input_buffers.erase(bindings[actor].peer)
		notifications[actor] = {"epoch":generations[actor], "region":role,
			"pose":pose.position, "input":pose.last_input_sequence}
		_notify(actor)
		wire.send({"op":"accepted", "actor":actor, "epoch":generations[actor]})
		print("[regions] active ", role, " ", actor, " epoch=", generations[actor], " tick=", host._server_tick)


func _notify(actor: String) -> void:
	if _live(actor) and host._send_on_channel(bindings[actor].peer, "EARTH_OWNER",
			notifications[actor],host.RealtimeChannelPolicy.CONTROL,"RELIABLE_ORDERED"):
		notifications.erase(actor)


func _can_cross(actor: String) -> bool:
	if not _live(actor) or not owns(actor) or graph.pinned(actor) or notifications.has(actor):
		return false
	if other.get(actor) != bindings[actor].token:
		return false
	var seam: Dictionary = host._service.get_product_seam_state(actor)
	var target := "A" if seam.region_id == "region/user1/b" else "B"
	return target != role and seam.transfer_state == "ACTIVE"


func _offer(actor: String) -> bool:
	var poses := {actor:_pose(actor)}
	var cars := []
	for car in _cars():
		if not owns_car(car) or not car.occupant(actor):
			continue
		if not car.exits.is_empty():
			return false
		# Players may cross on different simulation ticks or be pinned by
		# separate inventory commits. Keep the car here until both can move.
		for rider in [car.driver,car.passenger]:
			if rider != "" and rider != actor:
				if not _can_cross(rider):
					return false
				poses[rider] = _pose(rider)
		if car.driver.is_empty() and car.region != role:
			car.region = role
			car.crossings += 1
		cars.append(_car_data(car, true))
		_release_car(car)
		break
	# Retire before enqueueing. No timeout can create a second writer.
	for rider in poses:
		departing[rider] = poses[rider].epoch + 1
	if not graph.save(true):
		return false
	for rider in poses:
		host._peer_input_buffers.erase(bindings[rider].peer)
		print("[regions] retire ", role, " ", rider, " epoch=", poses[rider].epoch, " tick=", host._server_tick)
	wire.send({"op":"take", "actor":actor, "poses":poses, "cars":cars})
	return true


# B owns teleport validation and the lunar physics space. Ask the current
# writer to retire through the ordinary epoch-fenced transfer before applying
# the queued command. No client coordinates are accepted over this channel.
func recall_for_teleport(actor: String, job: Dictionary) -> bool:
	var now := Time.get_ticks_msec()
	if not job.has("recall_until"):
		job.recall_until = now + 3000
	if now >= job.recall_until or not _live(actor) or bindings[actor].session != job.session:
		return false
	if ready and not wire.failed and not departing.has(actor) and now >= job.get("retry_at",0):
		job.retry_at = now + 250
		wire.send({"op":"teleport_recall","actor":actor,"token":bindings[actor].token,
			"epoch":generations.get(actor,0)})
	return true


func _dispatch(msg: Dictionary) -> void:
	match msg.op:
		"teleport_recall":
			var actor: String = msg.actor
			if role == "A" and owns(actor) and _match(actor,msg.token) and msg.epoch == generations.get(actor,0) \
					and not graph.pinned(actor) and not notifications.has(actor) \
					and (kart == null or not kart.driving(bindings[actor].session)) \
					and host._service.get_product_seam_state(actor).get("transfer_state") == "ACTIVE":
				_offer(actor)
		"ready":
			if role == "A":
				ready = true
				print("[regions] linked ", role, " pid=", OS.get_process_id())
		"view":
			if msg.serial <= received:
				return
			received = msg.serial
			last_receive = Time.get_ticks_msec()
			other = msg.clients
			contact_echo = msg.get("contact_ack",0)
			if role == "A":
				if msg.has("terrain") and not host._earth_soil.receive(msg.terrain):
					wire.send({"op":"ground_resync"})
				if msg.has("timber"):
					host._earth_soil.timber_obstacles = msg.timber
				if msg.has("objects"):
					items.obstacles(msg.objects)
					if items.space.station!=null:
						items.space.station.apply_damage(msg.fixtures)
			elif msg.has("poses"):
				items.project(msg.poses)
			for actor in msg.players:
				_apply(actor, msg.players[actor], false)
			for car in msg.cars:
				_accept_car(car, false)
			if msg.has("parts"):
				items.parts.project(items,msg.parts)
			var ack := {"op":"ack", "serial":received}
			if role=="A":
				ack["surface"] = host._earth_soil.map.relief.key
			wire.send(ack)
		"graph":
			graph.accept(msg)
		"m4":
			items.accept(msg)
		"take_empty_car":
			if msg.car.driver == "" and msg.car.passenger == "":
				_accept_car(msg.car, true)
		"vehicle_hit":
			apply_hit(msg)
		"contact":
			apply_contact(msg)
		"terrain_reset":
			if role=="A":
				if msg.get("surface","")!=host._earth_soil.map.relief.key:
					wire.failed = true
				elif not host._earth_soil.reset_terrain():
					host._enter_persistence_failure("REGION_TERRAIN_RESET")
		"outside_cut":
			if role=="B" and host._earth_soil.receive(msg.packet):
				msg.packet["revision"] = host._earth_soil.revision
				host._earth_houses.region.terrain(msg.packet)
		"ground_resync":
			refresh_ground()
		"ack":
			if msg.serial == waiting:
				if role=="B":
					exterior_surface = msg.get("surface","")
				waiting = 0
		"take":
			_claim(msg)
		"accepted", "unseated":
			if departing.get(msg.actor) == msg.epoch:
				if msg.op == "accepted":
					generations[msg.actor] = msg.epoch
				departing.erase(msg.actor)
				graph.save(true)
		_:
			wire.failed = true


func poll() -> void:
	if not ready and role == "B":
		_accept()
		return
	# A broken projection link must not stop periodic local saves or the
	# timeout of an outgoing reservation.
	graph.poll()
	if wire.failed:
		return
	wire.poll()
	for actor in activating.keys():
		_claim(activating[actor])
	for actor in notifications.keys():
		_notify(actor)
	for i in 8:
		# Never merge a remote graph update into a tentative M6 transaction.
		if graph.busy():
			break
		var msg := wire.receive()
		if msg.is_empty():
			break
		if not ready and msg.op != "ready":
			wire.failed = true
			return
		_dispatch(msg)
	wire.poll()


func after_tick(tick: int) -> void:
	if not ready or wire.failed:
		return
	var now := Time.get_ticks_msec()
	var peers := {}
	var players := {}
	for actor in bindings:
		if not _live(actor):
			continue
		peers[actor] = bindings[actor].token
		if not owns(actor):
			continue
		if now-last_receive < FRESH_MS and _can_cross(actor) and _offer(actor):
			continue
		if waiting == 0 and now >= due:
			players[actor] = _pose(actor)
	if now-last_receive < FRESH_MS:
		_transfer_empty_cars()
	if not waiting and now >= due:
		due = now + SNAPSHOT_MS
		sent += 1
		waiting = sent
		var cars := []
		for car in _cars():
			if owns_car(car):
				cars.append(_car_data(car, false))
		var view := {"op":"view", "serial":sent, "clients":peers, "players":players, "cars":cars}
		# At most one terrain page and the newest object projection per credit.
		if role=="A" and items != null:
			view["poses"] = items.poses()
		if items!=null and not items.parts.bodies.is_empty():
			view["parts"] = items.parts.poses()
		if role=="B":
			# Logging owns the bodies on B. Only its movement boxes cross the
			# ordered link, including the empty set when the last tree unloads.
			var timber: Array = host._earth_soil.timber_obstacles
			if timber!=_sent_timber:
				view["timber"] = timber
				_sent_timber = timber.duplicate()
		view["contact_ack"] = contact_received
		if not pages.is_empty():
			view["terrain"] = pages.pop_front()
		if objects.has("objects"):
			view["objects"] = objects.objects
			view["fixtures"] = objects.get("fixtures",{})
			objects = {}
		wire.send(view)
	if tick % 60 == 0:
		print("[regions] health ", JSON.stringify({"role":role,"ms":now,"tick":tick,"simulated":simulated,
			"epochs":generations,"departing":departing,"views":received,"items":items.stats(),"m4":graph.clock,"saves":graph.saved,"fps":host._earth_meter.sample}))
	wire.poll()


func _cars() -> Array:
	if host._kart_server == null:
		return []
	return host._kart_server.cars if host._kart_server.has_method("regional_rows") else [host._kart_server]


func owns_car(car) -> bool:
	return car_owners.get(car.rig.vehicle, "B") == role


# An empty car can coast across the seam independently of its former driver.
# Use the same ordered link, lease and hysteresis as an occupied crossing.
# Finish projecting the dismount on its original player owner first.
func _transfer_empty_cars() -> void:
	const Seam = preload("res://scripts/runtime/networked_gameplay/user1/user1_product_seam_gameplay_service.gd")
	for car in _cars():
		if not owns_car(car) or car.driver!="" or car.passenger!="" or not car.exits.is_empty():
			continue
		var at: Dictionary = car.rig.state
		var distance := Seam.range_distance(at.x,at.z)
		if (role=="B" and distance>=Seam.RANGE_MARGIN) or (role=="A" and distance < -Seam.RANGE_MARGIN):
			car.crossings += 1
			car.region = "B" if role=="B" else "A"
			var data := _car_data(car,true)
			_release_car(car)
			wire.send({"op":"take_empty_car","car":data})


func _release_car(car) -> void:
	var id: String = car.rig.vehicle
	car_owners[id] = "A" if role == "B" else "B"
	car_epochs[id] = car_epochs.get(id, 0) + 1
	car.queue.clear()


func _car_data(car, take: bool) -> Dictionary:
	return {"id":car.rig.vehicle, "lease":car_epochs.get(car.rig.vehicle, 0), "state":car.rig.state,
		"driver":car.driver, "passenger":car.passenger, "epoch":car.epoch, "seq":car.seq, "crossings":car.crossings,
		"region":car.region,"crash":car.crash, "impacts":car.rig.impacts, "landed":car.landed,
		"flying":car.flying, "loose":car.rig.loose(), "queue":car.queue.duplicate(true) if take else []}


func _accept_car(data: Dictionary, take: bool, disconnected: Array = []) -> void:
	for car in _cars():
		if data.id != car.rig.vehicle or owns_car(car) or data.lease != car_epochs.get(data.id, 0):
			continue
		if take:
			car_owners[data.id] = role
			car_epochs[data.id] = data.lease + 1
			car.queue = data.queue
			car.expires = host._server_tick + 150
			car.credit = 12
			car.last_drive = host._server_tick
		car.rig.state = data.state
		car.driver = data.driver
		car.session = bindings.get(car.driver, {}).get("session", "")
		car.dirty = car.dirty or car.passenger != data.passenger
		car.passenger = data.passenger
		car.passenger_session = bindings.get(car.passenger, {}).get("session", "")
		car.passenger_peer = bindings.get(car.passenger, {}).get("peer", "")
		car.dirty = car.dirty or car.epoch != data.epoch or car.rig.impacts.size() != data.impacts.size() or car.landed != data.landed
		car.epoch = data.epoch
		car.seq = data.seq
		car.crossings = data.crossings
		car.region = data.region
		car.crash = data.crash
		if car.pool != null:
			car.pool.contact.count = maxi(car.pool.contact.count,car.crash.get("id",0))
		car.flying = data.flying
		car.landed = data.landed
		while car.rig.impacts.size() < data.impacts.size():
			car.rig.fracture(data.impacts[car.rig.impacts.size()])
		car.rig.show_state(data.state)
		car.rig.show_loose(data.loose)
		if car.passenger in disconnected:
			car._release_passenger("disconnect")
		if car.driver in disconnected:
			car._release("disconnect")
		car.dirty = car.dirty or take


# A cross-region pair has one contact arbiter (B). Solve against the most
# recent proxy, then send a delta, never a replacement transform. Only the
# owner may fracture the remote chassis. Wait for a fresh post-contact view
# before using that proxy again, without stalling any local simulation.
const Contact = preload("res://scripts/research/vehicles/earth_contact.gd")
var contact_serial := 0
var contact_received := 0
var contact_echo := 0


var hit_serial := 0
var last_hit := 0


func send_hit(car, h: Dictionary, energy: float) -> bool:
	if role != "B" or wire.failed or Time.get_ticks_msec()-last_receive > FRESH_MS:
		return false
	hit_serial += 1
	# No object references or client commands cross the private link.
	wire.send({"op":"vehicle_hit", "serial":hit_serial, "vehicle":car.rig.vehicle,
		"lease":car_epochs.get(car.rig.vehicle,0), "revision":car.rig.impacts.size(),
		"part":h.id, "point":h.point, "normal":h.normal, "rubber":h.rubber, "aim":h.aim, "energy":energy})
	return not wire.failed


func apply_hit(msg: Dictionary) -> void:
	if role != "A" or msg.serial <= last_hit:
		return
	last_hit = msg.serial
	for car in _cars():
		if not owns_car(car) or car.rig.vehicle != msg.vehicle or car_epochs.get(msg.vehicle,0) != msg.lease:
			continue
		if msg.revision == car.rig.impacts.size():
			car.break_part(msg.part,msg.point,msg.normal,msg.rubber,msg.energy,msg.aim)
			due = 0


func solve_pair(fleet) -> bool:
	var a = fleet.cars[0]
	var b = fleet.cars[1]
	if owns_car(a) and owns_car(b):
		return fleet.contact.solve(a,b)
	if role != "B" or owns_car(a) == owns_car(b) or not ready or wire.failed:
		return false
	if contact_echo != contact_serial or Time.get_ticks_msec() - last_receive > FRESH_MS:
		return false
	var remote = a if owns_car(b) else b
	if not Contact.overlap(a.rig.state,b.rig.state):
		if fleet.contact.touching and not Contact.overlap(a.rig.state,b.rig.state,.16):
			fleet.contact.touching = false
		return false
	var initial: Dictionary = remote.rig.state.duplicate()
	var deferred := {}
	var hit: bool = fleet.contact.solve(a,b,remote,deferred)
	var next: Dictionary = remote.rig.state
	var shift := Contact.Road.offset(initial,next)
	var impulse := Vector2(next.s-initial.s,next.side-initial.side)
	remote.rig.state = initial
	if hit or not shift.is_zero_approx() or not impulse.is_zero_approx():
		contact_serial += 1
		wire.send({"op":"contact", "serial":contact_serial, "vehicle":remote.rig.vehicle,
			"lease":car_epochs.get(remote.rig.vehicle,0), "seat":remote.epoch, "shift":shift,
			"impulse":impulse, "impact":deferred, "revision":remote.rig.impacts.size()})
	return hit


func apply_contact(msg: Dictionary) -> void:
	if role != "A" or msg.serial <= contact_received:
		return
	contact_received = msg.serial
	for car in _cars():
		if not owns_car(car) or car.rig.vehicle != msg.vehicle or car.epoch != msg.seat:
			continue
		if msg.lease != car_epochs.get(msg.vehicle,0) or msg.revision != car.rig.impacts.size():
			continue
		var state: Dictionary = car.rig.state
		Contact.Road.move(state,msg.shift)
		state.s += msg.impulse.x
		state.side += msg.impulse.y
		if not msg.impact.is_empty():
			var impact: Dictionary = msg.impact
			car.crash = impact.crash
			state.lock = 18
			if impact.energy > 0:
				host._kart_server.contact._load(car,impact.hit,impact.energy,impact.force)
		car.rig.show_state(state)
		car.dirty = true
		due = 0
