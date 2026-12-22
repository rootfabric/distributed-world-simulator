extends "res://tests/characters/test_avatar_grip_graph.gd"

const SHOVEL := "item/grip/shovel/1"

func _initialize() -> void:
	OS.set_environment("DWS_EARTH_MVP", "1")
	_check(graph.setup("authority/test", 1, {"playable_sandbox": true, "grip_fixtures": true}).success, "setup")
	for player in ["a", "b"]:
		graph.ensure_player(player)
	var lamp := {"item_id": LAMP}
	for id in [LAMP, SHOVEL, CRATE]:
		_act("a", "item.pickup", {"item_id": id})
		_check(graph.earth_hand_ids("a") == [id], "picked to hand")
	_check(graph.earth_carried_ids("a").size() == 3, "handoff carries all items")
	var swap := {"item_id": LAMP, "source": "hotbar", "target": "hotbar",
		"from_index": 0, "to_index": 1, "expected": SHOVEL}
	_act("b", "inventory.move_slot", swap, "PLAYER_PERMISSION_DENIED")
	_act("a", "inventory.move_slot", swap.merged({"expected": ""}, true), "INVENTORY_SLOT_CHANGED")
	for index in [-1, 10, 1.5, "2", true, null]:
		_act("a", "inventory.move_slot", swap.merged({"to_index": index}, true), "INVALID_SLOT_INDEX")
	var sent := _act("a", "inventory.move_slot", swap)
	var replay := graph.execute("a", 1, "op/%d" % sequence, "inventory.move_slot", swap, CONTEXT)
	_check(replay.get("replay", false) and sent.snapshot == graph.create_snapshot(), "swap exactly once")
	_act("a", "inventory.move_slot", swap, "INVENTORY_SLOT_CHANGED")
	_act("a", "inventory.move_slot", {"item_id": LAMP, "source": "hotbar", "target": "player",
		"from_index": 1, "to_index": 31, "expected": ""})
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
	_act("a", "grip.give", GIVE)
	_check(graph.earth_hand_ids("a").is_empty() and graph.earth_hand_ids("b") == [LAMP], "give")
	_act("b", "grip.throw", lamp)
	_act("a", "item.drop", {"item_id": CRATE})
	_check(graph.earth_carried_ids("a") == [SHOVEL], "release from storage")
	print("EARTH_BACKPACK failures=", failures)
	quit(int(failures > 0))
