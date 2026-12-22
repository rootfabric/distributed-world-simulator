extends "res://scripts/runtime/networked_gameplay/planet_duo/duo.gd"

const Map = preload("res://scripts/runtime/networked_gameplay/planet_duo/relay_space.gd")
const Workshop = preload("res://scripts/runtime/networked_gameplay/planet_duo/relay_workshop.gd")
const Pilot = preload("res://scripts/runtime/networked_gameplay/planet_duo/relay_pilot.gd")
const KEYS := {KEY_Q:"handle", KEY_C:"craft", KEY_G:"give", KEY_B:"build", KEY_X:"remove", KEY_T:"sail", KEY_ENTER:"again"}
const Monitor = preload("res://scripts/runtime/networked_gameplay/planet_duo/world_monitor.gd")
const Delivery = preload("res://scripts/runtime/networked_gameplay/planet_duo/relay_delivery.gd")
const Publisher = preload("res://scripts/runtime/networked_gameplay/planet_duo/relay_publisher.gd")
const Routes = preload("res://scripts/runtime/networked_gameplay/planet_duo/visibility_routes.gd")
var delivery := Delivery.new()
var publisher := Publisher.new()
var replica_stream := VisibilityStream.new()
var projections := {}
var ranges := {}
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


func _tick(now: int) -> void:
	# A burst of concurrent handoffs shares the ordered regional link. Apply
	# backpressure before scheduling more simulation work, never drop a cut.
	if delivery.cuts.size() >= Delivery.MAX_PENDING:
		var oldest: Dictionary = delivery.cuts[delivery.cuts.keys().front()]
		if now - oldest.sent > 3000:
			return fail("regional publication timeout " + str(oldest.answers.keys()))
		return
	super._tick(now)


func _record(line: String) -> void:
	super._record(line)
	if role == "gateway":
		monitor.record(line)


func _receive(peer: String, msg: Dictionary) -> void:
	if role in servers and ready and msg.has("sample"):
		var answer := publisher.sample(role, msg.sample, ranges)
		if answer.has("error"):
			return fail(answer.error)
		send_to("gateway", {"publication":answer})
	elif role in servers and ready and msg.has("replicas"):
		var error := replica_stream.receive(msg.replicas)
		if error != "":
			return fail(error)
		projections = Routes.replicas(replica_stream.visible, role, msg.tick)
		if projections.has("error"):
			return fail(projections.error)
	else:
		super._receive(peer, msg)


func _gateway(sender: String, m: Dictionary) -> void:
	if m.has("publication") and identities.get(sender) in servers:
		delivery.reply(self, identities[sender], m.publication)
		return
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
		for kind in ["crate", "building", "ship", "container"]:
			var raw := OS.get_environment("DWS_" + kind.to_upper() + "_RANGE_M")
			if not raw.is_empty():
				if not raw.is_valid_float() or not is_finite(float(raw)) or float(raw) < 0 or float(raw) > VisibilityIndex.MAX_RANGE:
					return false
				ranges[kind] = float(raw)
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
			jobs[p].append({"kind":m.action,"op":p + "/" + m.op,"rev":m.get("revision",-1),
				"round":m.get("round_id",-1),"layout":m.get("layout",-1),
				"partner":m.partner if m.get("partner") is String else ""})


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
			if cmd.kind == "give" and cmd.partner in players and peers.has(cmd.partner):
				# Bind to the selected avatar. A delayed command cannot retarget
				# another neighbour or disclose a guessed, invisible player.
				var other: Dictionary = router.routes[cmd.partner]
				var gap: float = s.pos.distance_to(other.state.pos)
				if gap <= player_radius and outbound.has(p) and outbound[p].visible.has(cmd.partner):
					if other.wait != "":
						r.hold_once = true
						return
					partner = cmd.partner
					distance = gap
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
	var recipients := {}
	for p in players:
		var s: Dictionary = router.published[p].duplicate()
		s.erase("inventory")
		var bag: Dictionary = stock.bags[p]
		if stock.has_method("carried_chest"):
			s.chest_held = stock.carried_chest(p)
			if stock.has_method("towing"):
				s.towing = stock.towing(p)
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
		# A navigation marker is a stationary loading point. Never copy the
		# ferry's moving position into the private actor payload.
		s.target = _target(p,s.cargo,s.ship_x) if phase != "FLIGHT" else Vector2.ZERO
		s.interact = _usable(p,s,s.cargo)
		frames[p] = s
	var index := _actor_index(frames)
	var connected := peers.size() == servers.size() + players.size()
	var can_depart: bool = phase == "LOAD" and not started_trip and frames.values().all(
		func(s): return s.online and s.owner == "C")
	for i in players.size():
		var p: String = players[i]
		if not peers.has(p) or (load_run and (router.ticks + i) % 6 != 0):
			continue
		var mine: Dictionary = frames[p].duplicate()
		# Cooperative permissions are independent of visibility. Never substitute
		# a hidden actor's position, owner or inventory for these signals.
		mine.partner_online = connected
		mine.cargo_started = started_trip
		mine.sail_ready = can_depart
		mine.notice = notices[p].text if notices.has(p) and notices[p].until > router.ticks else ""
		mine.erase("ship_x")
		if stock.has_method("personal_workshop"):
			mine.bench = stock.personal_workshop(p)
		if stock.has_method("storage_view"):
			mine.storage = stock.storage_view(p,mine.pos,mine.owner == "C",frames[p].ship_x)
		if sent.get(p, -1) != mine.revision:
			mine.ids = stock.snapshot(p).ids
			sent[p] = mine.revision
		var allowed = _bot_interest(p, frames) if load_run else null
		var visible: Dictionary = index.query(mine.pos, p, VisibilityIndex.MAX_RANGE, Callable(), allowed)
		recipients[p] = {"own":mine, "visible":visible}
	delivery.begin(self, frames, recipients)


# The synthetic load generator samples four nearby avatars. Real sessions
# see every eligible actor. No peer has a permanently assigned neighbour.
func _bot_interest(p: String, frames: Dictionary) -> Array:
	var point: Vector2 = frames[p].pos
	var by_distance := {}
	var result := []
	for id in frames:
		if id == p or not frames[id].online:
			continue
		var distance := point.distance_squared_to(frames[id].pos)
		var slot := result.size()
		while slot > 0 and by_distance[result[slot-1]] > distance:
			slot -= 1
		if slot < 4:
			result.insert(slot,id)
			by_distance[id] = distance
			if result.size() > 4:
				result.pop_back()
	return result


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
		if msg.get("action") == "give":
			msg.partner = Replica.nearest(seen, role)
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
		var other: Dictionary = seen.get(Replica.nearest(seen, role), {})
		msg = _pilot_controls(s, other, msg)
		if msg.has("use"):
			if auto_sent == s.revision:
				msg.erase("use")
			else:
				auto_sent = s.revision
	_send_controls(msg)
