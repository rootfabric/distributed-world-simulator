extends "res://tests/characters/test_avatar_grip_graph.gd"

const Server = preload("res://scripts/research/vehicles/earth_kart_server.gd")
const Buildings = preload("res://scripts/world/earth/earth_buildings.gd")
const Movement = Server.Rig.Movement
const BASE := "item/player/a/mount-bases"
const CID := "container/earth/buggy/1"
const ROOT := "grid/earth/buggy/1"


class TestSpace extends Node3D:
	var ground := StaticBody3D.new()


func _worker_contacts() -> void:
	for order in [["car","player"],["player","car"]]:
		var space := TestSpace.new()
		root.add_child(space)
		space.add_child(space.ground)
		var worker := preload("res://scripts/world/earth/earth_controlled_contacts.gd").new()
		worker.hulls["car"] = [[Transform3D.IDENTITY,Vector3.ONE]]
		for id in order:
			var vehicle: bool = id == "car"
			var row := {"kg":80.0,"at":Transform3D.IDENTITY,"vehicle":vehicle}
			var body := worker._spawn(space,id,row)
			if not worker.bodies.is_empty():
				_check(worker.bodies[order[0]].body in body.get_collision_exceptions(),"one contact resolver")
			worker.bodies[id] = {"body":body,"vehicle":vehicle}
		space.free()


func _initialize() -> void:
	OS.set_environment("DWS_EARTH_MVP","1")
	call_deferred("run")


func run() -> void:
	_worker_contacts()
	Movement.earth_floor = Buildings.Excavation.new()
	var car := Server.new()
	root.add_child(car)
	car.start(null)
	car.rig.state.merge({"x":-5.0,"z":-1.9,"h":0.0},true)
	var options := {"playable_sandbox":true,"grip_fixtures":true,"station_fixtures":true}
	graph.setup("earth",1,options)
	graph.ensure_player("a")
	graph.ensure_player("b")
	var chest := {"mount_id":ROOT+"/chest","item_id":BASE,"grid_revision":0}
	var block := {"mount_id":ROOT+"/left","item_id":BASE,"grid_revision":1}
	_act("a","item.mount",chest)
	if failures:
		print(graph._items.get(BASE),graph._mounts)
		quit(1)
		return
	var replay := graph.execute("a",1,"op/1","item.mount",chest,CONTEXT)
	_check(replay.success and graph._items[BASE].quantity == 2,"replay")
	_act("a","item.mount",chest,"GRID_STALE")
	_act("b","item.mount",block,"GRID_ACCESS_DENIED")
	car.rig.state.s = 1.0
	_act("a","item.mount",block,"GRID_PARK_REQUIRED")
	car.rig.state.s = 0.0
	var far := CONTEXT.duplicate(true)
	far.player_position.z = 12.0
	_act("a","item.mount",block,"GRID_OUT_OF_REACH",far)
	_act("a","item.mount",block)
	car.rig.Sockets.project(car.rig,graph._mounts)
	_check(car.rig.grid_owner=="a" and car.rig.mounts.size()==2 and car.rig.mounted_view!=null,"replica")
	_act("a","container.open",{"container_id":CID})
	var stash := {"container_id":CID,"source":"hotbar","from_index":0,"target":"external","to_index":0,
		"item_id":"item/player/a/shovel","expected":""}
	_act("a","inventory.move_slot",stash)
	var wire = JSON.parse_string(JSON.stringify(graph.create_snapshot(),"",true,true))
	var projection = preload("res://scripts/runtime/networked_gameplay/m5/m4_item_graph_ui_projection_p1_slots.gd").new()
	_check(projection.accept_snapshot(wire).success,"loaded wire snapshot accepted")
	_check(projection.build_screen("a").external.cells[0].item_id==stash.item_id,"loaded UI cell")
	_act("a","container.close",{"container_id":CID})
	car.rig.Sockets.project(car.rig,graph._mounts)
	_check(car.rig.mounts.chest.kg > 3.2,"loaded mass")
	var remove := {"mount_id":ROOT+"/chest","grid_revision":3}
	_act("a","item.detach",remove,"GRID_EMPTY_AND_CLOSE_CHEST")
	var valid := graph.export_durable_state()
	for field in ["owner","revision","header","box"]:
		var bad: Dictionary = valid.duplicate(true)
		for header in bad.snapshot.mounts:
			if header.mount_id == ROOT:
				match field:
					"owner": header.owner = "b"
					"revision": header.revision = -1
					"header": bad.snapshot.mounts.erase(header)
					"box":
						for box in bad.snapshot.containers:
							if box.container_id == CID:
								box.container_id += "/other"
				break
		bad.snapshot = Graph.Utils.finalize_json_checksum(bad.snapshot)
		bad = Graph.Utils.finalize_json_checksum(bad)
		_check(not graph.restore_durable_state(bad).success,"corrupt "+field)
	var restored := Graph.new()
	restored.setup("earth",1,options)
	_check(restored.restore_durable_state(graph.export_durable_state()).success,"restore")
	graph = restored
	_check(graph._containers[CID].slots.has(stash.item_id),"saved cargo")
	_act("a","container.open",{"container_id":CID})
	stash.source = "external"
	stash.target = "hotbar"
	_act("a","inventory.move_slot",stash)
	_act("a","container.close",{"container_id":CID})
	remove.grid_revision = 4
	_act("a","item.detach",remove)
	_check(graph._items[BASE].quantity==2 and not graph._containers.has(CID),"refund")
	_act("a","item.mount",{"mount_id":ROOT+"/right","grid_revision":5,"item_id":BASE})
	_act("a","item.mount",{"mount_id":ROOT+"/front","grid_revision":6,"item_id":BASE})
	_check(not graph._items.has(BASE),"last material consumed")
	_act("a","item.mount",{"mount_id":ROOT+"/chest","grid_revision":7,"item_id":BASE},"GRID_MATERIAL_REQUIRED")
	_act("a","item.detach",{"mount_id":ROOT+"/front","grid_revision":7})
	car.free()
	Movement.earth_floor = null
	print("GRID3 failures=",failures)
	quit(int(failures>0))
