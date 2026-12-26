extends "res://tests/research/vehicles/test_earth_grid_mounts.gd"

const SECOND := "container/earth/station/2"


func _position(feet: Vector3) -> Dictionary:
	var ctx := CONTEXT.duplicate(true)
	for axis in ["x","y","z"]:
		ctx.player_position[axis] = feet[axis]
		ctx.interaction_origin[axis] = feet[axis]
	ctx.interaction_origin.y += 1.65
	return ctx


func run() -> void:
	Movement.earth_floor = Buildings.Excavation.new()
	var car := Server.new()
	root.add_child(car)
	car.start(null)
	car.rig.state.merge({"x":-5.0,"z":-1.9,"h":0.0},true)
	var options := {"playable_sandbox":true,"grip_fixtures":true,"station_fixtures":true}
	graph.setup("earth",1,options)
	graph.ensure_player("a")
	graph.ensure_player("b")
	var nested := {"crate":{"definition_id":"item/grip/crate","quantity":1},
		"load":{"definition_id":"item/grip/shovel","quantity":2}}
	var box := {"slots":["crate"]}
	var cargo := {"container/cargo/crate":{"slots":["load"]}}
	var empty_mass := graph._cargo_g(box,nested,{})
	_check(graph._cargo_g(box,nested,cargo) > empty_mass,"mounted crate includes contents")
	cargo["container/cargo/crate"].slots.append("crate")
	_check(graph._cargo_g(box,nested,cargo) == -1,"reject cyclic cargo")
	for i in [1,2]:
		var id := "item/earth/chest/"+str(i)
		var near := _position(Vector3(-2.45 if i==1 else -1.1,0,0))
		_act("a","item.pickup",{"item_id":id,"pack_chest":true},"",near)
		_select(id,4)
		_act("a","item.mount",{"mount_id":ROOT+"/p"+str(i),"grid_revision":i-1,"item_id":id,
			"support":"battery" if i==1 else "p1","hit_mm":[-1000,800*i,0],"turn":1,"face":2})

	# The only part within four metres is the edge of the front-right wheel.
	car.rig.state.h = .83
	var at: Transform3D = car.rig.pose(car.rig.state)
	var feet := at*Vector3(.87,0,5.05)
	var ctx := _position(feet)
	var away := _position(at*Vector3(.87,0,5.07))
	var first := {"container_id":CID}
	var second := {"container_id":SECOND}
	_check(feet.distance_to(at*Vector3(-1,1.2,0)) > 5,"beyond chest reach")
	_act("b","container.open",first,"GRID_ACCESS_DENIED",ctx)
	# Another buggy nearby must not grant access, even if named by the client.
	var other := Server.new()
	other.rig.configure(1)
	root.add_child(other)
	other.start(null)
	var distant := at*Vector3(0,0,14)
	other.rig.state.merge({"x":distant.x,"z":distant.z,"h":0.0},true)
	var spoof := first.merged({"vehicle":other.rig.vehicle,"player_position":ctx.player_position})
	_act("a","container.open",spoof,"GRID_OUT_OF_REACH",_position(distant+Vector3(0,0,2)))
	other.free()
	_act("a","container.open",first,"GRID_OUT_OF_REACH",away)
	var wheel: int = car.rig.model.ids.wheel_front_r
	car.rig.model.owner[wheel] = 1
	_act("a","container.open",first,"GRID_OUT_OF_REACH",ctx)
	car.rig.model.owner[wheel] = 0
	_act("a","container.open",first,"",ctx)
	var transfer := {"container_id":CID,"source":"hotbar","from_index":0,"target":"external","to_index":2,
		"item_id":"item/player/a/shovel","expected":""}
	_act("a","inventory.move_slot",transfer,"GRID_OUT_OF_REACH",away)
	car.rig.state.side = .5
	_act("a","inventory.move_slot",transfer,"GRID_PARK_REQUIRED",ctx)
	car.rig.state.side = 0
	Movement.earth_floor.item_line_clear = func(_a,_b,_id): return false
	_act("a","inventory.move_slot",transfer,"GRID_OUT_OF_REACH",ctx)
	Movement.earth_floor.item_line_clear = Callable()
	_act("a","inventory.move_slot",transfer,"",ctx)
	_act("a","item.drop",{"container_id":CID,"source":"external","from_index":2,
		"item_id":transfer.item_id},"GRID_OUT_OF_REACH",away)
	_act("a","container.open",second,"",ctx)
	transfer.merge({"source":"external","from_index":2,"target":"hotbar","to_index":0},true)
	_act("a","inventory.move_slot",transfer,"EXTERNAL_CONTAINER_NOT_OPEN",ctx)
	_act("a","container.close",first,"EXTERNAL_CONTAINER_NOT_OPEN",ctx)
	_check(graph._open_containers.a == SECOND,"stale close preserves current container")
	# Only the new upper chest can be reached here, before rig projection.
	var above := _position(at*Vector3(-1,6.3,0))
	_act("a","container.open",first,"",above)
	_act("a","inventory.move_slot",transfer,"",above)
	_check(graph._inventories.a.hotbar[0] == transfer.item_id,"cargo returned")
	_act("a","container.close",first,"",away)
	# A terminal contact is insufficient to detach a distant part.
	_act("a","item.detach",{"mount_id":ROOT+"/p2","grid_revision":4},"GRID_OUT_OF_REACH",ctx)
	car.free()
	Movement.earth_floor = null
	print("GRID_UI_3 actions=",sequence," failures=",failures)
	quit(int(failures>0))
