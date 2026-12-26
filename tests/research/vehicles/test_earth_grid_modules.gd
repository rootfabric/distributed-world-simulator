extends "res://tests/research/vehicles/test_earth_grid_mounts.gd"


func run() -> void:
	Movement.earth_floor = Buildings.Excavation.new()
	var car := Server.new()
	root.add_child(car)
	car.start(null)
	car.rig.state.merge({"x":-5.0,"z":-1.9,"h":0.0,"q":67500.0},true)
	var options := {"playable_sandbox":true,"grip_fixtures":true,"station_fixtures":true}
	graph.setup("earth",1,options)
	graph.ensure_player("a")
	graph.ensure_player("b")
	var panel := "item/player/a/hull-panel"
	var beam := "item/player/a/hull-beam"
	_check(graph._items.has(panel) and graph._items.has(beam),"hull kit")
	# Simulate a pre-hull save with the original kit already issued.
	for id in [panel,beam]:
		graph._remove_from_source(id,graph._items[id].location)
		graph._items.erase(id)
	graph._inventories.a.erase("hull_kit_issued")
	graph.ensure_player("a")
	graph.ensure_player("a")
	for id in [panel,beam,WRENCH,SEAT]:
		_check(graph._inventories.a.inventory.count(id) == 1,"kit issued once "+id)
	var detach := {"mount_id":ROOT+"/stock_battery","grid_revision":0}
	_act("a","item.detach",detach,"GRID_WRENCH_REQUIRED")
	_select(WRENCH,6)
	car.rig.state.s = 1.0
	_act("a","item.detach",detach,"GRID_PARK_REQUIRED")
	car.rig.state.s = 0.0
	car.driver = "b"
	_act("a","item.detach",{"mount_id":ROOT+"/stock_seat","grid_revision":0},"GRID_SEAT_OCCUPIED")
	car.driver = ""
	_act("a","item.detach",detach)
	car.rig.Sockets.project(car.rig,graph._mounts)
	var battery := "item/earth/buggy/1/stock_battery"
	_check(car.rig.state.q == 0 and graph._items[battery].charge_j == 67500,"battery removed")
	var orphan := graph.export_durable_state()
	_check(graph.validate_durable_state(orphan).success,"removed module save")
	orphan.snapshot.mounts = orphan.snapshot.mounts.filter(func(row): return row.mount_id != ROOT)
	_check(not graph.validate_durable_state(orphan).success,"no detached battery without grid header")
	_select(battery,4)
	_act("a","item.mount",{"mount_id":detach.mount_id,"grid_revision":1,"item_id":battery})
	car.rig.Sockets.project(car.rig,graph._mounts)
	_check(car.rig.state.q == 67500 and not graph._items.has(battery),"battery restored")
	_check(graph._inventories.a.hotbar[4] == "","hotbar released")
	car.rig.state.q = 12345.0
	_act("a","inventory.select_hotbar",{"selected_hotbar_index":6})
	_act("a","item.detach",detach,"GRID_STALE")
	detach.grid_revision = 2
	_act("b","item.detach",detach,"GRID_ACCESS_DENIED")
	_act("a","item.detach",detach)
	_check(graph._items[battery].charge_j == 12345 and not graph._mounts[ROOT].has("battery_charge_j"),"live charge on second detach")
	var block := {"mount_id":ROOT+"/p4","grid_revision":3,"item_id":BASE,
		"support":"battery","face":2,"hit_mm":[-1000,800,0],"turn":1}
	_select(BASE,5)
	_act("a","item.mount",block,"GRID_INVALID_TARGET")
	car.rig.Sockets.project(car.rig,graph._mounts)
	_select(battery,4)
	_act("a","item.mount",{"mount_id":detach.mount_id,"grid_revision":3,"item_id":battery})
	car.rig.Sockets.project(car.rig,graph._mounts)
	_check(car.rig.state.q == 12345,"spent charge stays spent")
	_act("a","inventory.select_hotbar",{"selected_hotbar_index":5})
	block.mount_id = ROOT+"/p5"
	block.grid_revision = 4
	_act("a","item.mount",block)
	_act("a","inventory.select_hotbar",{"selected_hotbar_index":6})
	detach.grid_revision = 5
	_act("a","item.detach",detach,"GRID_SUPPORT_IN_USE")
	var rev := 5
	for key in ["motor_front_l","wheel_front_l","seat","nose"]:
		var mid: String = ROOT+"/stock_"+key
		_act("a","item.detach",{"mount_id":mid,"grid_revision":rev})
		rev += 1
		car.rig.Sockets.project(car.rig,graph._mounts)
		_check(not car.rig.part_installed(key),"removed "+key)
		if key == "motor_front_l":
			_check(car.rig.part_installed("wheel_front_l"),"wheel independent")
		if key == "seat":
			_check(not car.rig.part_installed("back"),"backrest removed")
		var id: String = car.rig.Sockets.module_id(car.rig.vehicle,key)
		_select(id,4)
		_act("a","item.mount",{"mount_id":mid,"grid_revision":rev,"item_id":id})
		rev += 1
		car.rig.Sockets.project(car.rig,graph._mounts)
		_check(car.rig.part_installed(key),"restored "+key)
		_act("a","inventory.select_hotbar",{"selected_hotbar_index":6})
	var support := "nose"
	var height := 720
	for id in [panel,beam]:
		_select(id,4)
		var mid := ROOT+"/p"+str(rev+1)
		_act("a","item.mount",{"mount_id":mid,"grid_revision":rev,"item_id":id,
			"support":support,"face":2,"hit_mm":[950,height,0],"turn":1})
		rev += 1
		graph.ensure_player("a")
		_check(not graph._inventories.a.inventory.has(id),"hull not reissued")
		support = mid.get_file()
		height += 80
	var invalid := graph.export_durable_state()
	for row in invalid.snapshot.mounts:
		if row.mount_id == ROOT:
			row.missing = {"nose":true}
	_check(not graph.validate_durable_state(invalid).success,"missing support invalidates save")
	car.free()
	Movement.earth_floor = null
	print("GRID modules failures=",failures)
	quit(int(failures>0))
