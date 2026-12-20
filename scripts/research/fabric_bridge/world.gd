extends RefCounted
## Server-side fixed step shared by the local interactive scene and the loopback trial.
const Owner = preload("res://scripts/research/fabric_bridge/lab_owner.gd")
const F = preload("res://scripts/research/fabric_bridge/structures.gd")
const U = preload("res://scripts/research/fabric_bake0/fabric_bake_contract_utils_v1.gd")
const STEP := 1.0 / 60.0
const LENGTH := 16.0
var owner = Owner.new()
var players := [{"x": -1.0, "y": 0.0, "v": 0.0, "kg": 80.0},
	{"x": 17.0, "y": 0.0, "v": 0.0, "kg": 80.0}]
var response := {}
var last_events := []
var tick := 0
var last_revision := -1
var last_lease := 0


func start(saved := {}) -> Dictionary:
	if saved.is_empty():
		var init: Dictionary = owner.setup(F.bridge())
		if not init.success:
			return init
	else:
		if saved.get("digest") != Owner._digest(saved.get("state", {})):
			return U.failure("WORLD_CORRUPT")
		var result := Owner.restore(saved.state.owner)
		if not result.success:
			return result
		owner = result.details.owner
		players = saved.state.players.duplicate(true)
		tick = saved.state.tick
	last_revision = -1
	last_lease = 0
	return refresh()


func save() -> Dictionary:
	var state := {"players": players.duplicate(true), "tick": tick, "owner": owner.save()}
	return {"state": state, "digest": Owner._digest(state)}


func refresh() -> Dictionary:
	if owner.truss != null and owner.truss.basis.is_empty():
		var baked: Dictionary = owner.truss.bake(owner.data.deck)
		if not baked.success and baked.error_code != "TRUSS_FULL_ONLY":
			return baked
	var live := []
	for p in players:
		if p.y == 0.0 and p.v == 0.0:
			live.append(p)
	var settled: Dictionary = owner.settle(live)
	if not settled.success:
		return settled
	response = settled.details.get("response", {})
	if not settled.details.events.is_empty():
		last_events = settled.details.events
	last_revision = owner.data.snapshot.state_revision
	last_lease = owner.epoch
	return U.success()


func _select_brace(action: String) -> String:
	var fallback := ""
	for panel in owner.panels():
		for brace in panel:
			if action == "cut":
				if not brace.rising and not brace.broken:
					return brace.id
			elif brace.broken:
				if panel.size() == 2 and panel[0].broken and panel[1].broken:
					if brace.rising == (action == "upgrade"):
						return brace.id
				elif fallback.is_empty():
					fallback = brace.id
	return fallback


func command(action: String, index: int) -> Dictionary:
	if index < 0 or index >= players.size():
		return U.failure("WORLD_PLAYER")
	match action:
		"cut", "repair", "upgrade":
			var id := _select_brace(action)
			if id.is_empty():
				return U.failure("LAB_NO_CHANGE")
			var verb := "break" if action == "cut" else action
			var result: Dictionary = owner.edit("edit/%d" % last_revision, owner.data.snapshot.checksum, owner.epoch, verb, id)
			if not result.success:
				return result
		"bank":
			players[index].x = -1.0 if index == 0 else 17.0
			players[index].y = 0.0
			players[index].v = 0.0
		"cargo":
			players[index].kg = 400.0 if players[index].kg == 80.0 else 80.0
		"transfer":
			var result: Dictionary = owner.transfer()
			if not result.success:
				return result
			owner = result.details.owner
		_:
			return U.failure("WORLD_COMMAND")
	return refresh()


func step(directions: Array) -> Dictionary:
	if directions.size() != players.size():
		return U.failure("WORLD_INPUT")
	for direction in directions:
		if not U.is_finite_number(direction) or absf(direction) > 1.0:
			return U.failure("WORLD_INPUT")
	var changed: bool = owner.data.snapshot.state_revision != last_revision or owner.epoch != last_lease
	for i in players.size():
		var p: Dictionary = players[i]
		if p.y == 0.0 and directions[i] != 0.0:
			p.x = clampf(p.x + 3.0 * STEP * directions[i], -2, LENGTH + 2)
			changed = true
	if changed:
		var result := refresh()
		if not result.success:
			return result
	for p in players:
		var over_void: bool = p.x > 0 and p.x < LENGTH and owner.truss == null
		if p.y > -5.0 and (over_void or p.y < 0.0):
			p.v -= Owner.G * STEP
			p.y = maxf(-5.0, p.y + STEP * p.v)
			if p.y == -5.0:
				p.v = 0.0
	tick += 1
	return U.success()


func view() -> Dictionary:
	var s: Dictionary = owner.data.snapshot
	return {"tick": tick, "revision": s.state_revision, "checksum": s.checksum,
		"epoch": owner.epoch, "bonds": s.bonds.duplicate(true), "players": players.duplicate(true),
		"supported": owner.truss != null, "events": last_events.duplicate(true),
		"mode": response.get("mode", "UNSUPPORTED"), "axial": response.get("axial", {}),
		"peak": response.get("utilization", 0.0), "critical": response.get("critical", "")}
