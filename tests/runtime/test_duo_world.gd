extends SceneTree

const World = preload("res://scripts/runtime/networked_gameplay/planet_duo/world.gd")

var failures := 0
var assertions := 0


func check(condition: bool, message: String) -> void:
	assertions += 1
	if not condition:
		failures += 1
		printerr("FAIL ", message)


func _init() -> void:
	var w := World.new()
	check(not World.new().setup(["P1", "P1"]), "duplicate player")
	check(w.setup(["P1", "P2"]), "world setup")
	if failures:
		quit(1)
		return
	check(not w.setup(["P1"]), "second setup")
	check(not w.build("P3", "one").ok and w.snapshot("P3").is_empty(), "unknown player")
	check(not w.build("P1", " ").ok, "invalid operation")
	var ids: Array = w.snapshot("P1").item_ids + w.snapshot("P2").item_ids
	ids.sort()
	w.snapshot("P1").item_ids.clear()
	check(w.snapshot("P1").count == 2, "detached snapshot")
	var order := ["P1", "P2", "P1", "P2"]
	for i in range(order.size()):
		var player: String = order[i]
		var other := "P2" if player == "P1" else "P1"
		var op := "place-%d" % i
		var before := w.snapshot(player)
		var result := w.build(player, op)
		check(result.ok, "place %s" % result)
		if not result.ok:
			break
		check(result.item_id in before.item_ids, "caller supplied panel")
		var a := w.snapshot(player)
		var b := w.snapshot(other)
		check(a.revision == i + 1 and a.parts == i + 1 and b.revision == a.revision, "revision")
		check(a.attached_ids == b.attached_ids and result.item_id in b.attached_ids, "shared attachments")
		check(a.count == before.count - 1, "inventory consumed")
		var actual: Array = a.item_ids + b.item_ids + a.attached_ids
		actual.sort()
		check(actual == ids and w._domain.validator.validate_graph().success, "identity conservation")
		check(w.build(player, op).replay, "same operation replay")
		check(not w.build(other, op).ok, "foreign operation")
		check(w.snapshot(player) == a and w.snapshot(other) == b, "replay cannot mutate")
	check(not w.build("P1", "fifth").ok, "empty inventory")
	check(w.build("P1", "place-0").get("revision") == 1, "historical receipt")
	check(w.snapshot("P1").parts == 4, "final state")
	print("Duo shared world: %d assertions, %d failures" % [assertions, failures])
	quit(0 if not failures else 1)
