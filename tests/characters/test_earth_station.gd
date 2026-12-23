extends "res://tests/characters/test_avatar_grip_graph.gd"

const C1 := "container/earth/station/1"
const C2 := "container/earth/station/2"
const LIGHT := "item/grip/lamp/4"
const BOX := "item/grip/crate/4"


func _initialize() -> void:
	OS.set_environment("DWS_EARTH_MVP", "1")
	var legacy := Graph.new()
	legacy.setup("authority/legacy", 1, {"playable_sandbox": true})
	legacy.ensure_player("a")
	_check(legacy.validate_durable_state(legacy.export_durable_state()).success, "unrelated sandbox crate remains valid")
	var options := {"playable_sandbox": true, "grip_fixtures": true}
	var lab := Graph.new()
	lab.setup("authority/lab", 1, options)
	_check(lab.earth_station_mask() == 0 and lab.earth_world_items().size() == 3, "standalone lab unchanged")
	options["station_fixtures"] = true
	_check(graph.setup("authority/test", 1, options).success, "setup")
	for actor in ["a", "b"]:
		graph.ensure_player(actor)
	_check(graph.earth_station_mask() == 15 and graph.earth_world_items().size() == 9, "four boxes, nine loose props")
	var first := {"container_id": C1}
	var take := {"container_id": C1, "item_id": LIGHT, "source": "external", "target": "hotbar",
		"from_index": 0, "to_index": 0, "expected": ""}
	var blocked := CONTEXT.merged({"terrain_blocked": true})
	var near := CONTEXT.duplicate(true)
	near.interaction_origin.x = -2.4
	near.player_position.x = -2.4
	_act("a", "container.open", first, "ITEM_INTERACTION_OCCLUDED", blocked)
	_act("a", "item.pickup", {"item_id": "item/earth/chest/1"}, "STATION_SLOT_REQUIRED", near)
	_act("a", "inventory.move_slot", take, "EXTERNAL_CONTAINER_NOT_OPEN", near)
	for actor in ["a", "b"]:
		_act(actor, "container.open", first, "", near)
	_act("a", "item.move_to_container", {"container_id": " " + C1, "item_id": "item/player/a/battery"},
		"STATION_SLOT_REQUIRED", near)
	_act("a", "inventory.move_slot", take, "", near)
	_act("b", "inventory.move_slot", take, "INVENTORY_SLOT_CHANGED", near)
	var deposit := {"container_id": C1, "item_id": LIGHT, "source": "hotbar", "target": "external",
		"from_index": 0, "to_index": 4, "expected": ""}
	_act("b", "inventory.move_slot", deposit, "INVENTORY_SLOT_CHANGED", near)
	_act("a", "inventory.move_slot", deposit, "", near)
	_act("a", "inventory.move_slot", take.merged({"from_index": 4, "target": "player", "to_index": 8}, true), "", near)
	var hit := first.merged({"hits_left": 2})
	_act("a", "inventory.select_hotbar", {"selected_hotbar_index": 0})
	_act("a", "container.strike", hit, "PICK_REQUIRED", near)
	_act("b", "container.strike", hit, "", near)
	_act("b", "container.strike", hit, "CHEST_CHANGED", near)
	hit.hits_left = 1
	var broken := _act("b", "container.strike", hit, "", near)
	_check(graph.execute("b", 1, "op/%d" % sequence, "container.strike", hit, near).replay, "strike replay")
	_check(graph.create_snapshot() == broken.snapshot and graph._open_containers.is_empty(), "atomic close")
	_check(graph.earth_world_items().has(BOX) and graph._occupant("a", "player", 8) == LIGHT, "spill only remaining contents")
	_act("b", "container.strike", hit, "CONTAINER_NOT_FOUND", near)
	_act("a", "item.pickup", {"item_id": BOX}, "", near)
	_act("a", "item.drop", {"item_id": LIGHT}, "", near)
	_check(graph.earth_world_items().has(LIGHT), "durable release from chest via pack")
	_act("a", "item.pickup", {"item_id": LIGHT}, "", near)
	_act("a", "grip.throw", {"item_id": LIGHT}, "", near)
	var count := graph.earth_world_items().size()
	hit.container_id = C2
	for hits in [2, 1]:
		hit.hits_left = hits
		_act("b", "container.strike", hit, "", near)
	_check(graph.earth_world_items().size() == count, "no phantom loot")
	var external := {"container_id": "container/earth/station/3", "source": "external",
		"item_id": "item/grip/shovel/6", "from_index": 0, "quantity": -1}
	var right := near.duplicate(true)
	right.interaction_origin.x = 1.1
	right.player_position.x = 1.1
	_act("a", "item.drop", external, "EXTERNAL_CONTAINER_NOT_OPEN", right)
	_act("a", "container.open", {"container_id": external.container_id}, "", right)
	_act("a", "item.drop", external.merged({"from_index": 1}, true), "INVENTORY_SLOT_CHANGED", right)
	_act("a", "item.drop", external, "ITEM_INTERACTION_OCCLUDED", right.merged({"terrain_blocked": true}))
	_act("a", "item.drop", external, "", right)
	_act("a", "item.drop", external, "INVENTORY_SLOT_CHANGED", right)
	_check(graph.earth_world_items().has(external.item_id), "external release")
	_act("a", "container.close", {"container_id": external.container_id})
	var strike := {"item_id": external.item_id}
	_act("b","item.strike",strike,"EARTH_CONTACT_REQUIRED")
	var contact := right.merged({"earth_contact":true})
	for i in 3:
		_act("b","item.strike",strike,"",contact)
		_check(graph.earth_world_items().has(external.item_id) == (i < 2), "steel damage")
	var pick := {"item_id":"item/player/a/p5-mining-tool"}
	_act("a","item.drop",pick,"",right)
	for i in 3:
		_act("b","item.strike",pick,"",contact)
	graph.ensure_player("a")
	_check(not graph._items.has(pick.item_id),"broken pick not re-seeded")
	var restored := Graph.new()
	restored.setup("authority/test", 1)
	_check(restored.restore_durable_state(graph.export_durable_state()).success, "restore")
	_check(restored.create_snapshot().checksum == graph.create_snapshot().checksum and restored.earth_station_mask() == 12, "no respawn")
	print("EARTH_STATION failures=", failures)
	quit(int(failures > 0))
