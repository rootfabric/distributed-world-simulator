extends "res://tests/characters/test_avatar_grip_graph.gd"

const Buildings = preload("res://scripts/world/earth/earth_buildings.gd")
const Car = preload("res://scripts/research/vehicles/earth_kart.gd")
const SHOVEL := "item/grip/shovel/1"


func _initialize() -> void:
	OS.set_environment("DWS_EARTH_MVP","1")
	OS.unset_environment("DWS_EARTH_TEST_START")
	OS.unset_environment("DWS_DUEL")
	_run.call_deferred()


func _run() -> void:
	_check(graph.setup("authority/border",1,{"playable_sandbox":true,"grip_fixtures":true}).success,"setup")
	for player in ["a","b"]:
		graph.ensure_player(player)
	_act("b","inventory.select_hotbar",{"selected_hotbar_index":3})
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
	# The standard route runs straight out of the range. The car must
	# fit between the two intact posts without ignoring their colliders.
	var car := Car.new()
	car.configure(0)
	root.add_child(car)
	_check(car.state == Car.START,"matching solo spawn")
	for step in 240:
		car.step(5)
		if car.state.z > 21:
			break
	print("solo crossing x=",car.state.x," z=",car.state.z," stops=",car.stops)
	_check(car.state.z > 21 and car.stops == 0,"clear solo route")
	car.free()
	# The item sweep at hand height touches the flexible ribbon.
	# Verify an actual opening before testing the post next to it.
	var give := {"item_id":SHOVEL,"recipient":"b"}
	var gap := CONTEXT.duplicate(true)
	gap.player_position = {"x":-6,"y":0,"z":20.9}
	gap.interaction_origin = {"x":-6,"y":0.9,"z":20.9}
	gap.recipient_position = {"x":-6,"y":0,"z":19.1}
	_act("a","grip.give",give,"ITEM_INTERACTION_OCCLUDED",gap)
	_check(server.objects.hit(Vector3(-6,1.01,20.9),Vector3.FORWARD,2.0)=="tape/102","cut tape")
	await physics_frame
	_act("a","grip.give",give,"",gap)
	var back := gap.duplicate(true)
	back.player_position.z = 19.1
	back.interaction_origin.z = 19.1
	back.recipient_position.z = 20.9
	back.recipient = "a"
	back.view_direction.z = 1
	back.orientation_yaw = PI
	_act("b","grip.give",{"item_id":SHOVEL,"recipient":"a"},"",back)
	_check(graph.earth_hand_ids("a")==[SHOVEL] and graph.earth_hand_ids("b").is_empty(),"return")
	# Cutting the ribbon does not remove the post. Even after one hit
	# the post must block the handoff until the second hit destroys it.
	var context := CONTEXT.duplicate(true)
	context.player_position = {"x":-4,"y":0,"z":21}
	context.interaction_origin = {"x":-4,"y":0.9,"z":21}
	context.recipient_position = {"x":-4,"y":0,"z":19}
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
