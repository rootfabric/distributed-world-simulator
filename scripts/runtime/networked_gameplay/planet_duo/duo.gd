extends SceneTree

# Composition root: process lifecycle, I/O and frame scheduling only.
const Transport = preload("res://scripts/runtime/networked_gameplay/planet_duo/transport.gd")
const Authority = preload("res://scripts/runtime/networked_gameplay/planet_duo/authority.gd")
const Gateway = preload("res://scripts/runtime/networked_gameplay/planet_duo/gateway.gd")
const Replica = preload("res://scripts/runtime/networked_gameplay/planet_duo/replica.gd")
const Regions = preload("res://scripts/runtime/networked_gameplay/planet_duo/regions.gd")
const VisibilityIndex = preload("res://scripts/runtime/networked_gameplay/planet_duo/visibility_index.gd")
const VisibilityStream = preload("res://scripts/runtime/networked_gameplay/planet_duo/visibility_stream.gd")
const VIEW_PATH := "res://scripts/runtime/networked_gameplay/planet_duo/view.gd"
const PLAYERS := ["P1", "P2"]
const STEP = Regions.STEP
const SPEED = Regions.SPEED

var view_path := VIEW_PATH
var net := Transport.new()
var worker
var trace: FileAccess
var drained := false
var router
var replica := Replica.new()
var outbound := {}
var player_radius: float = VisibilityIndex.LIMITS.player
var role: String
var peers := {}
var identities := {}
var ready := false
var failed := false
var closing := false
var elapsed := 0.0
var view
var auto_run := false
var direction := 1.0
var started := 0
var last_packet := 0
var last_report := 0
var seen := {}
var capture := false
var checking := false
var shared_since := 0
var heartbeat_ms := 0
var idle_since := 0
var servers := ["A", "B"]
var players := []
var responses := []
var world_enabled := OS.get_environment("DWS_DUO_WORLD") == "1"
var load_run := OS.get_environment("DWS_DUO_BOTS") != ""
var independent := OS.get_environment("DWS_DUO_INDEPENDENT") == "1"


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	role = args[0]
	auto_run = args.has("auto")
	checking = args.has("capture")
	capture = checking
	direction = 1.0 if role == "P1" else -1.0
	Engine.max_fps = 60 if role in PLAYERS else 240
	call_deferred("_start", int(args[1]))


func _start(port: int) -> void:
	if role in PLAYERS and DisplayServer.get_name() != "headless":
		if independent:
			auto_accept_quit = false
			root.close_requested.connect(_leave)
		view = load(view_path).new()
		root.add_child(view)
		if not view.setup(role):
			fail("Earth or CHAR2 setup")
			return
	if DisplayServer.get_name() == "headless":
		if view != null or ResourceLoader.has_cached(view_path):
			return fail("graphical dependency in console process")
		print("HEADLESS ", role)
	if OS.get_environment("DWS_DUO_REGIONS") == "4":
		servers = ["A", "B", "C", "D"]
	var count := int(OS.get_environment("DWS_DUO_BOTS")) if load_run else 2
	for i in count:
		players.append("P%d" % (i + 1))
	if OS.has_environment("DWS_CLUSTER_DIR") and (role == "gateway" or role in servers):
		var path := OS.get_environment("DWS_CLUSTER_DIR").path_join(role + ".events")
		trace = FileAccess.open(path, FileAccess.WRITE)
		if trace == null:
			return fail("trace open")
	if role == "gateway":
		var radius := OS.get_environment("DWS_PLAYER_RANGE_M")
		if not radius.is_empty():
			if not radius.is_valid_float() or not is_finite(float(radius)) or float(radius) < 0 or float(radius) > VisibilityIndex.MAX_RANGE:
				return fail("invalid player visibility")
			player_radius = float(radius)
		router = Gateway.new()
		router.record = _record
		router.layout = 1 if servers.size() == 4 else 0
		if world_enabled:
			router.world = load("res://scripts/runtime/networked_gameplay/planet_duo/world.gd").new()
			if not router.world.setup(players):
				return fail("world setup")
	elif role in servers:
		worker = Authority.new(role)
	if not _configure():
		return fail("configuration")
	if not net.open(role == "gateway", port, count + servers.size() + 2):
		return fail("transport open")
	if role == "gateway":
		print("LISTEN ", port)
	started = Time.get_ticks_msec()
	last_packet = started


func _configure() -> bool:
	return true


func _record(line: String) -> void:
	# Avoid one console flush per actor in mass handoffs.
	if trace == null:
		print(line)
	else:
		trace.store_line(line)


func _leave() -> void:
	if not ready or closing:
		quit()
		return
	closing = true
	send_to("gateway", {"leave": true})
	create_timer(2.0).timeout.connect(quit)


func _finalize() -> void:
	net.close()


func _lost(id: String) -> void:
	var name: String = identities.get(id, "")
	if role != "gateway" or name in servers:
		return fail("disconnected " + name)
	if name in players:
		peers.erase(name)
		outbound.erase(name)
		identities.erase(id)
		if ready:
			router.input(name, Vector2.ZERO)
			print("OFFLINE ", name, " ", router.routes[name].state.seq, " ", router.routes.P1.state.seq)


func fail(reason: String) -> void:
	if not failed:
		failed = true
		printerr("DUO_FAIL ", role, " ", reason)
		quit(1)


func send_to(dest: String, data: Dictionary) -> void:
	if not peers.has(dest) or not net.send(peers[dest], data):
		fail("send " + dest)


func _process(delta: float) -> bool:
	if started == 0 or failed:
		return false
	var now := Time.get_ticks_msec()
	var events := net.poll()
	for event in events:
		if failed:
			return false
		match event.type:
			"connected":
				if role != "gateway":
					peers.gateway = event.peer
					send_to("gateway", {"hello": role, "key": OS.get_environment("DWS_DUO_KEY")})
			"disconnected":
				_lost(event.peer)
			"error":
				fail(str(event.data))
			"data":
				last_packet = now
				_receive(event.peer, event.data)
	if failed:
		return false
	if now - last_packet > (10000 if ready else 120000):
		fail("timeout")
		return false
	if not ready:
		return false
	if view != null and seen.has(role):
		view.present(seen, delta, auto_run)
	elapsed += delta
	if elapsed >= STEP:
		elapsed = minf(elapsed - STEP, STEP)
		if role == "gateway":
			_tick(now)
		elif role in PLAYERS and not closing:
			_input_tick()
	if role == "gateway":
		if router.error != "":
			return _abort(router.error)
		for dest in router.outbox:
			send_to(dest, {"batch": router.outbox[dest]})
		router.outbox.clear()
	elif not responses.is_empty():
		send_to("gateway", {"batch": responses})
		responses.clear()
	if trace != null and not events.is_empty():
		trace.flush()
	return false


func _abort(reason: String) -> bool:
	fail(reason)
	return false


func _receive(peer: String, msg: Dictionary) -> void:
	if role == "gateway":
		_gateway(peer, msg)
	elif msg.has("departed") and closing:
		quit()
	elif msg.has("rejected"):
		fail("registration rejected")
	elif msg.has("start"):
		ready = true
		print("READY ", role)
	elif role in servers:
		for command in msg.get("batch", []):
			_worker(command)
	else:
		var states := replica.unpack(msg, role)
		if states.is_empty():
			return fail("visibility packet")
		_snapshot(states)


func _input_tick() -> void:
	var axis := Vector2.ZERO
	if view != null and not checking:
		axis = view.read_axis()
		if axis != Vector2.ZERO or Input.is_physical_key_pressed(KEY_SPACE):
			auto_run = false
		if Input.is_physical_key_pressed(KEY_F):
			auto_run = true
	if auto_run:
		if seen.has(role) and seen[role].pos.x * direction >= 6.0:
			direction *= -1.0
		axis.x = direction
		# Regression: leave A idle for >5 seconds while both players are on B.
		if checking and seen.size() == 2 and seen.P2.epoch == 3:
			if seen.P1.epoch == 4 and shared_since == 0:
				shared_since = Time.get_ticks_msec()
			if role == "P2" and seen.P2.pos.x >= 4.0 and (shared_since == 0 or Time.get_ticks_msec() - shared_since < 6500):
				axis.x = 0.0
			if role == "P1" and seen.P1.pos.x >= 4.0:
				axis.x = 0.0
	var msg := {"axis": axis}
	if view != null and world_enabled and view.consume_build():
		msg.build = "%s-%d-%d" % [role, OS.get_process_id(), Time.get_ticks_usec()]
	send_to("gateway", msg)


func zone(pos: Vector2) -> String:
	return Regions.owner(pos, 0)


func _worker(m: Dictionary) -> void:
	var reply: Dictionary = worker.execute(m)
	if reply.has("error"):
		return fail(reply.error)
	if m.op == "step" and worker.slots[m.p].phase == "frozen":
		_record("FREEZE %s %d %d" % [m.p, m.epoch, m.seq])
	elif m.op == "activate":
		_record("ACTIVE %s %d %d" % [m.p, m.epoch, reply.state.seq])
		_report_carry(m, reply)
	responses.append(reply)


func _report_carry(m: Dictionary, reply: Dictionary) -> void:
	if reply.state.has("inventory"):
		print("CARRY ", m.p, " ", m.epoch, " ", JSON.stringify(reply.state.inventory))


func _spawn_position(p: String) -> Vector2:
	if load_run:
		var index := int(p.substr(1)) - 1
		return Vector2(-1.5 if index % 2 == 0 else 1.5, -1 if index % 4 < 2 else 1)
	var side := -1 if p == "P1" else 1
	return Vector2(4 * side, side * 1.2)


func _begin() -> void:
	for id in peers:
		send_to(id, {"start": true})
	for p in players:
		router.spawn(p, _spawn_position(p))
	ready = true
	print("READY gateway ", players.size(), " ", servers.size())


func _tick(now: int) -> void:
	# The cluster auditor requests a stable cut. Finish all in-flight
	# transfers but issue no new steps while it compares process logs.
	if trace != null and FileAccess.file_exists(OS.get_environment("DWS_CLUSTER_DIR").path_join("drain")):
		if not drained and router.routes.values().all(func(r): return r.wait == ""):
			if not _on_drain():
				return fail("drain audit")
			trace.flush()
			print("DRAINED")
			drained = true
		return
	if now - heartbeat_ms >= 1000:
		heartbeat_ms = now
		for server in servers:
			send_to(server, {"heartbeat": now})
	_advance(now)
	router.tick(now)
	if router.published.size() == players.size():
		_publish()


func _on_drain() -> bool:
	return true


func _advance(now: int) -> void:
	if not load_run and router.routes.P1.owner == "B" and router.routes.P2.owner == "B":
		if idle_since == 0:
			idle_since = now
	elif idle_since != 0:
		print("IDLE_A_MS ", now - idle_since)
		idle_since = 0
	if servers.size() == 4 and router.ticks > 0 and router.ticks % 60 == 0:
		router.layout += 1
		print("LAYOUT ", router.layout, " ", Regions.cut(router.layout), " ", now)


func _publish() -> void:
	var index := _actor_index(router.published)
	for i in players.size():
		var p: String = players[i]
		if peers.has(p) and (not load_run or (router.ticks + i) % 6 == 0):
			_send_view(p, router.published[p], index, players[(i + 1) % players.size()])


func _actor_index(frames: Dictionary) -> RefCounted:
	var index := VisibilityIndex.new()
	for id in frames:
		index.upsert(frames[id], "player", player_radius)
	return index


func _send_view(p: String, mine: Dictionary, index: RefCounted, bot_partner: String,
		sight := Callable()) -> void:
	# The paired load generator subscribes to just its assigned peer.
	# Interactive sessions subscribe to all spatially relevant players.
	var allowed = [bot_partner] if load_run else null
	var rows: Dictionary = index.query(mine.pos, p, VisibilityIndex.MAX_RANGE, sight, allowed)
	send_visible(p, mine, rows)


func send_visible(p: String, mine: Dictionary, rows: Dictionary) -> void:
	if not outbound.has(p):
		outbound[p] = VisibilityStream.new()
	send_to(p, {"own":mine, "view":outbound[p].publish(rows)})


func _gateway(sender: String, m: Dictionary) -> void:
	router.now = last_packet
	var source: String = identities.get(sender, "")
	if source == "":
		var key := OS.get_environment("DWS_DUO_KEY")
		if key.is_empty() or m.get("key") != key or m.get("hello") not in servers + players or peers.has(m.hello):
			net.send(sender, {"rejected": true})
			return
		peers[m.hello] = sender
		identities[sender] = m.hello
		if ready:
			print("ONLINE ", m.hello, " ", router.routes[m.hello].state.seq, " ", router.routes.P1.state.seq)
			send_to(m.hello, {"start": true})
		elif peers.size() == players.size() + servers.size() or (independent and servers.all(func(id): return peers.has(id))):
			_begin()
	elif source in players:
		if m.get("leave", false):
			send_to(source, {"departed": true})
			_lost(sender)
			return
		if not ready or not m.get("axis") is Vector2:
			return fail("input")
		_handle_input(source, m)
	else:
		for response in m.batch:
			router.reply(source, response, last_packet)
			if router.error != "":
				return fail(router.error)


func _handle_input(source: String, m: Dictionary) -> void:
	router.input(source, m.axis, m.get("build", ""))


func _snapshot(states: Dictionary) -> void:
	if not states.has(role):
		return fail("incomplete snapshot")
	var error := replica.accept(states, last_packet)
	if not error.is_empty():
		return fail(error)
	seen = replica.seen
	if last_packet - last_report >= 1000:
		last_report = last_packet
		print("LIVE ", seen.get("P1", {}).get("seq", -1), " ", seen.get("P2", {}).get("seq", -1))
		if capture and view != null and seen.has("P1") and seen.P1.epoch >= 2:
			capture = false
			view.capture_frame()
