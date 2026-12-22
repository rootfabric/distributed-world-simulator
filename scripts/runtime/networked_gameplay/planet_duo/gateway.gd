extends RefCounted

# All inputs are explicit. The host drains commands after each batch of
# replies. A pending route can never block the tick of a different actor.
const Coordinator = preload("res://scripts/runtime/networked_gameplay/sm1/sm1_authority_transfer_coordinator.gd")
const Regions = preload("res://scripts/runtime/networked_gameplay/planet_duo/regions.gd")
const SPEED = Regions.SPEED
const STEP = Regions.STEP
var space = Regions
var compact_inventory := false
var record: Callable
var routes := {}
var published := {}
var outbox := {}
var error := ""
var now := 0
var layout := 0
var world
var ticks := 0


func fail(reason: String) -> void:
	error = reason


func spawn(p: String, pos: Vector2) -> void:
	var owner := space.owner(pos, layout)
	var co = Coordinator.new()
	if routes.has(p) or not co.configure(owner, 1, {"logical_player_id": p, "player_entity_id": "earth/" + p,
			"last_input_sequence": 0, "last_operation_id": ""}).success:
		return fail("configure")
	var s := {"id": p, "pos": pos, "epoch": 1, "seq": 0, "layout": layout}
	s.merge(space.frame(pos, layout))
	if world != null:
		s.inventory = world.snapshot(p)
	routes[p] = {"co": co, "owner": owner, "state": s, "wait": "", "axis": Vector2.ZERO,
		"input_ms": now, "builds": []}
	_request(p, owner, "spawn", {"state": s})


func input(p: String, axis: Vector2, build: String = "") -> void:
	if not routes.has(p) or not axis.is_finite():
		return fail("input")
	var r: Dictionary = routes[p]
	r.axis = axis.limit_length()
	r.input_ms = now
	if not build.is_empty() and world != null and build not in r.builds:
		r.builds.append(build)


func _request(p: String, dest: String, op: String, body: Dictionary) -> void:
	var r: Dictionary = routes[p]
	r.wait = op
	r.dest = dest
	r.sent = now
	body.merge({"op": op, "p": p, "epoch": r.state.epoch + int(op == "activate")})
	if not outbox.has(dest):
		outbox[dest] = []
	outbox[dest].append(body)


func tick(clock_ms: int) -> void:
	now = clock_ms
	ticks += 1
	for p in routes:
		var r: Dictionary = routes[p]
		if r.wait != "":
			if now - r.sent > 3000:
				return fail("stalled " + p)
			continue
		# An atomic action can reserve a committed route for one tick while
		# its peer is completing a step. Outstanding requests still time out.
		if r.erase("hold_once"):
			continue
		if not r.co.authorize_write(r.owner, r.state.epoch).success:
			return fail("write fence")
		var axis: Vector2 = r.axis if now - r.input_ms < 300 else Vector2.ZERO
		var body := {"seq": r.state.seq + 1, "axis": axis, "layout": layout}
		r.expected = space.integrate(r.state.pos, axis, layout)
		r.layout = layout
		if world != null:
			if compact_inventory:
				body.compact = true
			if not r.builds.is_empty():
				var operation: String = r.builds.pop_front()
				var result: Dictionary = world.build(p, operation)
				print("BUILD ", p, " ", operation, " ", result.ok, " ", result.get("replay", false), " ", r.owner)
			r.expected_inventory = world.snapshot(p)
			if r.state.inventory != r.expected_inventory:
				body.inventory = r.expected_inventory
		_request(p, r.owner, "step", body)


func reply(source: String, m: Dictionary, clock_ms: int) -> void:
	now = clock_ms
	if not routes.has(m.get("p")):
		return fail("unknown player")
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
			if m.state.layout != r.layout or m.state.pos.distance_to(r.expected) > 0.00001:
				return fail("wrong layout or movement")
			var frame: Dictionary = space.frame(r.expected, r.layout)
			for key in frame:
				if m.state.get(key) != frame[key]:
					return fail("frame mismatch")
			if compact_inventory and m.has("inventory_hash"):
				if m.inventory_hash != hash(r.expected_inventory) or space.owner(m.state.pos, m.state.layout) != source:
					return fail("manifest mismatch")
				m.state.inventory = r.expected_inventory
			if world != null and m.state.get("inventory") != r.expected_inventory:
				return fail("inventory mismatch")
			r.state = m.state
			r.target = space.owner(m.state.pos, m.state.layout)
			if r.target != source:
				_record("STEP_MS %s %d %d" % [p, e + 1, now - r.sent])
				if m.state.layout != s.layout and space.owner(m.state.pos, s.layout) == source:
					_record("REZONE %s %d %d %d" % [p, s.layout, m.state.layout, s.seq + 1])
				r.transfer = "%s-%d" % [p, e]
				r.freeze_ms = now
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
			var expected := s.duplicate()
			expected.epoch = e + 1
			if m.state != expected:
				return fail("activation mismatch")
			if not r.co.activate_target(r.transfer, source, e + 1, r.token).success:
				return fail("activate fence")
			r.owner = source
			r.state = m.state
			_record("PIVOT %s %s %d %d %d" % [p, source, e + 1, s.seq, now - r.freeze_ms])
	published[p] = r.state.duplicate()
	published[p].owner = r.owner


func _record(line: String) -> void:
	if record.is_valid():
		record.call(line)
