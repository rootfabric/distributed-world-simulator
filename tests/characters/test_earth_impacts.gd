extends "res://tests/characters/test_avatar_grip_graph.gd"


func _initialize() -> void:
	OS.set_environment("DWS_EARTH_MVP","1")
	OS.unset_environment("DWS_EARTH_TEST_START")
	_check(graph.setup("authority/impact",1,{"playable_sandbox":true,"grip_fixtures":true,"station_fixtures":true}).success,"setup")
	for actor in ["a","b"]:
		graph.ensure_player(actor)
	_act("a","inventory.select_hotbar",{"selected_hotbar_index":2})
	var pick := CONTEXT.merged({"earth_contact":true})
	var weak := pick.merged({"earth_probe_damage":1})
	var strong := pick.merged({"earth_probe_damage":3})
	_act("b","item.strike",{"item_id":LAMP},"EARTH_CONTACT_REQUIRED",strong)
	_act("a","item.strike",{"item_id":LAMP,"earth_contact":true,"earth_probe_damage":3},"EARTH_CONTACT_REQUIRED")
	_act("a","item.strike",{"item_id":LAMP},"",pick)
	_check(not graph.earth_world_items().has(LAMP),"pick breaks lens")
	_act("a","inventory.select_hotbar",{"selected_hotbar_index":3})
	var id := "container/earth/station/1"
	var near := CONTEXT.duplicate(true)
	near.player_position.x = -2.45
	near.interaction_origin.x = -2.45
	_act("b","container.open",{"container_id":id},"",near)
	var strike := {"item_id":id}
	_act("a","item.strike",strike,"EARTH_CONTACT_REQUIRED",pick)
	_act("a","item.strike",strike,"",weak)
	_check(graph._items["item/earth/chest/1"].hits_left==1,"weak shot cracks chest")
	var result := _act("a","item.strike",strike,"",weak)
	var replay := graph.execute("a",1,"op/%d" % sequence,"item.strike",strike,weak)
	_check(replay.replay and graph.create_snapshot()==result.snapshot and graph._open_containers.is_empty(),"atomic close and replay")
	for key in ["item/grip/lamp/4","item/grip/crate/4"]:
		_check(graph.earth_world_items().has(key),"spill "+key)
		_act("a","item.strike",{"item_id":key},"",strong)
		_check(not graph.earth_world_items().has(key),"broken "+key)
	for suffix in ["beacons","mount-bases","battery","p5-mining-tool"]:
		var payload := {"item_id":"item/player/a/"+suffix}
		_act("a","item.strike",payload,"INVALID_STRIKE_TARGET",strong)
		_act("a","item.drop",payload)
		_act("a","item.strike",payload,"",strong)
		_check(not graph._items.has(payload.item_id),"no ghost "+suffix)
	_act("a","item.strike",{"item_id":"item/grip/shovel/1"},"",strong)
	_act("a","item.strike",{"item_id":"container/earth/station/2"},"",strong)
	var restored := Graph.new()
	restored.setup("authority/impact",1)
	_check(restored.restore_durable_state(graph.export_durable_state()).success,"durable")
	restored.ensure_player("a")
	_check(restored.earth_station_mask()==12 and restored.create_snapshot().checksum==graph.create_snapshot().checksum,"no resurrection")
	print("EARTH_IMPACTS actions=",sequence," failures=",failures)
	quit(int(failures>0))
