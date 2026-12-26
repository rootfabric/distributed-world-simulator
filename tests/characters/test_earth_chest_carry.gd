extends "res://tests/characters/test_avatar_grip_graph.gd"

const Shell = preload("res://scripts/ui/inventory/networked/earth_pack_shell.gd")
const CID := "container/earth/station/1"
const ID := "item/earth/chest/1"
const PACK := {"item_id": ID, "pack_chest": true}


func _initialize() -> void:
	OS.set_environment("DWS_EARTH_MVP", "1")
	var options := {"playable_sandbox": true, "grip_fixtures": true, "station_fixtures": true}
	_check(graph.setup("authority/test", 1, options).success, "setup")
	for actor in ["a", "b"]:
		graph.ensure_player(actor)
	var near := CONTEXT.duplicate(true)
	near.interaction_origin.x = -2.4
	near.player_position.x = -2.4
	var far := near.duplicate(true)
	far.interaction_origin.z = 15
	far.player_position.z = 15
	var away := near.duplicate(true)
	away.view_direction.z = 1
	_act("a", "item.pickup", PACK, "ITEM_INTERACTION_OUT_OF_RANGE", far)
	_act("a", "item.pickup", PACK, "ITEM_NOT_VISIBLE_TO_PLAYER", away)
	_act("a", "item.pickup", PACK, "ITEM_INTERACTION_OCCLUDED", near.merged({"terrain_blocked": true}))
	_act("b", "container.open", {"container_id": CID}, "", near)
	_act("a", "item.pickup", PACK, "CHEST_IN_USE", near)
	_act("b", "container.close", {"container_id": CID}, "", near)
	var before: Dictionary = graph._containers[CID].duplicate(true)
	_act("a", "item.pickup", PACK, "", near)
	_check(graph.execute("a", 1, "op/%d" % sequence, "item.pickup", PACK, near).replay, "pickup replay")
	_check(graph.earth_station_mask() == 14 and not graph._items[ID].has("transform"), "no station collider")
	_check(graph._items[ID].get("grid_owner") == "a", "owner")
	_act("b", "item.pickup", PACK, "CHEST_CHANGED", near)
	_act("b", "container.open", {"container_id": CID}, "CONTAINER_NOT_FOUND", near)
	for command in ["item.drop", "item.mount", "item.move_to_container", "item.transfer", "grip.give", "grip.throw"]:
		_act("a", command, {"item_id": ID, "mount_id": "mount/shared/socket/1"}, "STATION_SLOT_REQUIRED", near)
	_act("a", "item.stack", {"source_item_id": ID, "target_item_id": "item/player/a/battery"}, "STATION_SLOT_REQUIRED")
	var index: int = graph._items[ID].location.get("slot_index", -1)
	var shell := Shell.new()
	shell._actor = "a"
	shell.accept_snapshot(graph.create_snapshot())
	var cell := shell.board.slot("player", index)
	_check(cell.get("display_name") == "Сундук №1" and cell.get("storage") == "2 / 24 ячеек", "bag shows storage")
	var material: Dictionary = graph._items["item/player/a/mount-bases"]
	_check(shell.board.slot("player", material.location.slot_index).get("display_name") == "Монтажный блок", "block label")
	var other := near.duplicate(true)
	other.player_position.x = -1.1
	other.interaction_origin.x = -1.1
	var second := {"container_id": "container/earth/station/2"}
	_act("a", "container.open", second, "", other)
	var deposit := {"item_id": ID, "expected": "", "from_index": index, "to_index": 0,
		"source": "player", "target": "external"}
	_act("a", "inventory.move_slot", second.merged(deposit), "CHEST_NESTING_FORBIDDEN", other)
	deposit.source = "external"
	_act("a", "inventory.move_slot", second.merged(deposit), "CHEST_NESTING_FORBIDDEN", other)
	_act("a", "container.close", second, "", other)
	# Old saves may omit trailing empty keys. Moving a part pads them on demand.
	graph._inventories.a.hotbar.resize(3)
	var move := {"source": "player", "target": "hotbar", "from_index": index, "to_index": 4,
		"expected": "", "item_id": ID}
	_act("a", "inventory.move_slot", move)
	_check(graph._selected_id("a") != ID and graph._items[ID].location.kind == "INVENTORY", "no auto-install")
	shell.accept_snapshot(graph.create_snapshot())
	_check(shell.board.slot("hotbar", 4).get("display_name") == "Сундук №1", "hotbar label")
	shell.board.free()
	shell.free()
	_check(graph._occupant("a", "hotbar", 4) == ID, "exclusive hotbar slot")
	_act("a", "inventory.move_slot", {"source": "hotbar", "target": "player", "from_index": 4,
		"to_index": index, "expected": "", "item_id": ID})
	_check(graph._containers[CID] == before and before.slots.size() == 2, "same box and contents")
	_check(graph._occupant("a", "player", index) == ID, "returned to bag")
	# A full first page expands the bag without occupying a hotbar key.
	for slot in graph.PLAYER_INVENTORY_CAPACITY:
		if graph._occupant("a", "player", slot).is_empty():
			var extra := "item/test/full/%d" % slot
			graph._items[extra] = {"item_id": extra, "definition_id": "item/battery", "quantity": 1,
				"mounted": false, "location": {"kind": "INVENTORY", "player_id": "a", "slot_index": slot}}
			graph._add_to_inventory("a", extra)
	_act("a", "item.pickup", {"item_id": "item/earth/chest/2", "pack_chest": true}, "", other)
	var second_id := "item/earth/chest/2"
	var location: Dictionary = graph._items[second_id].location
	_check(location.kind == "INVENTORY" and location.slot_index >= graph.PLAYER_INVENTORY_CAPACITY,
		"second chest expands inventory")
	_check(second_id not in graph._inventories.a.hotbar, "no implicit hotbar placement")
	print("EARTH_CHEST_CARRY actions=", sequence, " failures=", failures)
	quit(int(failures > 0))
