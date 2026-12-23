extends "res://tests/characters/test_avatar_grip_graph.gd"

const Buildings = preload("res://scripts/world/earth/earth_buildings.gd")
const SHOVEL := "item/grip/shovel/1"


func _initialize() -> void:
	OS.set_environment("DWS_EARTH_MVP","1")
	OS.unset_environment("DWS_EARTH_TEST_START")
	_run.call_deferred()


func _run() -> void:
	_check(graph.setup("authority/border",1,{"playable_sandbox":true,"grip_fixtures":true}).success,"setup")
	for player in ["a","b"]:
		graph.ensure_player(player)
	_act("a","item.pickup",{"item_id":SHOVEL})
	var server := Buildings.new()
	root.add_child(server)
	server.setup(true)
	var soil := Buildings.Excavation.new()
	server.bind_terrain(soil)
	server.enable_objects()
	Buildings.Movement.earth_floor = soil
	await physics_frame
	await physics_frame
	# The same two players stand one metre either side of the boundary.
	# At X=-4 the handoff intersects a wooden post, even with a clear view
	# at eye level. A damaged but standing post must still block the handoff.
	var context := CONTEXT.duplicate(true)
	context.player_position = {"x":-4,"y":0,"z":21}
	context.interaction_origin = {"x":-4,"y":0.9,"z":21}
	context.recipient_position = {"x":-4,"y":0,"z":19}
	var give := {"item_id":SHOVEL,"recipient":"b"}
	for hit in 2:
		_act("a","grip.give",give,"ITEM_INTERACTION_OCCLUDED",context)
		var id: String = server.objects.hit(Vector3(-4,0.9,21),Vector3.FORWARD,2.0)
		_check(id=="post/102","solid post")
		await physics_frame
	_act("a","grip.give",give,"",context)
	_check(graph.earth_hand_ids("b")==[SHOVEL] and graph.earth_hand_ids("a").is_empty(),"one owner")
	Buildings.Movement.earth_floor = null
	server.free()
	print("EARTH_BORDER_POST actions=",sequence," failures=",failures)
	quit(int(failures>0))
