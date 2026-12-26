extends "res://tests/characters/test_inv_harvest_visual.gd"

const Physics = preload("res://scripts/world/earth/earth_fabric_compiler.gd")
const INNER := "item/grip/crate/2"


func _run() -> void:
	_check(graph.setup("authority/nested", 1, {"playable_sandbox":true, "grip_fixtures":true}).success, "setup")
	graph.ensure_player("a")
	graph._items[INNER] = graph._items[CRATE].duplicate(true)
	graph._items[INNER].item_id = INNER
	_act("a","item.pickup",{"item_id":INNER})
	_act("a","item.pickup",{"item_id":CRATE})
	var cid := "container/cargo/" + CRATE
	_act("a","container.open",{"container_id":cid})
	var move := {"container_id":cid,"source":"player","target":"external","item_id":CRATE,
		"from_index":0,"to_index":0,"expected":""}
	_act("a","inventory.move_slot",move,"CARGO_SELF_REFERENCE")
	move.item_id = INNER
	var slot := -1
	for i in 10:
		if graph._occupant("a","hotbar",i) == INNER:
			slot = i
	move.source = "hotbar"
	_check(slot >= 0, "inner slot")
	move.from_index = slot
	_act("a","inventory.move_slot",move)
	_act("a","container.open",{"container_id":"container/cargo/" + INNER},"CARGO_OWNER_REQUIRED")
	_check(Physics.cargo_masses(graph._items,graph._containers).get(CRATE) == 4.0, "nested cargo")
	move.merge({"source":"external","target":"hotbar","from_index":0,"to_index":slot},true)
	_act("a","inventory.move_slot",move)
	_check(Physics.cargo_masses(graph._items,graph._containers).get(CRATE,0) == 0, "empty again")
	pack.board.free()
	pack.free()
	print("INV_NESTED failures=", failures)
	quit(int(failures > 0))
