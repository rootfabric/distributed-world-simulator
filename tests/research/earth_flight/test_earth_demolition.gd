extends SceneTree

const Buildings = preload("res://scripts/world/earth/earth_buildings.gd")
var failed := false


func _initialize() -> void:
	_test.call_deferred()


func check(ok: bool, label: String) -> void:
	if not ok:
		failed = true
		push_error(label)


func _test() -> void:
	var authority := Buildings.new()
	root.add_child(authority)
	authority.setup(true)
	var row := {"transport_session_id":"first", "position":{"x":16.4,"y":0,"z":-13.1}, "orientation_yaw":0.0}
	var initial := authority.join_frames()
	check(initial.size() == Buildings.Row.SITES.size() and initial.all(
		func(frame): return frame.stats.site >= Buildings.Row.FIRST and frame.stats.hits == 0
	), "only initial tower projections before damage")
	for strike in [1,2]:
		if strike == 2:
			row.position.x = 19.6
			row.transport_session_id = "second"
		var actor := "a" if strike == 1 else "b"
		var event := authority.strike(actor, row, -0.2, 1)
		check(event.get("site") == 2, "hit tower")
		check(authority.strike(actor, row, -0.2, 1).is_empty(), "duplicate swing")
		check(authority.strike(actor, row, -0.2, 2).is_empty(), "cooldown")
		for frame in 3600:
			await physics_frame
			if authority.houses[2].phase == 0:
				break
		var state: Dictionary = authority.reports[2]
		print("tower hits=", state.hits, " removed=", state.removed, " phase=", state.phase)
		check(state.hits == strike and state.phase == 0 and state.packed == strike, "settled")
		check(authority.houses[2].balanced(), "loads balanced")
	var replica := Buildings.new()
	root.add_child(replica)
	replica.setup(false)
	var frames := authority.join_frames()
	var damaged := frames.filter(func(packet): return packet.stats.site < Buildings.Row.FIRST)
	check(frames.size() == initial.size()+1 and damaged.size() == 1 and damaged.front().stats.site == 2,
		"only the affected house joins the initial tower projections")
	for frame in frames:
		replica.receive(frame)
	check(replica.reports == authority.reports, "late replica agrees")
	check(replica.views[2].last_hp == authority.houses[2].hp, "part health")
	var bad: Dictionary = damaged.front().duplicate(true)
	bad.blob = "invalid"
	bad.stats.hits = 10
	replica.receive(bad)
	check(replica.reports == authority.reports, "invalid frame ignored")
	print("EARTH_DEMOLITION ", "FAIL" if failed else "PASS")
	quit(int(failed))
