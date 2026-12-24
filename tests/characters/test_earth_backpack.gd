extends "res://tests/characters/test_avatar_grip_graph.gd"

const SHOVEL := "item/grip/shovel/1"

func _initialize() -> void:
	OS.set_environment("DWS_EARTH_MVP", "1")
	_check(graph.setup("authority/test", 1, {"playable_sandbox": true, "grip_fixtures": true}).success, "setup")
	for player in ["a", "b"]:
		graph.ensure_player(player)
	_check(graph.earth_shovel_selected("a"), "start with shovel")
	_check(graph._inventories.a.hotbar[1] == "item/player/a/axe", "independent axe")
	_act("a","inventory.select_hotbar",{"selected_hotbar_index":1})
	_check(graph.earth_axe_selected("a") and not graph.earth_pick_selected("a"), "axe alone")
	_check(not graph.earth_axe_selected("b"),"personal selection")
	_act("a","inventory.select_hotbar",{"selected_hotbar_index":2})
	_check(graph.earth_pick_selected("a") and not graph.earth_axe_selected("a"),"pick alone")
	var lamp := {"item_id": LAMP}
	for id in [LAMP, SHOVEL, CRATE]:
		_act("a", "item.pickup", {"item_id": id})
		_check(graph.earth_hand_ids("a") == [id], "picked to hand")
	_check(graph.earth_carried_ids("a").size() == 4, "handoff carries all items")
	_check(not graph.earth_pick_selected("a"), "pick put away")
	_act("a", "item.drop", {"item_id": LAMP, "source": "hotbar", "from_index": 2}, "INVENTORY_SLOT_CHANGED")
	var swap := {"item_id": LAMP, "source": "hotbar", "target": "hotbar",
		"from_index": 3, "to_index": 4, "expected": SHOVEL}
	_act("b", "inventory.move_slot", swap, "PLAYER_PERMISSION_DENIED")
	_act("a", "inventory.move_slot", swap.merged({"expected": ""}, true), "INVENTORY_SLOT_CHANGED")
	for index in [-1, 10, 1.5, "2", true, null]:
		_act("a", "inventory.move_slot", swap.merged({"to_index": index}, true), "INVALID_SLOT_INDEX")
	var sent := _act("a", "inventory.move_slot", swap)
	var replay := graph.execute("a", 1, "op/%d" % sequence, "inventory.move_slot", swap, CONTEXT)
	_check(replay.get("replay", false) and sent.snapshot == graph.create_snapshot(), "swap exactly once")
	_act("a", "inventory.move_slot", swap, "INVENTORY_SLOT_CHANGED")
	_act("a", "inventory.move_slot", {"item_id": LAMP, "source": "hotbar", "target": "player",
		"from_index": 4, "to_index": 31, "expected": ""})
	for action in ["grip.toggle", "grip.give", "grip.throw"]:
		_act("a", action, GIVE, "GRIP_NOT_SELECTED")
	_act("a", "inventory.move_slot", {"item_id": LAMP, "source": "player", "target": "hotbar",
		"from_index": 31, "to_index": 9, "expected": ""})
	_act("a", "inventory.select_hotbar", {"selected_hotbar_index": 9})
	_act("a", "grip.toggle", lamp)
	var restored := Graph.new()
	restored.setup("authority/test", 1)
	_check(restored.restore_durable_state(graph.export_durable_state()).success, "restore")
	_check(restored.create_snapshot().checksum == graph.create_snapshot().checksum, "restore checksum")
	graph = restored
	_check(graph.earth_hand_ids("a") == [LAMP], "restored selection")
	_act("b", "inventory.select_hotbar", {"selected_hotbar_index": 3})
	_act("a", "grip.give", GIVE)
	_check(graph.earth_hand_ids("a").is_empty() and graph.earth_hand_ids("b") == [LAMP], "give")
	_act("b", "grip.throw", lamp)
	_act("a", "item.drop", {"item_id": CRATE})
	_check(graph.earth_carried_ids("a") == ["item/player/a/shovel", SHOVEL], "release from storage")
	_equipment_release()
	# Fill both storage areas with distinct legal identities, leaving only
	# the last bag slot free. Pickup must never evict a bound item.
	for index in 10:
		if graph._occupant("a", "hotbar", index) == "":
			_fixture("hotbar", index)
	for index in 31:
		if graph._occupant("a", "player", index) == "":
			_fixture("player", index)
	var keys: Array = graph._inventories.a.hotbar.duplicate()
	_act("a", "item.pickup", {"item_id": CRATE})
	_check(graph._occupant("a", "player", 31) == CRATE and graph._inventories.a.hotbar == keys, "full hotbar")
	_act("a", "inventory.move_slot", {"item_id": CRATE, "source": "player", "target": "hotbar",
		"from_index": 31, "to_index": 3, "expected": SHOVEL})
	_check(graph.earth_carried_ids("a").size() == 3 and graph._occupant("a","player",31) == SHOVEL, "full swap")
	print("EARTH_BACKPACK failures=", failures)
	quit(int(failures > 0))

func _fixture(area: String, index: int) -> void:
	var id := "item/fixture/%s/%d" % [area, index]
	graph._items[id] = {"item_id": id, "definition_id": "item/battery", "quantity": 1,
		"location": {"kind": "INVENTORY", "player_id": "a"}, "mounted": false}
	graph._add_to_inventory("a", id)
	graph._write_slot("a", area, index, id)

func _equipment_release() -> void:
	var tool := "item/player/b/p5-mining-tool"
	var release := {"item_id": tool, "quantity": -1, "source": "hotbar", "from_index": 2}
	_act("b", "item.equip", {"item_id": tool, "slot_id": "tool/main"})
	_act("b", "item.drop", release.merged({"quantity": 2}, true), "INVALID_SPLIT_QUANTITY")
	_restore_equipment(true)
	var result := _act("b", "item.drop", release)
	var replay := graph.execute("b", 1, "op/%d" % sequence, "item.drop", release, CONTEXT)
	_check(replay.get("replay", false) and result.snapshot == graph.create_snapshot(), "release exactly once")
	_restore_equipment(false)
	_check(graph._items[tool].location.kind == "WORLD", "same tool released")
	_act("a", "item.pickup", {"item_id": tool})
	var other := "item/player/a/p5-mining-tool"
	_act("a", "item.stack", {"source_item_id": tool, "target_item_id": other}, "EQUIPMENT_ITEM_MUST_BE_SINGLETON")
	_act("a", "item.transfer", {"item_id": tool, "target_item_id": other,
		"target_container_id": "inventory/a"}, "EQUIPMENT_ITEM_MUST_BE_SINGLETON")
	_act("a", "item.drop", {"item_id": tool})

func _restore_equipment(equipped: bool) -> void:
	var fresh := Graph.new()
	fresh.setup("authority/test", 1)
	_check(fresh.restore_durable_state(graph.export_durable_state()).success, "restore P5 tool")
	_check(fresh.has_equipped_mining_tool("b") == equipped, "P5 relation after restore")
	_check(fresh.create_snapshot().checksum == graph.create_snapshot().checksum, "equipment checksum")
