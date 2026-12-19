extends SceneTree

const Stock = preload("res://scripts/runtime/networked_gameplay/planet_duo/relay_stock.gd")
const ROUTE := ["SOURCE", "HELD", "SECURED", "HELD", "DELIVERED"]

var failures := 0
var assertions := 0


func check(ok: bool, label: String) -> void:
	assertions += 1
	if not ok:
		failures += 1
		printerr("FAIL ", label)


func _init() -> void:
	_trip()
	_load()
	print("Relay stock: %d assertions, %d failures" % [assertions, failures])
	quit(0 if failures == 0 else 1)


func _trip() -> void:
	var w := Stock.new()
	check(not w.audit() and not w.next_round(), "uninitialized")
	check(not w.setup([]) and not w.setup(["P1", "P1"]), "invalid roster")
	check(not w.setup(["P1"], 0) and not w.setup(["P1"], 501), "bounds")
	check(w.setup(["P1", "P2"]), "default setup")
	check(not w.setup(["P1"]), "no reset")
	check(w.snapshot("P3").is_empty() and not w.advance("P3", "SOURCE", "x").ok, "unknown")
	check(not w.advance("P1", "SOURCE", " ").ok, "blank operation")
	check(not w.advance("P1", "HELD", "x").ok and not w.next_round(), "wrong stage")
	check(w.snapshot("P1").cell_id == 1 and w.snapshot("P2").cell_id == 2, "cell identity")
	var first := w._source
	for trip in range(2):
		for p in ["P1", "P2"]:
			for step in range(5):
				var state := w.snapshot(p)
				check(state.cargo == ROUTE[step] and state.revision == trip * 5 + step, "state")
				var expected := PackedInt32Array()
				if state.cargo == "HELD":
					expected.append(state.cell_id)
				check(state.ids == expected and state.count == expected.size(), "bag")
				check(w.audit(), "conservation at every stage")
				if step == 4:
					check(not w.advance(p, "DELIVERED", "extra").ok, "end of route")
					break
				if trip == 1 or step == 3:
					var old := "0-%s-%d" % [p, 1 if step == 3 else step]
					var retry := w.advance(p, state.cargo, old)
					check(retry.ok and retry.replay and w.snapshot(p) == state, "stale retry")
				var op := "%d-%s-%d" % [trip, p, step]
				var result := w.advance(p, state.cargo, op)
				check(result.ok and not result.replay, "advance")
				check(w.advance(p, state.cargo, op).replay, "immediate retry")
				check(not w.advance(p, ROUTE[step + 1], op).ok, "conflicting command")
				if p == "P1":
					check(not w.advance("P2", state.cargo, op).ok, "wrong actor")
			if p == "P1":
				check(not w.next_round(), "both must deliver")
		var destination := w._beacon
		check(destination.item_ids.size() == 2 and w.next_round(), "reverse")
		check(w._source == destination and w._source.item_ids.size() == 2, "no respawn")
		check(w.audit() and not w.next_round(), "no double reset")
	check(w._source == first, "back at original station")
	w._steps.P1 = 2
	check(not w.audit(), "wrong station detected")


func _load() -> void:
	var players := []
	for i in range(100):
		players.append("P%d" % (i + 1))
	var w := Stock.new()
	check(not w.setup(players + ["P101"]), "too many players")
	var start := Time.get_ticks_usec()
	check(w.setup(players, 500), "50000 unique items")
	var ready := Time.get_ticks_usec()
	for step in range(5):
		for i in range(100):
			var p: String = players[i]
			var state := w.snapshot(p)
			var held: bool = ROUTE[step] == "HELD"
			var count := 500 if held else 499
			check(state.cargo == ROUTE[step] and state.cell_id == (i + 1) * 500, "identity")
			check(state.count == count and state.ids[0] == i * 500 + 1
					and state.ids[-1] == i * 500 + count, "ballast remains with player")
			state.ids[0] = -1
			check(w.snapshot(p).ids[0] == i * 500 + 1, "detached snapshot")
			if step < 4:
				check(w.advance(p, ROUTE[step], "%s-%d" % [p, step]).ok, "transfer")
		if step == 1:
			check(w._rack.item_ids.size() == 100, "all cells in shared rack")
	var moved := Time.get_ticks_usec()
	check(w.next_round() and w.audit(), "50000 items conserved on reversal")
	print("setup_us=", ready-start, " trip_us=", moved-ready, " reset_audit_us=", Time.get_ticks_usec()-moved)
