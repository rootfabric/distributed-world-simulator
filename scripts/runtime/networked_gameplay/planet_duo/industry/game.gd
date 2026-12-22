extends "res://scripts/runtime/networked_gameplay/planet_duo/duo.gd"

const Space = preload("res://scripts/runtime/networked_gameplay/planet_duo/industry/space.gd")
const Plant = preload("res://scripts/runtime/networked_gameplay/planet_duo/industry/plant.gd")
const Director = preload("res://scripts/runtime/networked_gameplay/planet_duo/industry/director.gd")
const Executor = preload("res://scripts/runtime/networked_gameplay/planet_duo/industry/executor.gd")
const Interest = preload("res://scripts/runtime/networked_gameplay/planet_duo/industry/interest.gd")
const Driver = preload("res://scripts/runtime/networked_gameplay/planet_duo/industry/driver.gd")
const Routing = preload("res://scripts/runtime/networked_gameplay/planet_duo/industry/router.gd")
const Routes = preload("res://scripts/runtime/networked_gameplay/planet_duo/visibility_routes.gd")
const ACTIONS := {KEY_B:"build",KEY_O:"door",KEY_U:"generator",KEY_L:"lamp",KEY_K:"switch",
	KEY_M:"machine",KEY_H:"load",KEY_E:"collect",KEY_Q:"drop",KEY_G:"give",KEY_C:"craft",KEY_T:"sail"}
var folder := OS.get_environment("DWS_DUO_OUT")
var fault := OS.get_environment("DWS_INDUSTRY_FAULT")
var space := Space.new()
var director := Director.new()
var executor := Executor.new()
var interest := Interest.new()
var ghosts := VisibilityStream.new()
var projections := {}
var driver := Driver.new()
var missing := {}
var boarding := false
var sailing := false
var arrived := false
var leg := 0
var pending := {}
var sequence := 0
var keys := {}
var metrics := {}
var step_us := 0
var sample_no := 0
var last_layout := -1


func _initialize() -> void:
	servers = ["A","B","C","D","E","F"]
	view_path = "res://scripts/runtime/networked_gameplay/planet_duo/industry/view.gd"
	super._initialize()


func _configure() -> bool:
	capture = false
	replica.space = space
	if role == "gateway":
		router = Routing.new()
		router.space = space
		router.record = _record
	elif role in servers:
		worker.space = space
	elif view != null:
		view.touring = true
		view.building = false
		view.pilot_requested.connect(_pilot)
	return true


func _spawn_position(p: String) -> Vector2:
	return Vector2(-7.2,Space.lane(p))


func _begin() -> void:
	super._begin()
	director.setup(players,folder,send_to,OS.get_environment("DWS_INDUSTRY_ONE")=="1")


func _lost(peer: String) -> void:
	var who: String = identities.get(peer,"")
	if role == "gateway" and who in servers and ready:
		missing[who] = Time.get_ticks_msec()
		identities.erase(peer)
		peers.erase(who)
		interest.copies.erase(who)
		interest.counts.erase(who)
		print("OFFLINE_SERVER ",who)
		var problem := director.down(who)
		if problem != "": fail(problem)
		return
	super._lost(peer)


func send_to(dest: String, data: Dictionary) -> void:
	if not missing.has(dest):
		super.send_to(dest,data)


func _receive(peer: String, m: Dictionary) -> void:
	if role in servers:
		if m.has("recover"):
			worker.slots = m.recover
		if m.has("ghosts"):
			var err := ghosts.receive(m.ghosts)
			if err != "": return fail(err)
			projections = Routes.replicas(ghosts.visible,role,m.tick)
			if projections.has("error"): return fail(projections.error)
			return
		if m.has("domain_job"):
			var job: Dictionary = m.domain_job
			var answer := executor.handle(job)
			if role == "E" and fault == "prepare" and job.op == "prepare":
				print("FAULT PREPARE")
				quit(77)
				return
			if role == "F" and fault == "active" and job.op == "grant":
				print("FAULT GRANT")
				quit(77)
				return
			if role == "E" and fault == "collect" and job.op == "step" and job.cmd.get("action") == "collect" and answer.get("result") == "OK":
				print("FAULT COLLECT ",job.cmd.p," ",job.cmd.seq)
				quit(77)
				return
			if role == "F" and fault == "slow" and job.op == "prepare":
				OS.delay_msec(900)
				fault = ""
			if job.op == "revoke":
				if answer.has("error"): fail(answer.error)
			else:
				send_to("gateway",{"reply":answer})
			return
		if m.has("heartbeat"):
			send_to("gateway",{"report":{"slots":worker.slots.size(),"copies":projections.size(),
				"calls":executor.calls,"us":executor.spent_us,"writers":executor.writers.keys(),
				"pid":OS.get_process_id(),"step_us":step_us,"step_count":sample_no}})
			return
	super._receive(peer,m)


func _worker(m: Dictionary) -> void:
	var begin := Time.get_ticks_usec()
	super._worker(m)
	step_us += Time.get_ticks_usec()-begin
	sample_no += 1


func _gateway(peer: String, m: Dictionary) -> void:
	var sender: String = identities.get(peer,"")
	var joining: String = m.get("hello","")
	if sender == "" and missing.has(joining) and m.get("key") == OS.get_environment("DWS_DUO_KEY"):
		peers[joining] = peer
		identities[peer] = joining
		missing.erase(joining)
		send_to(joining,{"start":true})
		send_to(joining,router.recovery(joining))
		print("REJOIN_SERVER ",joining)
		return
	if sender in servers:
		if m.has("reply"):
			var problem := director.reply(sender,m.reply)
			if problem != "": fail(problem)
			return
		if m.has("report"):
			metrics[sender] = m.report
			return
	super._gateway(peer,m)


func can_sail() -> bool:
	if arrived or sailing: return false
	for p in players:
		if not peers.has(p) or not router.published.has(p) or router.published[p].owner != "C":
			return false
	return true


func _handle_input(p: String, m: Dictionary) -> void:
	router.input(p,m.axis)
	if m.get("action") == "sail":
		if can_sail(): boarding = true
		return
	if not m.get("action") is String or not m.get("seq") is int or m.seq <= 0:
		return
	if not m.get("target","") is String or not m.get("other","") is String: return
	director.enqueue({"p":p,"seq":m.seq,"action":m.action,"target":m.get("target",""),"other":m.get("other","")})


func bind(cmd: Dictionary) -> Dictionary:
	var job := cmd.duplicate()
	var s: Dictionary = router.routes[cmd.p].state
	job.merge({"pos":s.pos,"domain":s.domain,"ship_x":s.ship_x,"allowed":false})
	if cmd.other in players and peers.has(cmd.other) and outbound.has(cmd.p) and outbound[cmd.p].visible.has(cmd.other):
		var other: Dictionary = router.routes[cmd.other].state
		job.allowed = s.pos.distance_to(other.pos)<=3 and Space.sight(s.pos,other.pos,router.layout,false)
	return job


func _advance(now: int) -> void:
	for server in missing:
		if now-missing[server]>3000: return fail("rejoin timeout "+server)
	var problem := director.update(self,router.ticks,now)
	if problem != "": return fail(problem)
	var ds := director.domains
	if ds.hall.inflight.get("op") == "step":
		for route in router.routes.values():
			if route.wait == "": route.hold_once = true
	if boarding or sailing:
		if router.routes.values().any(func(r): return r.wait != ""):
			for route in router.routes.values():
				if route.wait == "": route.hold_once = true
		elif sailing or (can_sail() and Space.on_deck(router.routes)):
			boarding = false
			sailing = true
			leg += 1
			if leg == Space.TRAVEL+1:
				sailing = false
				arrived = true
				print("DOCK ",router.ticks)
		else:
			boarding = false
	var bits := leg
	if ds.hall.state.built: bits |= Space.BUILT
	if ds.hall.state.closed: bits |= Space.SHUT
	if ds.hall.published == "D": bits |= Space.HALL
	if ds.shop.published == "E": bits |= Space.SHOP
	if bits != last_layout:
		router.layout = (router.layout / Space.REV + 1)*Space.REV + bits
		last_layout = bits


func _publish() -> void:
	interest.publish(self)
	if router.ticks % 9 == 0:
		for server in servers: send_to(server,{"heartbeat":router.ticks})
		_dashboard()
	if checking:
		var ds := director.domains
		var s: Dictionary = ds.shop.state
		var owners := {}
		for key in ds: owners[key] = ds[key].owner
		print("CUT ",JSON.stringify([router.ticks,owners,s.input,s.output,s.made,s.heat,ds.grid.state.watts,
			ds.hall.state.closed,ds.shop.mode,interest.counts,director.writes]))


func _dashboard() -> void:
	var domains := {}
	var actors := {}
	for id in director.domains:
		var d: Dictionary = director.domains[id]
		domains[id] = {"server":d.owner,"epoch":d.epoch,"revision":d.rev,"mode":d.mode,
			"work":d.load,"pending":d.inflight.get("op","")}
	for p in router.published:
		var s: Dictionary = router.published[p]
		actors[p] = {"id":p,"x":s.pos.x,"z":s.pos.y,"domain":s.domain,"server":s.owner,"epoch":s.epoch}
	var state := director.domains
	var s: Dictionary = state.shop.state
	var file := FileAccess.open(folder.path_join("world.json"),FileAccess.WRITE)
	if file != null:
		file.store_string(JSON.stringify({"tick":router.ticks,"domains":domains,"actors":actors,
			"servers":metrics,"events":director.events,"ship":Space.ship(Space.leg(router.published.P1.layout)),"missing":missing.keys(),
			"watts":state.grid.state.watts,"made":s.made,"heat":s.heat,"input":s.input,"output":s.output,
			"door":not state.hall.state.closed,"loose":s.loose.size(),"built":state.hall.state.built}))
		file.close()


func _pilot(enabled: bool) -> void:
	auto_run = enabled


func _input_tick() -> void:
	if not seen.has(role): return
	var s: Dictionary = seen[role]
	var msg := {"axis":Vector2.ZERO}
	if not pending.is_empty() and s.ack.get("seq",0) >= sequence:
		if pending.automatic: driver.received(s.ack)
		pending = {}
	if view != null:
		msg.axis = view.read_axis()
		if msg.axis != Vector2.ZERO or view.take_manual(): auto_run = false
		for key in ACTIONS:
			var down := Input.is_physical_key_pressed(key)
			if down and not keys.get(key,false) and pending.is_empty():
				auto_run = false
				msg.action = ACTIONS[key]
			keys[key] = down
	if auto_run and pending.is_empty():
		msg.merge(driver.drive(s),true)
	if msg.has("action") and msg.action != "sail":
		sequence = maxi(sequence,s.ack.get("seq",0))+1
		msg.seq = sequence
		if msg.action == "give": msg.other = Replica.nearest(seen,role)
		if msg.action == "drop":
			var reach := 1.55
			for item in s.loose:
				if s.pos.distance_to(item.pos) <= reach:
					msg.target = "item/%d" % item.id
					reach = s.pos.distance_to(item.pos)
		pending = msg.duplicate()
		pending.automatic = auto_run
	send_to("gateway",msg)


func _snapshot(states: Dictionary) -> void:
	super._snapshot(states)
	if failed: return
	var s: Dictionary = states[role]
	if checking:
		var other: Dictionary = states.get("P2" if role == "P1" else "P1",{})
		print("VIEW ",JSON.stringify([s.tick,s.seq,s.epoch,s.owner,s.domain,s.pos.x,s.pos.y,
			other.get("seq",-1),s.fixtures.keys(),s.loose.size(),s.scrap,s.kits,s.ack,Time.get_ticks_msec(),s.ship_x,Space.leg(s.layout),s.ship_visible]))
