extends "res://tests/research/vehicles/test_earth_grid_storage.gd"

const SETTINGS := ROOT+"/settings"
const CHEST := "item/earth/chest/1"


func _restore(options: Dictionary) -> void:
	var wire = JSON.parse_string(JSON.stringify(graph.export_durable_state(),"",true,true))
	var copy := Graph.new()
	copy.setup("earth",1,options)
	_check(copy.restore_durable_state(wire).success,"restore settings")
	graph = copy


func _corruption() -> void:
	for field in ["grid_name","grid_enabled","chest_name","chest_revision"]:
		var bad := graph.export_durable_state().duplicate(true)
		for header in bad.snapshot.mounts:
			if header.mount_id == ROOT:
				if field == "grid_name":
					header.grid_name = "  "
				elif field == "grid_enabled":
					header.grid_enabled = "false"
		for item in bad.snapshot.items:
			if item.item_id == CHEST:
				if field == "chest_name":
					item.grid_name = "line\nbreak"
				elif field == "chest_revision":
					item.grid_revision = 1.5
		bad.snapshot = Graph.Utils.finalize_json_checksum(bad.snapshot)
		bad = Graph.Utils.finalize_json_checksum(bad)
		_check(not graph.validate_durable_state(bad).success,"reject invalid "+field)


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
	var near := _position(Vector3(-2.45,0,0))
	var far := _position(Vector3(-30,0,0))
	var chest := {"mount_id":"grid/"+CHEST+"/settings","grid_revision":0,"grid_name":"  Груз №1  "}
	_act("a","item.mount",chest,"ITEM_INTERACTION_OUT_OF_RANGE",far)
	Movement.earth_floor.item_line_clear = func(_a,_b,_id): return false
	_act("a","item.mount",chest,"ITEM_INTERACTION_OCCLUDED",near)
	Movement.earth_floor.item_line_clear = Callable()
	_act("a","item.mount",chest,"",near)
	_act("a","item.mount",chest,"GRID_STALE",near)
	_check(graph._items[CHEST].grid_name == "Груз №1" and graph._items[CHEST].grid_revision == 1,"named chest")
	_check(graph._open_containers.is_empty(),"rename does not open cargo")
	var rename := {"mount_id":SETTINGS,"grid_revision":0,"grid_name":"  Вездеход  "}
	var power := {"mount_id":SETTINGS,"grid_revision":1,"grid_enabled":false}
	_act("a","item.mount",rename,"GRID_OUT_OF_REACH",far)
	_act("a","item.mount",rename.merged({"grid_enabled":true}),"GRID_INVALID_SETTINGS")
	_act("a","item.mount",rename.merged({"driver":"a"}),"GRID_INVALID_SETTINGS",far)
	for name in [" ", "line\nbreak","x".repeat(49),false,42]:
		_act("a","item.mount",rename.merged({"grid_name":name},true),"GRID_INVALID_NAME")
	_act("a","item.mount",rename)
	_check(graph.execute("a",1,"op/%d"%sequence,"item.mount",rename,CONTEXT).replay,"rename replay")
	_act("a","item.mount",rename,"GRID_STALE")
	_act("a","item.mount",power.merged({"grid_enabled":1},true),"GRID_INVALID_SETTINGS")
	_act("b","item.mount",power,"GRID_ACCESS_DENIED")
	car.rig.state.s = 2.0
	car.driver = "b"
	_act("b","item.mount",power,"GRID_ACCESS_DENIED")
	_act("a","item.mount",power,"GRID_PARK_REQUIRED")
	car.driver = "a"
	_act("a","item.mount",power,"",far)
	car.driver = ""
	car.rig.state.s = 0.0
	_check(graph._mounts.size()==1 and graph._mounts[ROOT].owner=="a","one header, no fake sockets")
	_corruption()
	_restore(options)
	_act("a","item.pickup",{"item_id":CHEST,"pack_chest":true},"",near)
	chest.grid_revision = 1
	_act("a","item.mount",chest,"CONTAINER_NOT_FOUND",near)
	_select(CHEST,4)
	_act("a","item.mount",{"mount_id":ROOT+"/p3","grid_revision":2,"item_id":CHEST,
		"support":"battery","face":2,"hit_mm":[-1000,800,0],"turn":1})
	_check(graph._items[CHEST].grid_name=="Груз №1","cargo keeps name")
	_select(WRENCH,6)
	_act("a","item.detach",{"mount_id":ROOT+"/p3","grid_revision":3})
	_restore(options)
	var replica := {}
	for header in graph.create_snapshot().mounts:
		replica[header.mount_id] = header
	car.rig.Sockets.project(car.rig,replica)
	_check(car.rig.grid_name=="Вездеход" and not car.rig.grid_enabled and car.rig.grid_revision==4,"settings survived mount and detach")
	power.merge({"grid_revision":4,"grid_enabled":true},true)
	_act("a","item.mount",power)
	car.rig.Sockets.project(car.rig,graph._mounts)
	_check(car.rig.grid_enabled and car.rig.grid_name=="Вездеход","power restored")
	car.rig.Sockets.project(car.rig,{ROOT:{"owner":"a","revision":5}})
	_check(car.rig.grid_enabled and car.rig.grid_name=="","old snapshot defaults")
	car.free()
	Movement.earth_floor = null
	print("GRID_SETTINGS actions=",sequence," failures=",failures)
	quit(int(failures>0))
