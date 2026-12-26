extends "res://tests/characters/test_avatar_grip_graph.gd"

const Server = preload("res://scripts/research/vehicles/earth_kart_server.gd")
const Buildings = preload("res://scripts/world/earth/earth_buildings.gd")
const Movement = Server.Rig.Movement
const WRENCH := "item/player/a/wrench"
const SEAT := "item/player/a/passenger-seat"
const BASE := "item/player/a/mount-bases"
const CID := "container/earth/station/1"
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


func _select(id: String,index: int) -> void:
	_act("a","inventory.move_slot",{"source":"player","target":"hotbar","item_id":id,
		"from_index":graph._items[id].location.slot_index,"to_index":index,"expected":""})
	_act("a","inventory.select_hotbar",{"selected_hotbar_index":index})


# Fixed sockets from the original GRID-3 saves have no surface fields.
func _legacy_chest(options: Dictionary) -> void:
	var old := Graph.new()
	old.setup("earth",1,options)
	old.ensure_player("a")
	var mid := ROOT+"/chest"
	var id := "item/earth/chest/buggy/1/chest"
	var cid := "container/earth/buggy/1"
	old._items[id] = {"item_id":id,"definition_id":"item/earth/chest","quantity":1,"mounted":true,
		"location":{"kind":"MOUNT","mount_id":mid,"owner_player_id":"a"}}
	old._containers[cid] = {"container_id":cid,"owner_item_id":id,"capacity":6,"slots":[]}
	old._mounts[ROOT] = {"mount_id":ROOT,"owner":"a","revision":1,"item_id":""}
	old._mounts[mid] = {"mount_id":mid,"socket_id":"chest","item_id":id}
	graph = Graph.new()
	graph.setup("earth",1,options)
	_check(graph.restore_durable_state(old.export_durable_state()).success,"fixed socket save")
	_select(WRENCH,6)
	_act("a","item.detach",{"mount_id":mid,"grid_revision":1})
	_select(id,4)
	_act("a","item.mount",{"mount_id":ROOT+"/p3","grid_revision":2,"item_id":id,
		"support":"battery","face":2,"hit_mm":[-1000,800,0],"turn":1})
	_act("a","container.open",{"container_id":cid})
	_check(graph._mounts[ROOT+"/p3"].container_id == cid,"legacy container retained")


func _passenger_kit(car, options: Dictionary) -> void:
	graph = Graph.new()
	graph.setup("earth",1,options)
	graph.ensure_player("a")
	graph.ensure_player("b")
	for id in [WRENCH,SEAT]:
		_check(graph._items[id].location.kind == "INVENTORY" and id not in graph._inventories.a.hotbar,"kit starts in bag")
	var install := {"mount_id":ROOT+"/p1","item_id":SEAT,"grid_revision":0,
		"support":"battery","face":2,"hit_mm":[-1000,800,0],"turn":0}
	var remove := {"mount_id":ROOT+"/p1","grid_revision":1}
	_act("a","item.mount",install,"GRID_SELECT_PART")
	_select(SEAT,4)
	_act("a","item.mount",install)
	car.rig.Sockets.project(car.rig,graph._mounts)
	_check(car.rig.has_passenger_seat() and graph._inventories.a.hotbar[4] == "","seat mounted from selected key")
	var restored := Graph.new()
	restored.setup("earth",1,options)
	_check(restored.restore_durable_state(graph.export_durable_state()).success,"restore passenger seat")
	graph = restored
	graph.ensure_player("a")
	_check(graph._items[SEAT].location.kind == "MOUNT" and SEAT not in graph._inventories.a.inventory,"no kit on reconnect")
	var duplicate := install.duplicate(true)
	duplicate.merge({"item_id":"item/player/b/passenger-seat","mount_id":ROOT+"/p2","grid_revision":1},true)
	_act("b","inventory.move_slot",{"source":"player","target":"hotbar","item_id":duplicate.item_id,
		"from_index":graph._items[duplicate.item_id].location.slot_index,"to_index":4,"expected":""})
	_act("b","inventory.select_hotbar",{"selected_hotbar_index":4})
	_act("b","item.mount",duplicate,"GRID_SEAT_EXISTS")
	_act("a","item.detach",remove,"GRID_WRENCH_REQUIRED")
	_select(WRENCH,6)
	car.passenger = "b"
	_act("a","item.detach",remove,"GRID_SEAT_OCCUPIED")
	car.passenger = ""
	_act("a","item.detach",remove)
	car.rig.Sockets.project(car.rig,graph._mounts)
	_check(not car.rig.has_passenger_seat() and graph._items[SEAT].location.kind == "INVENTORY","detach returns same seat")
	_check(graph._inventories.a.hotbar[6] == WRENCH,"dismantling keeps wrench")
	_select(SEAT,4)
	install.merge({"mount_id":ROOT+"/p3","grid_revision":2},true)
	_act("a","item.mount",install)
	_check(graph._mounts[ROOT+"/p3"].item_id == SEAT,"remount preserves item identity")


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
	var id := "item/earth/chest/1"
	var chest := {"mount_id":ROOT+"/p1","item_id":id,"grid_revision":0,
		"support":"battery","face":2,"hit_mm":[-1000,800,0],"turn":1}
	var block := {"mount_id":ROOT+"/p2","item_id":BASE,"grid_revision":1,
		"support":"nose","face":2,"hit_mm":[950,720,0],"turn":0}
	var near := CONTEXT.duplicate(true)
	near.interaction_origin.x = -2.4
	near.player_position.x = -2.4
	var contents: Array = graph._containers[CID].slots.duplicate()
	_act("a","item.pickup",{"item_id":id,"pack_chest":true},"",near)
	_act("a","item.mount",chest,"GRID_SELECT_PART")
	_select(id,4)
	_act("a","item.mount",chest)
	var replay := graph.execute("a",1,"op/%d"%sequence,"item.mount",chest,CONTEXT)
	_check(replay.success and replay.replay and graph._containers[CID].slots == contents,"loaded replay")
	_act("a","item.mount",chest,"GRID_STALE")
	_act("b","container.open",{"container_id":CID},"GRID_ACCESS_DENIED")
	_act("a","item.mount",block,"GRID_SELECT_PART")
	_select(BASE,5)
	var spoof := block.duplicate(true)
	spoof.hit_mm[1] += 500
	_act("a","item.mount",spoof,"GRID_INVALID_TARGET")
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
	var stash := {"container_id":CID,"source":"hotbar","from_index":0,"target":"external","to_index":2,
		"item_id":"item/player/a/shovel","expected":""}
	_act("a","inventory.move_slot",stash)
	var blocked := CONTEXT.duplicate(true)
	blocked["terrain_blocked"] = true
	_act("a","item.drop",{"container_id":CID,"source":"external","from_index":2,
		"item_id":stash.item_id},"ITEM_INTERACTION_OCCLUDED",blocked)
	var wire = JSON.parse_string(JSON.stringify(graph.create_snapshot(),"",true,true))
	var projection = preload("res://scripts/runtime/networked_gameplay/m5/m4_item_graph_ui_projection_p1_slots.gd").new()
	_check(projection.accept_snapshot(wire).success,"loaded wire snapshot accepted")
	_check(projection.build_screen("a").external.cells[2].item_id==stash.item_id,"loaded UI cell")
	_act("a","container.close",{"container_id":CID})
	car.rig.Sockets.project(car.rig,graph._mounts)
	_check(car.rig.mounts.p1.kg > 12,"loaded mass")
	var remove := {"mount_id":ROOT+"/p1","grid_revision":3}
	_act("a","item.detach",remove,"GRID_WRENCH_REQUIRED")
	_select(WRENCH,6)
	_act("a","container.open",{"container_id":CID})
	_act("a","item.detach",remove,"GRID_CLOSE_CHEST")
	_act("a","container.close",{"container_id":CID})
	var valid := graph.export_durable_state()
	for field in ["at_mm","size_mm","support","hit_mm","cargo_g","container_id"]:
		var broken: Dictionary = valid.duplicate(true)
		for row in broken.snapshot.mounts:
			if row.mount_id == ROOT+"/p1":
				match field:
					"support": row.support = "p2"
					"cargo_g": row.cargo_g += 1
					"container_id": row.container_id = "container/earth/station/2"
					_: row[field][1] += 1
		broken.snapshot = Graph.Utils.finalize_json_checksum(broken.snapshot)
		broken = Graph.Utils.finalize_json_checksum(broken)
		_check(not graph.restore_durable_state(broken).success,"invalid placement "+field)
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
	_act("a","item.detach",remove)
	_check(graph._items[id].location.kind=="INVENTORY" and graph._containers[CID].slots.size()==3,"loaded detach")
	_select(id,4)
	chest.mount_id = ROOT+"/p5"
	chest.grid_revision = 4
	_act("a","item.mount",chest)
	_act("a","inventory.select_hotbar",{"selected_hotbar_index":5})
	for n in [6,7]:
		block.mount_id = ROOT+"/p"+str(n)
		block.grid_revision = n-1
		block.support = "p2" if n == 6 else "p6"
		block.hit_mm[1] += 180
		_act("a","item.mount",block)
	_check(graph._items[BASE].location.kind=="MOUNT" and graph._inventories.a.hotbar[5]=="","last unit")
	_act("a","inventory.select_hotbar",{"selected_hotbar_index":6})
	_act("a","item.detach",{"mount_id":ROOT+"/p2","grid_revision":7},"GRID_SUPPORT_IN_USE")
	_act("a","item.detach",{"mount_id":ROOT+"/p7","grid_revision":7})
	_legacy_chest(options)
	_passenger_kit(car,options)
	car.free()
	Movement.earth_floor = null
	print("GRID3 failures=",failures)
	quit(int(failures>0))
