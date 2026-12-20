extends "res://scripts/runtime/networked_gameplay/planet_duo/duo.gd"

const Map = preload("res://scripts/runtime/networked_gameplay/planet_duo/relay_space.gd")
const Workshop = preload("res://scripts/runtime/networked_gameplay/planet_duo/relay_workshop.gd")
const Pilot = preload("res://scripts/runtime/networked_gameplay/planet_duo/relay_pilot.gd")
const KEYS := {KEY_Q:"handle", KEY_C:"craft", KEY_G:"give", KEY_B:"build", KEY_X:"remove", KEY_T:"sail", KEY_ENTER:"again"}
const Monitor = preload("res://scripts/runtime/networked_gameplay/planet_duo/world_monitor.gd")
var monitor := Monitor.new()
var space := Map.new()
var stock: RefCounted
var jobs := {}
var notices := {}
var held := {}
var sent := {}
var phase := "LOAD"
var round_id := 1
var remaining := 0
var elapsed_ms := 0
var best_ms := 0
var clock_start := 0
var free_away := false
var free_trip := false
var requested := ""
var sailed := {}
var local_id := 0
var instance := "%d-%d" % [OS.get_process_id(), int(Time.get_unix_time_from_system()*1000000)]
var items := int(OS.get_environment("DWS_RELAY_ITEMS"))
var auto_sent := -1
var cursor := 0
var started_trip := false


func _initialize() -> void:
	view_path = "res://scripts/runtime/networked_gameplay/planet_duo/relay_view.gd"
	servers = ["A", "B", "C"]
	super._initialize()


func _new_workshop() -> RefCounted:
	return Workshop.new()


func _process(delta: float) -> bool:
	var exit_requested := super._process(delta)
	if not failed and monitor.peer != null:
		monitor.poll(self, Time.get_ticks_msec())
	return exit_requested


func _record(line: String) -> void:
	super._record(line)
	if role == "gateway":
		monitor.record(line)


func _gateway(sender: String, m: Dictionary) -> void:
	var joining: bool = m.get("hello") in players and not identities.has(sender)
	super._gateway(sender, m)
	if joining and identities.get(sender) == m.hello:
		monitor.note("join", m.hello)
	if monitor.peer != null and router.error == "" and identities.get(sender) in servers:
		for ack in m.get("batch", []):
			if ack.event == "warm":
				monitor.confirm_copy(ack.p, router.routes[ack.p])


func _worker(m: Dictionary) -> void:
	super._worker(m)
	if not failed and monitor.peer != null:
		monitor.commands += 1
		if m.op == "warm":
			monitor.received += 1


func _configure() -> bool:
	if role == "gateway" or role in servers:
		monitor.open(role)
	replica.space = space
	if role == "gateway":
		router.space = space
		stock = _new_workshop()
		if not stock.setup(players, items):
			return false
		router.world = stock
		router.compact_inventory = true
		for p in players:
			jobs[p] = []
		remaining = players.size()
		print("RELAY ", players.size(), " ", items, " ", stock.units)
	elif role in servers:
		worker.space = space
	return true


func _spawn_position(p: String) -> Vector2:
	return Vector2(-7.2,Map.lane(p))


func _lost(id: String) -> void:
	var p: String = identities.get(id, "")
	sent.erase(p)
	if jobs.has(p):
		monitor.note("leave",p)
		jobs[p].clear()
		requested = ""
	super._lost(id)


func _handle_input(p: String, m: Dictionary) -> void:
	router.input(p, m.axis)
	if m.get("use",false):
		m.action = "cell"
	if m.has("action") and m.action in KEYS.values() + ["cell"] and jobs[p].size() < 16:
		if m.get("op") is String and m.op.length() <= 72 and not m.op.is_empty():
			jobs[p].append({"kind":m.action,"op":p + "/" + m.op,"rev":m.get("revision",-1),"round":m.get("round_id",-1),"layout":m.get("layout",-1)})


func _report_carry(m: Dictionary, reply: Dictionary) -> void:
	var s: Dictionary = reply.state
	var bag: Dictionary = s.inventory
	if not load_run:
		_record("POSITION %s %d %s" % [m.p,m.epoch,s.pos])
	_record("CARRY %s %d %d %s %d %d %d %d" % [m.p, m.epoch, bag.cell_id, bag.cargo,
		bag.count, bag.change, bag.materials.size(), bag.bundles.size()])


func _target(p: String, cargo: String, ship_x: float) -> Vector2:
	var x := ship_x
	if cargo == "SOURCE":
		x = -9 if round_id % 2 else 27
	elif phase in ["UNLOAD","WON"] and cargo != "SECURED":
		x = 27 if round_id % 2 else -9
	return Vector2(x, Map.lane(p))


func _usable(p: String, s: Dictionary, cargo: String) -> bool:
	if free_away or phase not in ["LOAD","UNLOAD"] or cargo == "DELIVERED" or (phase == "LOAD" and cargo == "SECURED"):
		return false
	var on_deck := (cargo == "SECURED" or (phase == "LOAD" and cargo == "HELD"))
	return s.domain == ("ship" if on_deck else "planet") and s.pos.distance_to(_target(p,cargo,s.ship_x)) <= Map.REACH


func _notice(p: String, msg: String) -> void:
	notices[p] = {"text":msg, "until":router.ticks + 54}


func _action(p: String, cmd: Dictionary) -> void:
	var r: Dictionary = router.routes[p]
	var s: Dictionary = r.state
	if cmd.kind in ["again","sail"] and peers.size() != servers.size() + players.size():
		_notice(p,"Нет напарника · R для возврата")
		jobs[p].pop_front()
		return
	if cmd.round != round_id:
		jobs[p].pop_front()
		return
	var bag: Dictionary = stock.snapshot(p)
	var result: Dictionary
	match cmd.kind:
		"cell":
			if cmd.rev != bag.revision or not _usable(p,s,bag.cargo):
				_notice(p,"Подойдите к метке")
			else:
				result = stock.advance(p, bag.cargo, cmd.op)
				if result.ok and not result.replay:
					var cargo: Dictionary = stock.snapshot(p)
					_record("CELL %s %d %s %d %s %d %s" % [p,round_id,cargo.cargo,cargo.cell_id,r.owner,cargo.revision,cmd.op])
					started_trip = true
					if cargo.cargo in ["SECURED","DELIVERED"]:
						remaining -= 1
		"sail":
			if sailed.has(cmd.op) or cmd.layout != s.layout:
				jobs[p].pop_front()
				return
			sailed[cmd.op] = true
			if phase == "LOAD" and not started_trip and r.owner == "C":
				requested = p
			else:
				_notice(p,"Рейс без груза · оба на палубе")
		"again":
			if phase == "WON" and cmd.round == round_id:
				requested = p
		_:
			var partner := ""
			var distance := INF
			if cmd.kind == "give":
				partner = players[(int(p.substr(1))-1) ^ 1]
				var other: Dictionary = router.routes[partner]
				if other.wait != "":
					r.hold_once = true
					return
				if peers.has(partner):
					distance = s.pos.distance_to(other.state.pos)
			result = stock.act(p,cmd.kind,cmd.op,s.pos,r.owner=="C",s.ship_x,partner,distance)
			_notice(p,result.notice)
			if result.ok and not result.replay and partner != "":
				_notice(partner,"Получено от " + p)
			_record("WORK %s %s %d %s %s %s %d %s" % [p,cmd.kind,result.id,r.owner,result.ok,result.replay,router.layout,cmd.op])
	jobs[p].pop_front()


func _hold() -> void:
	for r in router.routes.values():
		if r.wait == "":
			r.hold_once = true


func _advance(now: int) -> void:
	var connected := peers.size() == servers.size() + players.size()
	if clock_start != 0 and phase != "WON" and connected:
		elapsed_ms += now - clock_start
	clock_start = now if started_trip and connected else 0
	var idle := true
	var aboard := true
	var spent := 0
	var next := cursor
	for offset in players.size():
		var i := (cursor + offset) % players.size()
		var p: String = players[i]
		var r: Dictionary = router.routes[p]
		aboard = aboard and r.owner == "C"
		if r.wait != "":
			idle = false
			continue
		if not jobs[p].is_empty() and spent < 12:
			_action(p,jobs[p].front())
			spent += 1
			next = (i + 1) % players.size()
		if phase == "LOAD" and stock.cargo_for(p) == "SECURED":
			r.axis = Vector2.ZERO
	cursor = next
	# Shared movement cannot consume a second ship step while one passenger
	# is still completing the first. Grounded players otherwise step independently.
	if phase == "FLIGHT" or remaining == 0 or requested != "":
		if not idle or not connected or router.routes.values().any(func(r): return r.has("hold_once")):
			_hold()
			return
	if phase == "FLIGHT":
		router.layout += 1
		if router.layout % Map.PERIOD == Map.PERIOD-1:
			phase = "LOAD" if free_trip else "UNLOAD"
			free_away = not free_away if free_trip else false
			remaining = players.size()
			_record("DOCK %d %d %s" % [round_id,router.layout,free_trip])
		return
	if phase == "WON" and requested != "":
		if not stock.next_round():
			return fail("reset")
		requested = ""
		elapsed_ms = 0
		clock_start = 0
		round_id += 1
		router.layout += 1
		remaining = players.size()
		started_trip = false
		phase = "LOAD"
		_record("RESET %d" % round_id)
		return
	if phase == "UNLOAD" and remaining == 0:
		phase = "WON"
		remaining = players.size()
		best_ms = elapsed_ms if best_ms == 0 else mini(best_ms,elapsed_ms)
		_record("WIN %d %d %d" % [round_id,elapsed_ms,best_ms])
		return
	if phase == "LOAD" and (remaining == 0 or requested != ""):
		if not aboard or (started_trip and remaining != 0):
			_notice(requested,"Оба игрока должны быть на борту")
			requested = ""
			return
		free_trip = not started_trip
		requested = ""
		phase = "FLIGHT"
		router.layout += 1 if router.layout % Map.PERIOD == 0 else 2
		_record("LAUNCH %d %d %s" % [round_id,router.layout,free_trip])


func _publish() -> void:
	var frames := {}
	var ship_x: float = router.published.P1.ship_x
	var placed: Array = stock.projections(stock.walls,ship_x)
	var loose: Array = stock.projections(stock.loose,ship_x)
	for p in players:
		var s: Dictionary = router.published[p].duplicate()
		s.erase("inventory")
		var bag: Dictionary = stock.bags[p]
		s.cargo = stock.cargo_for(p)
		s.cell_id = stock.cell_for(p)
		s.revision = stock.rev_for(p)
		s.scrap = bag.scrap.size()
		s.kits = bag.kit.size()
		s.change = bag.change
		s.round_id = round_id
		s.phase = phase
		s.online = peers.has(p)
		s.elapsed_ms = elapsed_ms
		s.best_ms = best_ms
		s.source_x = -9.0 if round_id % 2 else 27.0
		s.dest_x = 18.0 - s.source_x
		s.direction = Map.heading(s.layout)
		s.free_away = free_away
		s.target = _target(p,s.cargo,s.ship_x)
		s.interact = _usable(p,s,s.cargo)
		frames[p] = s
	var index := _actor_index(frames)
	for i in players.size():
		var p: String = players[i]
		if not peers.has(p) or (load_run and (router.ticks + i) % 6 != 0):
			continue
		var mine: Dictionary = frames[p].duplicate()
		var other: String = players[i ^ 1]
		# Cooperative permissions are independent of visibility. Never substitute
		# a hidden actor's position, owner or inventory for these signals.
		mine.partner_online = peers.has(other)
		mine.cargo_started = started_trip
		mine.sail_ready = phase == "LOAD" and not started_trip and mine.owner == "C" and (
			mine.partner_online and frames[other].owner == "C")
		mine.notice = notices[p].text if notices.has(p) and notices[p].until > router.ticks else ""
		mine.placed = placed
		mine.loose = loose
		if sent.get(p, -1) != mine.revision:
			mine.ids = stock.snapshot(p).ids
			sent[p] = mine.revision
		_send_view(p, mine, index, other)


func _on_drain() -> bool:
	if not stock.audit():
		return false
	for p in players:
		if stock.snapshot(p) != router.published[p].inventory or not jobs[p].is_empty():
			return false
	_record("CONSERVED %d %d %d %d" % [players.size()*items,stock.units,stock.walls.size(),stock.loose.size()])
	return true


func _send_controls(msg: Dictionary) -> void:
	if msg.has("action") or msg.has("use"):
		local_id += 1
		msg.op = "%s-%d" % [instance,local_id]
		msg.round_id = seen[role].round_id
		msg.layout = seen[role].layout
	send_to("gateway",msg)


func _key_actions() -> Dictionary:
	return KEYS


func _select_driver(axis: Vector2) -> void:
	if axis != Vector2.ZERO or Input.is_physical_key_pressed(KEY_SPACE):
		auto_run = false
	if Input.is_physical_key_pressed(KEY_F):
		auto_run = true


func _pilot_controls(s: Dictionary, other: Dictionary, msg: Dictionary) -> Dictionary:
	if role == "P2" and s.cargo == "SOURCE" and other.get("cargo") == "SOURCE" and not checking:
		# Following only steers P2. Preserve a simultaneous manual cargo request.
		msg.axis = Vector2(clampf((other.pos.x - s.pos.x) * 2,-1,1),clampf(1-s.pos.y,-1,1))
		return msg
	return Pilot.controls(s)


func _input_tick() -> void:
	if not seen.has(role):
		return
	var s: Dictionary = seen[role]
	var msg := {"axis": Vector2.ZERO}
	if view != null:
		msg.axis = view.read_axis()
		_select_driver(msg.axis)
		var actions := _key_actions()
		for key in actions:
			var down := Input.is_physical_key_pressed(key)
			if down and not held.get(key,false):
				_send_controls({"axis":msg.axis, "action":actions[key]})
			held[key] = down
		if view.consume_build():
			msg.use = true
			msg.revision = s.revision
	if auto_run:
		var other: Dictionary = seen.get("P2" if role == "P1" else "P1", {})
		msg = _pilot_controls(s, other, msg)
		if msg.has("use"):
			if auto_sent == s.revision:
				msg.erase("use")
			else:
				auto_sent = s.revision
	_send_controls(msg)
