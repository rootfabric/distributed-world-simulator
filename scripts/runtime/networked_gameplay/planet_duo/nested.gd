extends "res://scripts/runtime/networked_gameplay/planet_duo/duo.gd"

const Spaces = preload("res://scripts/runtime/networked_gameplay/planet_duo/nested_space.gd")
const Stock = preload("res://scripts/runtime/networked_gameplay/planet_duo/nested_inventory.gd")
const NESTED_VIEW := "res://scripts/runtime/networked_gameplay/planet_duo/nested_view.gd"
var space := Spaces.new()
var items := int(OS.get_environment("DWS_NESTED_ITEMS"))
var elastic := OS.get_environment("DWS_NESTED_ELASTIC") == "1"
var retire_room := OS.get_environment("DWS_NESTED_RETIRE") == "1"
var occupied_ticks := 0
var parking := false
var released := false
var stock: RefCounted
var actions := {}
var cursor := 0
var sent_revision := {}
var held_keys := {}
var door_receipts := {}
var empty_ticks := 0
var bag := PackedInt32Array()
var revision := -1


func _initialize() -> void:
	view_path = NESTED_VIEW
	servers = ["A", "B", "C"]
	super._initialize()


func _configure() -> bool:
	replica.space = space
	if role == "gateway":
		router.space = space
		router.layout = Spaces.DOOR_OPEN if elastic else Spaces.INITIAL
		stock = Stock.new()
		if not stock.setup(players, items):
			return false
		router.world = stock
		router.compact_inventory = true
		for p in players:
			actions[p] = []
		print("STOCK ", players.size(), " ", items)
	elif role in servers:
		worker.space = space
	return true


func _spawn_position(p: String) -> Vector2:
	var i := int(p.substr(1)) - 1
	return Vector2(-8, -0.65) if i % 2 == 0 else Vector2(3.5, 0.65)


func _receive(peer: String, msg: Dictionary) -> void:
	if retire_room and role == "C" and msg.has("park"):
		if not worker.slots.is_empty():
			return fail("shutdown with live roles")
		send_to("gateway", {"vacated": true})
		return
	if retire_room and role == "C" and msg.has("shutdown"):
		print("VACATED C")
		quit()
		return
	if role == "gateway" and parking and msg.has("vacated") and identities.get(peer) == "C":
		send_to("C", {"shutdown": true})
		identities.erase(peer)
		peers.erase("C")
		servers.erase("C")
		released = true
		_record("RELEASE C %d" % router.ticks)
		return
	super._receive(peer, msg)


func _lost(id: String) -> void:
	var p: String = identities.get(id, "")
	sent_revision.erase(p)
	super._lost(id)


func _report_carry(m: Dictionary, reply: Dictionary) -> void:
	var s: Dictionary = reply.state
	if not load_run:
		_record("POSITION %s %d %s" % [m.p, m.epoch, s.pos])
	_record("MANIFEST %s %d %s %d %d %s" % [m.p, m.epoch, s.domain,
		s.inventory.revision, s.inventory.count, Marshalls.raw_to_base64(s.inventory.ids.to_byte_array())])


func _handle_input(source: String, m: Dictionary) -> void:
	router.input(source, m.axis)
	if m.has("action"):
		if m.action not in ["give", "build", "door"] or not m.get("op") is String or m.op.length() > 80:
			return fail("action")
		if actions[source].size() >= 32:
			return fail("action overflow")
		actions[source].append({"kind": m.action, "op": source + "/" + m.op})


func _act(p: String, action: Dictionary) -> void:
	var r: Dictionary = router.routes[p]
	var pos: Vector2 = r.state.pos
	var result: Dictionary
	var target := "-"
	var to := "-"
	match action.kind:
		"give":
			# Each load-test pair occupies the same lanes as the two humans.
			target = players[(int(p.substr(1)) - 1) ^ 1]
			var other: Dictionary = router.routes[target]
			var there: Vector2 = other.state.pos
			to = other.owner
			if other.wait != "":
				r.hold_once = true
				return
			if not peers.has(target) or pos.distance_to(there) > 3.5 or not space.visible(pos, there, router.layout, false):
				result = {"ok": false}
			else:
				result = stock.give(p, target, action.op)
		"build":
			result = stock.build(p, action.op)
		"door":
			var open := not bool(router.layout & Spaces.DOOR_OPEN)
			var allowed := space.room_axes(pos).length() <= 3.5
			# Never close over a player or change the rules during a handoff.
			for route in router.routes.values():
				if route.wait != "":
					for candidate in router.routes.values():
						if candidate.wait == "":
							candidate.hold_once = true
					return
				var local := space.room_axes(route.state.pos)
				if not open and absf(local.x) < 0.45 and absf(local.y) < 1.9:
					allowed = false
			if door_receipts.has(action.op):
				result = {"ok": door_receipts[action.op], "replay": true}
			else:
				if allowed:
					router.layout = Spaces.update(router.layout, Spaces.DOOR_OPEN, open)
				door_receipts[action.op] = allowed
				result = {"ok": allowed}
	actions[p].pop_front()
	_record("ACTION %s %s %s %s %s %s %s %d %s" % [p, action.kind, target, r.owner,
		to, result.ok, result.get("replay", false), result.get("item", 0), action.op])


func _advance(_now: int) -> void:
	var occupants := 0
	var applied := 0
	var next := cursor
	for offset in players.size():
		var index := (cursor + offset) % players.size()
		var p: String = players[index]
		var r: Dictionary = router.routes[p]
		if r.state.domain == "room":
			occupants += 1
		# Spread costly graph mutations across ticks, keeping both participants
		# at committed states. No actions are executed on a frozen route.
		if r.wait == "" and not actions[p].is_empty() and applied < 8:
			_act(p, actions[p].front())
			applied += 1
			next = (index + 1) % players.size()
	cursor = next
	if retire_room:
		occupied_ticks = occupied_ticks + 1 if occupants == players.size() else 0
		if occupied_ticks == 24 and (router.layout & Spaces.ROOM_SERVER):
			router.layout = Spaces.update(router.layout, Spaces.ROOM_SERVER, false)
			_record("ASSIGN room B %d %d" % [occupants, router.layout])
		if not parking and not (router.layout & Spaces.ROOM_SERVER):
			for r in router.routes.values():
				if r.owner == "C" or r.dest == "C" or r.state.layout < router.layout:
					return
			parking = true
			send_to("C", {"park": true})
		return
	if not elastic:
		return
	empty_ticks = empty_ticks + 1 if occupants == 0 else 0
	var delegated := bool(router.layout & Spaces.ROOM_SERVER)
	var threshold := maxi(2, players.size() / 2)
	if (not delegated and occupants >= threshold) or (delegated and empty_ticks >= 30):
		router.layout = Spaces.update(router.layout, Spaces.ROOM_SERVER, not delegated)
		_record("ASSIGN room %s %d %d" % ["B" if delegated else "C", occupants, router.layout])


func _publish() -> void:
	var frames := {}
	var wall: PackedInt32Array = stock.attached()
	for p in players:
		var frame: Dictionary = router.published[p].duplicate()
		frame.erase("inventory")
		var inventory: Dictionary = stock.snapshot(p)
		frame.bag_count = inventory.count
		frame.revision = inventory.revision
		frame.parts = wall.size()
		frames[p] = frame
	for i in players.size():
		var p: String = players[i]
		if not peers.has(p) or (load_run and (router.ticks + i) % 6 != 0):
			continue
		var other: String = players[i ^ 1]
		var mine: Dictionary = frames[p].duplicate()
		# Supply only my own manifest on join and on change, never the other
		# player's item IDs. Motion and inventory use separate revisions.
		if sent_revision.get(p, -1) != mine.revision:
			mine.ids = stock.snapshot(p).ids
			sent_revision[p] = mine.revision
		var remote: Dictionary = frames[other].duplicate()
		remote.visible = space.visible(mine.pos, remote.pos, mine.layout)
		send_to(p, {p: mine, other: remote})


func _snapshot(states: Dictionary) -> void:
	if not states.has(role):
		return fail("missing self")
	var mine: Dictionary = states[role]
	if mine.revision < revision or (mine.revision != revision and not mine.has("ids")):
		return fail("inventory revision")
	if mine.has("ids"):
		bag = mine.ids
		revision = mine.revision
		print("BAG ", role, " ", revision, " ", Marshalls.raw_to_base64(bag.to_byte_array()))
	if bag.size() != mine.bag_count:
		return fail("inventory count")
	super._snapshot(states)


func _on_drain() -> bool:
	if (retire_room and not released) or not stock.audit():
		return false
	for p in players:
		var current: Dictionary = stock.snapshot(p)
		if current != router.published[p].inventory or not actions[p].is_empty():
			return false
		_record("FINAL %s %d %s" % [p, current.revision, Marshalls.raw_to_base64(current.ids.to_byte_array())])
	_record("WALL " + JSON.stringify(Array(stock.attached())))
	return true


func _input_tick() -> void:
	if not seen.has(role):
		return
	var axis := Vector2.ZERO
	var commands := []
	if view != null:
		axis = view.read_axis()
		if axis != Vector2.ZERO or Input.is_physical_key_pressed(KEY_SPACE):
			auto_run = false
		if Input.is_physical_key_pressed(KEY_F):
			auto_run = true
		if view.consume_build():
			commands.append("build")
		for key in [KEY_G, KEY_T]:
			var pressed := Input.is_physical_key_pressed(key)
			if pressed and not held_keys.get(key, false):
				commands.append("give" if key == KEY_G else "door")
			held_keys[key] = pressed
	if auto_run:
		var pos: Vector2 = seen[role].pos
		if pos.x >= 3.5:
			direction = -1
		elif pos.x <= -8:
			direction = 1
		axis = Vector2(direction, clampf((-0.65 if role == "P1" else 0.65) - pos.y, -1, 1))
	if commands.is_empty():
		send_to("gateway", {"axis": axis})
	for action in commands:
		var op := "%s-%d-%d" % [action, OS.get_process_id(), Time.get_ticks_usec()]
		send_to("gateway", {"axis": axis, "action": action, "op": op})
