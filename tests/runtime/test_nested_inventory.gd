extends SceneTree

const Inventory = preload("res://scripts/runtime/networked_gameplay/planet_duo/nested_inventory.gd")

var failures := 0
var assertions := 0


func check(ok: bool, label: String) -> void:
	assertions += 1
	if not ok:
		failures += 1
		printerr("FAIL ", label)


func _init() -> void:
	var w := Inventory.new()
	check(not w.setup(["P1", "P1"], 100), "duplicate player")
	check(not w.setup(["P1", "P2"], 0), "empty bag")
	check(w.setup(["P1", "P2"], 100), "setup")
	check(not w.setup(["P1", "P2"], 100), "setup once")
	check(w.audit(), "initial conservation")
	var initial := w.snapshot("P1")
	check(initial.ids[0] == 1 and initial.ids[-1] == 100, "initial identity")
	initial.ids[0] = -1
	check(w.snapshot("P1").ids[0] == 1, "detached snapshot")
	check(not w.give("P1", "P1", "bad").ok, "self gift")
	check(not w.give("P1", "unknown", "bad").ok, "missing target")
	check(not w.build("unknown", "bad").ok, "missing sender")
	var gift := w.give("P1", "P2", "gift")
	check(gift.ok and not gift.replay and gift.item == 100, "handover")
	check(w.snapshot("P1").count == 99 and w.snapshot("P2").count == 101, "counts")
	check(w.snapshot("P1").revision == 1 and w.snapshot("P2").revision == 1, "both revisions")
	check(not w.build("P1", "gift").ok, "conflicting action")
	check(not w.give("P2", "P1", "gift").ok, "conflicting actor")
	check(w.build("P2", "wall-0").item == gift.item, "build gifted panel")
	for i in range(1, 4):
		check(w.build("P1", "wall-%d" % i).ok, "place panel")
	var remaining := w.snapshot("P1")
	check(not w.build("P1", "overflow").ok, "full wall")
	check(w.build("P2", "wall-0").replay, "replay build on full wall")
	check(w.give("P1", "P2", "gift").replay, "replay gift after construction")
	check(w.snapshot("P1") == remaining, "replays preserve cargo")
	w.attached().clear()
	check(w.attached().size() == 4 and w.audit(), "detached wall and conservation")
	# The audit must reject both broken packed projections and mutations
	# that would leave the apparent total number of identifiers unchanged.
	w._cache.P1.ids[0] = w._cache.P1.ids[1]
	check(not w.audit(), "projection duplicate detected")
	w._cache.clear()
	var panel = w._domain.items.get_item(w._bags.P2.item_ids[0])
	panel.quantity = 2
	check(not w.audit(), "quantity tampering detected")
	panel.quantity = 1
	check(w.audit(), "valid after restoring panel")
	_empty_and_replay()
	_large()
	print("Nested inventory: %d assertions, %d failures" % [assertions, failures])
	quit(0 if failures == 0 else 1)


func _empty_and_replay() -> void:
	var w := Inventory.new()
	check(w.setup(["A", "B", "C"], 1), "small inventory")
	check(w.give("A", "B", "first").ok, "last item")
	check(not w.give("A", "C", "first").ok, "conflicting destination")
	check(not w.give("A", "C", "second").ok, "empty gift")
	check(not w.build("A", "third").ok, "empty build")
	check(w.give("A", "B", "first").replay, "replay works when empty")
	check(w.audit(), "empty inventory conserved")


func _large() -> void:
	var players := []
	for i in range(100):
		players.append("P%d" % (i + 1))
	var w := Inventory.new()
	var start := Time.get_ticks_usec()
	check(w.setup(players, 500), "50000 panels")
	var ready := Time.get_ticks_usec()
	for i in range(100):
		var s := w.snapshot(players[i])
		check(s.count == 500 and s.ids[0] == 500*i+1 and s.ids[-1] == 500*i+500, "dense block")
	var seeded := Time.get_ticks_usec()
	for i in range(100):
		var gift := w.give(players[i], players[(i + 1) % 100], "transfer-%d" % i)
		check(gift.ok and gift.item == 500, "round trip")
	var moved := Time.get_ticks_usec()
	for index in range(4):
		check(w.build(players[index], "panel-%d" % index).ok, "wall from four inventories")
	var built := Time.get_ticks_usec()
	check(w.audit(), "all 50000 identities conserved")
	print("setup_us=", ready-start, " snapshot_all_us=", seeded-ready, " give_100_us=", moved-seeded,
			" build_4_us=", built-moved, " audit_us=", Time.get_ticks_usec()-built)
