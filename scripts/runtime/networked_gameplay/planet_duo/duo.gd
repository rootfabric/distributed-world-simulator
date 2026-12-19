extends SceneTree

# Private loopback lab. The gateway owns routes, never movement integration.
const Coordinator = preload("res://scripts/runtime/networked_gameplay/sm1/sm1_authority_transfer_coordinator.gd")
const VIEW_PATH := "res://scripts/runtime/networked_gameplay/planet_duo/view.gd"
const PLAYERS := ["P1", "P2"]
const SERVERS := ["A", "B"]
const STEP := 1.0 / 30.0
const SPEED := 4.5

var role: String
var net := ENetMultiplayerPeer.new()
var peers := {}
var ready := false
var failed := false
var elapsed := 0.0
var view
var inputs := {}
var routes := {}
var published := {}
var slots := {}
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
var progress_ms := {}
var idle_since := 0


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
		view = load(VIEW_PATH).new()
		root.add_child(view)
		if not view.setup(role):
			fail("Earth or CHAR2 setup")
			return
	if DisplayServer.get_name() == "headless":
		if view != null or ResourceLoader.has_cached(VIEW_PATH):
			return fail("graphical dependency in console process")
		print("HEADLESS ", role)
	net.transfer_mode = MultiplayerPeer.TRANSFER_MODE_RELIABLE
	net.peer_disconnected.connect(_lost)
	if role == "gateway":
		net.set_bind_ip("127.0.0.1")
		if net.create_server(port, 4) != OK:
			fail("bind")
			return
		print("LISTEN ", port)
	else:
		if net.create_client("127.0.0.1", port) != OK:
			fail("connect")
			return
	started = Time.get_ticks_msec()
	last_packet = started


func _lost(id: int) -> void:
	fail("disconnected %d" % id)


func fail(reason: String) -> void:
	if not failed:
		failed = true
		printerr("DUO_FAIL ", role, " ", reason)
		quit(1)


func send_to(dest: String, data: Dictionary) -> void:
	net.set_target_peer(1 if dest == "gateway" else peers[dest])
	if net.put_packet(var_to_bytes(data)) != OK:
		fail("send " + dest)


func _process(delta: float) -> bool:
	if started == 0 or failed:
		return false
	var now := Time.get_ticks_msec()
	net.poll()
	if failed:
		return false
	if now - last_packet > (5000 if ready else 120000):
		fail("timeout")
		return false
	if net.get_connection_status() != MultiplayerPeer.CONNECTION_CONNECTED:
		return false
	if role != "gateway" and peers.is_empty():
		peers.gateway = 1
		send_to("gateway", {"hello": role, "key": OS.get_environment("DWS_DUO_KEY")})
	while net.get_available_packet_count() > 0 and not failed:
		var sender := net.get_packet_peer()
		var msg = bytes_to_var(net.get_packet())
		if not msg is Dictionary:
			fail("packet")
			break
		last_packet = now
		if role == "gateway":
			_gateway(sender, msg)
		elif sender != 1:
			fail("unexpected sender")
		elif msg.has("start"):
			ready = true
			print("READY ", role)
		elif role in SERVERS:
			if not msg.has("heartbeat"):
				_worker(msg)
		else:
			_snapshot(msg)
	if not ready or failed:
		return false
	if view != null and seen.size() == 2:
		view.present(seen, delta, auto_run)
	elapsed += delta
	if elapsed >= STEP:
		elapsed = minf(elapsed - STEP, STEP)
		if role == "gateway":
			_tick(now)
		elif role in PLAYERS:
			_input_tick()
	return false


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
	send_to("gateway", {"axis": axis})


func zone(pos: Vector2) -> String:
	return "B" if pos.x >= 0.0 and pos.x <= 100.0 else "A"


func _worker(m: Dictionary) -> void:
	var p: String = m.p
	var slot: Dictionary = slots.get(p, {})
	var s: Dictionary = slot.get("state", {})
	var phase: String = slot.get("phase", "empty")
	var response := {"p": p, "event": m.op, "epoch": m.epoch}
	match m.op:
		"spawn", "warm":
			if phase != "empty" or zone(m.state.pos) != role or m.state.id != p or m.epoch != m.state.epoch:
				return fail("invalid incoming player")
			s = m.state
			phase = "active" if m.op == "spawn" else "shadow"
			response.checksum = hash(s)
		"step":
			if phase != "active" or s.epoch != m.epoch or m.seq != s.seq + 1:
				return fail("stale write")
			s.seq += 1
			s.pos = (s.pos + m.axis * SPEED * STEP).clamp(Vector2(-40, -40), Vector2(140, 40))
			if zone(s.pos) != role:
				phase = "frozen"
				print("FREEZE ", p, " ", s.epoch, " ", s.seq)
			response.state = s
		"retire":
			if phase != "frozen" or s.epoch != m.epoch:
				return fail("retire")
			phase = "empty"
			s = {}
		"activate":
			if phase != "shadow" or s.epoch + 1 != m.epoch:
				return fail("activate")
			s.epoch += 1
			phase = "active"
			response.state = s
			print("ACTIVE ", p, " ", s.epoch, " ", s.seq)
		_:
			return fail("unknown command")
	slots[p] = {"phase": phase, "state": s}
	send_to("gateway", response)


func _spawn_position(p: String) -> Vector2:
	var side := -1 if p == "P1" else 1
	return Vector2(4 * side, side * 1.2)


func _begin() -> void:
	for id in peers:
		send_to(id, {"start": true})
	for p in PLAYERS:
		var pos := _spawn_position(p)
		var owner := zone(pos)
		var co = Coordinator.new()
		if not co.configure(owner, 1, {"logical_player_id": p, "player_entity_id": "earth/" + p,
				"last_input_sequence": 0, "last_operation_id": ""}).success:
			return fail("configure")
		var s := {"id": p, "pos": pos, "epoch": 1, "seq": 0}
		routes[p] = {"co": co, "owner": owner, "state": s, "wait": "", "input_ms": Time.get_ticks_msec()}
		inputs[p] = Vector2.ZERO
		_request(p, owner, "spawn", {"state": s})
	ready = true
	print("READY gateway")


func _request(p: String, dest: String, op: String, body: Dictionary) -> void:
	var r: Dictionary = routes[p]
	r.wait = op
	r.dest = dest
	r.sent = Time.get_ticks_msec()
	body.merge({"op": op, "p": p, "epoch": r.state.epoch + int(op == "activate")})
	send_to(dest, body)


func _tick(now: int) -> void:
	# An unoccupied authority still needs application traffic.
	if now - heartbeat_ms >= 1000:
		heartbeat_ms = now
		for server in SERVERS:
			send_to(server, {"heartbeat": now})
	if routes.P1.owner == "B" and routes.P2.owner == "B":
		if idle_since == 0:
			idle_since = now
	elif idle_since != 0:
		print("IDLE_A_MS ", now - idle_since)
		idle_since = 0
	for p in PLAYERS:
		var r: Dictionary = routes[p]
		if now - r.input_ms > 5000 or (r.wait != "" and now - r.sent > 3000):
			return fail("stalled " + p)
		if r.wait != "":
			continue
		if not r.co.authorize_write(r.owner, r.state.epoch).success:
			return fail("write fence")
		var axis: Vector2 = inputs[p] if now - r.input_ms < 300 else Vector2.ZERO
		_request(p, r.owner, "step", {"seq": r.state.seq + 1, "axis": axis})
	if published.size() == 2:
		for p in PLAYERS:
			send_to(p, published)


func _gateway(sender: int, m: Dictionary) -> void:
	var source = peers.find_key(sender)
	if source == null:
		var key := OS.get_environment("DWS_DUO_KEY")
		if key.is_empty() or m.get("key") != key or m.get("hello") not in SERVERS + PLAYERS or peers.has(m.hello):
			return fail("registration")
		peers[m.hello] = sender
		if peers.size() == 4:
			_begin()
		return
	if source in PLAYERS:
		if not ready or not m.get("axis") is Vector2 or not m.axis.is_finite():
			return fail("input")
		inputs[source] = m.axis.limit_length()
		routes[source].input_ms = last_packet
		return
	var p: String = m.p
	var r: Dictionary = routes[p]
	var s: Dictionary = r.state
	var e: int = s.epoch
	if source != r.dest or m.event != r.wait or m.epoch != e + int(m.event == "activate"):
		return fail("unexpected reply")
	r.wait = ""
	match m.event:
		"spawn":
			if hash(s) != m.checksum:
				return fail("spawn mismatch")
		"step":
			if m.state.id != p or m.state.seq != s.seq + 1 or m.state.epoch != e or s.pos.distance_to(m.state.pos) > SPEED * STEP + 0.00001:
				return fail("continuity")
			r.state = m.state
			r.target = zone(m.state.pos)
			if r.target != source:
				r.transfer = "%s-%d" % [p, e]
				r.freeze_ms = last_packet
				if not r.co.begin_transfer(r.transfer, source, r.target, e).success:
					return fail("freeze")
				_request(p, r.target, "warm", {"state": r.state})
				return
		"warm":
			if hash(s) != m.checksum:
				return fail("shadow mismatch")
			var report := {"mode": "SHADOW", "checksum": str(m.checksum),
				"private_canonical_truth": false, "persistence_owner": "EXTERNAL"}
			if not r.co.validate_warm_target(r.transfer, source, report).success:
				return fail("warm")
			var commit: Dictionary = r.co.commit_ownership(r.transfer, r.owner, source, e, e + 1)
			if not commit.success:
				return fail("commit")
			r.token = commit.details.commit_token
			_request(p, r.owner, "retire", {})
			return
		"retire":
			if not r.co.retire_source(r.transfer, source, r.token).success:
				return fail("retire fence")
			_request(p, r.target, "activate", {})
			return
		"activate":
			if m.state.id != p or m.state.pos != s.pos or m.state.seq != s.seq or m.state.epoch != e + 1:
				return fail("activation mismatch")
			if not r.co.activate_target(r.transfer, source, e + 1, r.token).success:
				return fail("activate fence")
			r.owner = source
			r.state = m.state
			print("PIVOT ", p, " ", source, " ", e + 1, " ", s.seq, " ", last_packet - r.freeze_ms)
	published[p] = r.state.duplicate()
	published[p].owner = r.owner


func _snapshot(states: Dictionary) -> void:
	if states.size() != 2:
		return fail("incomplete snapshot")
	for p in PLAYERS:
		var s: Dictionary = states[p]
		var prev: Dictionary = seen.get(p, s)
		var gap: int = s.seq - prev.seq
		if s.id != p or gap < 0 or gap > 1 or s.pos.distance_to(prev.pos) > gap * SPEED * STEP + 0.00001:
			return fail("snapshot jump")
		if s.owner != zone(s.pos) or s.epoch - prev.epoch != int(s.owner != prev.owner):
			return fail("snapshot epoch")
		if not seen.has(p) or s.epoch != prev.epoch:
			print("SEEN ", p, " ", s.owner, " ", s.epoch, " ", s.seq, " ", s.pos)
			if seen.has(p):
				print("GAP ", p, " ", s.epoch, " ", last_packet - progress_ms[p])
		if not seen.has(p) or gap > 0:
			progress_ms[p] = last_packet
	seen = states
	if last_packet - last_report >= 1000:
		last_report = last_packet
		print("LIVE ", seen.P1.seq, " ", seen.P2.seq)
		if capture and view != null and seen.P1.epoch >= 2:
			capture = false
			view.capture_frame()
