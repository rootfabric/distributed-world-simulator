extends RefCounted

# A committed checkpoint and one outstanding request per aggregate. Only the
# currently leased regional writer runs game operations. Reads never wait on F.
const Plant = preload("res://scripts/runtime/networked_gameplay/planet_duo/industry/plant.gd")
const Space = preload("res://scripts/runtime/networked_gameplay/planet_duo/industry/space.gd")
const POOL := {"hall":"D","shop":"E","grid":"F"}
const RATE := {"FULL":1,"REDUCED":5,"BACKGROUND":30,"SLEEP":0}
var domains := {}
var stats := {}
var results := {}
var serial := 0
var events := []
var path: String
var jobs := {}
var pending := {}
var solo := false
var transport := Callable()
var writes := 0
var at_tick := 0


func setup(roster: Array, folder: String, send: Callable, one: bool) -> void:
	path = folder
	transport = send
	solo = one
	for id in POOL:
		jobs[id] = []
		domains[id] = {"owner":"","epoch":0,"published":"A","generation":1,"rev":0,"state":Plant.initial(id,roster),
			"last":0,"mode":"SLEEP","hot":0,"cold":0,"load":0,"changed":0,"inflight":{}}
		_prepare(id,"A")


func mark(event: String, id: String, detail: String) -> void:
	var row := {"tick":at_tick,"ms":Time.get_ticks_msec(),"event":event,"domain":id,"detail":detail}
	events.append(row)
	if events.size()>32:
		events.pop_front()
	print("DOMAIN ",JSON.stringify(row))


func _send(id: String, dest: String, msg: Dictionary) -> void:
	serial += 1
	msg.merge({"id":id,"request":serial})
	var d: Dictionary = domains[id]
	d.inflight = {"server":dest,"seq":serial,"op":msg.op,"epoch":msg.epoch,"ms":Time.get_ticks_msec()}
	transport.call(dest,{"domain_job":msg})


func _prepare(id: String, dest: String) -> void:
	var d: Dictionary = domains[id]
	mark("prepare",id,dest)
	_send(id,dest,{"op":"prepare","epoch":d.epoch+1,"state":d.state})


func _save(id: String) -> bool:
	var d: Dictionary = domains[id]
	var name := path.path_join(id+".checkpoint")
	var f := FileAccess.open(name+".tmp",FileAccess.WRITE)
	if f == null: return false
	f.store_var({"epoch":d.epoch,"rev":d.rev,"state":d.state,"owner":d.owner})
	f.close()
	return DirAccess.rename_absolute(name+".tmp",name) == OK


func down(server: String) -> String:
	for id in domains:
		var d: Dictionary = domains[id]
		if d.inflight.get("server") == server:
			d.inflight = {}
			mark("aborted",id,server)
		if d.owner != server:
			continue
		# An acknowledged commit is always durable before its results go out.
		var f := FileAccess.open(path.path_join(id+".checkpoint"),FileAccess.READ)
		if f == null: return "checkpoint missing"
		var checkpoint = f.get_var()
		if checkpoint == null or checkpoint.state != d.state or checkpoint.epoch != d.epoch or checkpoint.rev != d.rev:
			return "checkpoint mismatch"
		d.state = checkpoint.state
		d.owner = ""
		mark("restore",id,server)
	return ""


func reply(sender: String, m: Dictionary) -> String:
	if not domains.has(m.id): return "unknown aggregate"
	var d: Dictionary = domains[m.id]
	var req: Dictionary = d.inflight
	if req.is_empty() or sender != req.server or req.seq != m.request or req.epoch != m.epoch or m.op != req.op:
		return "stale reply"
	if m.has("error"): return m.error
	stats[sender] = {"calls":m.calls,"us":m.us,"reply_ms":Time.get_ticks_msec()-req.ms}
	d.inflight = {}
	if m.op == "prepare":
		if m.checksum != hash(d.state): return "shadow checksum"
		var old: String = d.owner
		if old != "" and old != sender:
			transport.call(old,{"domain_job":{"id":m.id,"op":"revoke","epoch":d.epoch,"request":0}})
		d.epoch = m.epoch
		d.owner = sender
		d.changed = Time.get_ticks_msec()
		if not _save(m.id): return "commit checkpoint"
		_send(m.id,sender,{"op":"grant","epoch":d.epoch})
		mark("commit",m.id,old+">"+sender+" #"+str(d.epoch))
	elif m.op == "grant":
		if m.checksum != hash(d.state): return "activation checksum"
		# Keep the last committed view live through a prepare, failed activation
		# or restart. Only publish the new binding after the shadow is verified.
		d.published = sender
		d.generation = m.epoch
		mark("active",m.id,sender)
	elif m.op == "step":
		if m.id == "shop" and not Plant.conserved(m.state): return "invalid inventory"
		if d.state != m.state:
			d.state = m.state
			d.rev += 1
			if not _save(m.id): return "state checkpoint"
		writes += 1
		if m.result != "":
			var cmd: Dictionary = jobs[m.id].pop_front()
			pending.erase(cmd.p)
			results[cmd.p] = {"seq":cmd.seq,"result":m.result,"action":cmd.action}
			print("ACTION ",cmd.p," ",cmd.seq," ",cmd.action," ",m.result," ",sender)
	return ""


func enqueue(cmd: Dictionary) -> void:
	if not Plant.ACTIONS.has(cmd.action) or pending.has(cmd.p) or cmd.seq <= results.get(cmd.p,{}).get("seq",0):
		return
	pending[cmd.p] = true
	jobs[Plant.ACTIONS[cmd.action]].append(cmd)


func _mode(d: Dictionary, value: String, id: String) -> void:
	if d.mode != value:
		mark("mode",id,value)
		d.mode = value


func update(game, tick: int, now: int) -> String:
	at_tick = tick
	var hall: Dictionary = domains.hall.state
	var shop: Dictionary = domains.shop.state
	var grid: Dictionary = domains.grid.state
	var near := INF
	var inside := 0
	for p in game.router.published:
		if not game.peers.has(p): continue
		var s: Dictionary = game.router.published[p]
		near = minf(near,s.pos.distance_to(Vector2(25,-6)))
		inside += int(s.domain == "shop")
	var energized: bool = grid.watts >= 90
	var demand: bool = shop.machine and shop.input >= 2 and shop.output < Plant.CAPACITY
	var running: bool = demand and energized
	# Work units are active geometry, contacts/material, and connected devices.
	# Requiring sustained demand keeps brief passers-by from moving an entire site.
	var load := {"hall":int(hall.built)*12,"shop":int(shop.machine)*5+shop.input+shop.loose.size()+inside*3,
		"grid":int(grid.generator)*3+int(grid.lamp)*3+int(shop.machine)*5}
	for id in domains:
		var d: Dictionary = domains[id]
		var processing: bool = running and id != "hall"
		d.load = load[id] if near <= 8 else 0
		var mode := "FULL" if near < 5 else ("REDUCED" if near <= 8 else ("BACKGROUND" if processing else "SLEEP"))
		_mode(d,mode,id)
		d.hot = d.hot+1 if d.load >= 10 else 0
		d.cold = d.cold+1 if d.load <= 5 else 0
		if not d.inflight.is_empty():
			if now-d.inflight.ms > 3500: return "domain timeout "+id
			continue
		if d.owner == "":
			if game.peers.has("A"): _prepare(id,"A")
			continue
		var target: String = d.owner
		if not solo and now-d.changed > 450:
			if d.hot >= 10: target = POOL[id]
			if d.cold >= 45: target = "A"
		if target != d.owner and game.peers.has(target):
			_prepare(id,target)
			continue
		var cmd: Dictionary = jobs[id].front() if not jobs[id].is_empty() else {}
		var clock_due: bool = id == "shop" and ((running and tick-d.last >= RATE[mode]) or shop.energized != energized)
		var circuit_due: bool = id == "grid" and bool(grid.watts >= 90) != bool(grid.on and grid.generator and demand)
		if cmd.is_empty() and not clock_due and not circuit_due:
			continue
		var blocked := false
		if not cmd.is_empty():
			if game.router.routes[cmd.p].wait != "": continue
			cmd = game.bind(cmd)
			if id == "hall":
				# Keep the doorway clear until both workers see its new state.
				if game.router.routes.values().any(func(r): return r.wait != ""): continue
				for r in game.router.routes.values():
					var pt: Vector2 = r.state.pos
					blocked = blocked or (not Space.clear_floor(pt,Space.BUILT|Space.SHUT))
		d.last = tick
		_send(id,d.owner,{"op":"step","epoch":d.epoch,"cmd":cmd,"tick":tick,
			"power":energized,"machine":demand,"obstructed":blocked,"layout":game.router.layout})
	return ""
