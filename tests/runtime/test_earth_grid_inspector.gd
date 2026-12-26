extends SceneTree
const Inspector = preload("res://scripts/world/earth/earth_grid_inspector.gd")
const Registry = preload("res://scripts/world/earth/earth_grid_registry.gd")
const Station = Registry.Station
const Sockets = Registry.Rig.Sockets

class RangeFixture extends Node3D:
	var station

class InventoryFixture extends RefCounted:
	signal item_graph_updated(snapshot: Dictionary)
	var earth_soil
	var selected := 0

	func point(x,y,z):
		return Vector3(x,y,z)

	func get_local_player_id():
		return "a"

	func get_local_player_record():
		return {"position":{"x":-1,"y":0,"z":2}}

	func get_item_graph_snapshot():
		return {"inventories":{"a":{"hotbar":["part",""],"selected_hotbar_index":selected}},
			"items":[{"item_id":"part","definition_id":Sockets.MATERIAL,"quantity":1,
			"location":{"kind":"INVENTORY","player_id":"a"}}]}


func _initialize() -> void:
	run.call_deferred()


func choose(ui, code: Key) -> bool:
	var event := InputEventKey.new()
	event.pressed = true
	event.physical_keycode = code
	assert(not ui.input(event))
	event.alt_pressed = true
	return ui.input(event)


func inspect_mounts(ui, rig, station) -> bool:
	ui.display({})
	var reg: Registry = ui.registry
	var chest := Sockets.part_id(rig.vehicle,"chest")
	var root_id: String = "grid/"+rig.vehicle
	var rows := {root_id:{"owner":"a","revision":9},root_id+"/chest":{"item_id":chest},
		root_id+"/right":{"item_id":Sockets.part_id(rig.vehicle,"right")}}
	Sockets.project(rig,rows)
	var slot: Dictionary = rig.mounts.chest
	var block: Dictionary = rig.mounts.right
	var pose := Transform3D(Basis(Vector3.UP,.64),Vector3(7,1,-12))
	reg.records.clear()
	reg.station(station,[{"container_id":Station.container_id(0),"owner_item_id":chest}])
	reg.vehicle(rig,pose,rig.state)
	assert(not reg.records.has(chest))
	var eye: Vector3 = pose*(slot.at+Vector3.BACK*2)
	var end: Vector3 = pose*(slot.at+Vector3.FORWARD*2)
	var car := reg.nearest(eye,end,eye)
	assert(car.parts["Блок"]==1 and car.parts["Сундук"]==1)
	ui.display(car)
	assert(ui.selected_id == rig.vehicle and ui.selected_revision == 9)
	assert(ui.selected_part == chest and ui.selected_slot == "chest")
	assert(ui.selected_local.is_equal_approx(slot.at))
	assert(ui.selected_hit_local.is_equal_approx(slot.at+Vector3.BACK*slot.size.z*.5))
	assert(ui.outline.transform.is_equal_approx(pose) and ui.lines.get_surface_count()==2)
	assert("Alt+E" in ui.text.text and "Владелец   a" in ui.text.text)
	assert(choose(ui,KEY_RIGHT))
	assert(ui.selected_part == block.id and ui.selected_slot == "right")
	assert("Alt+E" not in ui.text.text)
	ui.display(reg.nearest(eye,end,eye))
	assert(ui.selected_part == block.id)
	assert(choose(ui,KEY_0))
	assert(ui.selected_part == chest)
	var scroll := InputEventMouseButton.new()
	scroll.button_index = MOUSE_BUTTON_WHEEL_DOWN
	scroll.alt_pressed = true
	scroll.pressed = true
	assert(ui.input(scroll) and ui.selected_slot == "right")
	rows.erase(root_id+"/right")
	rows[root_id].revision += 1
	Sockets.project(rig,rows)
	reg.vehicle(rig,pose,rig.state)
	var smaller := reg.nearest(eye,end,eye)
	ui.display(smaller)
	assert(ui.selected_slot == "chest" and is_equal_approx(smaller.kg,car.kg-block.kg))
	ui.show_note("Нет доступа")
	ui.display(smaller)
	assert("Нет доступа" in ui.text.text)
	ui.display({})
	assert(ui.selected_slot.is_empty() and ui.selected_part.is_empty())
	Sockets.project(rig,{})
	reg.records.clear()
	return true


func placement_checks(ui: Inspector, rig) -> bool:
	var inv := {"hotbar":["part",""],"selected_hotbar_index":0}
	var item := {"item_id":"part","definition_id":Station.DEFINITION,"quantity":1,
		"location":{"kind":"INVENTORY","player_id":"a"}}
	var snapshot := {"inventories":{"a":inv},"items":[item]}
	assert(Inspector.held(snapshot,"a").kind=="chest")
	inv.selected_hotbar_index = 1
	assert(Inspector.held(snapshot,"a").is_empty())
	inv.selected_hotbar_index = 0
	item.location.kind = "CONTAINER"
	assert(Inspector.held(snapshot,"a").is_empty())
	item.location.kind = "INVENTORY"
	item.definition_id = Sockets.WRENCH
	assert(Inspector.held(snapshot,"a").kind=="wrench")
	item.definition_id = Sockets.SEAT
	assert(Inspector.held(snapshot,"a").kind=="seat")
	item.definition_id = Sockets.MATERIAL
	assert(Inspector.held(snapshot,"a").kind=="block")
	item.definition_id = Station.DEFINITION
	var reg := ui.registry
	reg.records.clear()
	var pose := Transform3D(Basis(Vector3.UP,.88),Vector3(48,0,-19))
	reg.vehicle(rig,pose,rig.state)
	var eye: Vector3 = pose*Vector3(-1,3,0)
	var end: Vector3 = pose*Vector3(-1,0,0)
	var row := reg.nearest(eye,end,eye)
	row.held = Inspector.held(snapshot,"a")
	row.actor = "a"
	ui.display(row)
	assert(ui.ghost.visible and ui.placement().is_empty() and ui.paint.albedo_color.r > ui.paint.albedo_color.g)
	var event := InputEventKey.new()
	event.pressed = true
	event.keycode = KEY_R
	assert(ui.input(event))
	var data := ui.placement()
	assert(data == {"support":"battery","face":2,"turn":1,"hit_mm":[-1000,800,0]})
	assert(ui.placement_item_id == "part" and ui.paint.albedo_color.g > ui.paint.albedo_color.r)
	var box := Sockets.placement({"model":rig.model,"mounts":{}}, "chest",data)
	assert(box.at.is_equal_approx(Vector3(-1,1.2,0)) and box.size.is_equal_approx(Vector3(.82,.8,1.04)))
	assert(ui.ghost.position == box.at and ui.ghost.mesh.size.is_equal_approx(box.size))
	assert(not Sockets.placement(rig,"block",data).is_empty())
	row.held = {"id":"kit","kind":"seat"}
	ui.display(row)
	assert(ui.ghost.visible and ui.seat_preview.visible and ui.placement().turn == 2)
	assert(is_equal_approx(absf(ui.seat_preview.rotation.y), PI))
	assert(ui.input(event) and ui.placement().turn == 3)
	var passenger := Sockets.placement(rig,"seat",ui.placement())
	assert(passenger.at.is_equal_approx(Vector3(-1,1.24,0)))
	assert(Sockets.placement(rig,"seat",data.merged({"face":-2},true)).is_empty())
	row.held = {"id":"tool","kind":"wrench"}
	ui.display(row)
	assert(not ui.ghost.visible and ui.placement().is_empty())
	rig.model.owner[rig.model.ids.nose] = 1
	assert(Sockets.placement(rig,"block",{"support":"core","face":2,"turn":0,"hit_mm":[950,480,0]}).is_empty())
	assert(Sockets.placement(rig,"block",{"support":"nose","face":2,"turn":0,"hit_mm":[950,720,0]}).is_empty())
	rig.model.owner[rig.model.ids.nose] = 0
	for bad in [{"support":"none"},{"face":-2},{"face":0},{"turn":4},{"turn":0.5},
			{"hit_mm":[-1000,801,0]},{"hit_mm":[-1000,800,550]},{"hit_mm":[0,INF,0]},{"hit_mm":[]}]:
		assert(Sockets.placement(rig,"block",data.merged(bad,true)).is_empty())
	var root_id: String = "grid/"+rig.vehicle
	var rows := {root_id:{"owner":"a","revision":11},root_id+"/p11":{"item_id":"part",
		"kind":"chest","at_mm":Sockets.mm(box.at),"size_mm":Sockets.mm(box.size),"support":"battery",
		"container_id":"cargo","cargo_g":4800,"turn":1}}
	Sockets.project(rig,rows)
	assert(is_equal_approx(rig.mounts.p11.kg,16.8))
	assert(Sockets.placement(rig,"block",data).is_empty())
	reg.vehicle(rig,pose,rig.state)
	row = reg.nearest(eye,end,eye)
	row.held = {"id":"more","kind":"block"}
	row.actor = "a"
	ui.display(row)
	assert(ui.selected_container_id=="cargo" and ui.selected_slot=="p11")
	assert(ui.placement().support=="p11" and ui.placement().hit_mm==[-1000,1600,0])
	assert("Alt+E" in ui.text.text)
	assert(choose(ui,KEY_RIGHT) and ui.placement().is_empty() and not ui.ghost.visible)
	ui.display({})
	assert(ui.placement_item_id.is_empty() and ui.selected_container_id.is_empty())
	Sockets.project(rig,{})
	reg.records.clear()
	return true


func run() -> void:
	var world := RangeFixture.new()
	root.add_child(world)
	var ui := Inspector.new()
	ui.start(world)
	ui.show()
	var reg := ui.registry
	var rig := Registry.Rig.new()
	world.add_child(rig)
	reg.vehicle(rig,Transform3D.IDENTITY,rig.state)
	var car: Dictionary = reg.records[rig.vehicle]
	ui.display(car)
	print(ui.text.text)
	assert(car.parts["Колёса"] == 4 and car.kg > 0 and ui.outline.visible)
	assert(choose(ui,KEY_RIGHT))
	assert(ui.selected_part=="battery" and "85.0 кг" in ui.text.text)
	assert(choose(ui,KEY_LEFT))
	assert(ui.selected_part=="core")
	reg.vehicle(rig,Transform3D.IDENTITY,{"q":0.0})
	assert("разряжена" in reg.records[rig.vehicle].status)
	var wheel = rig.model.wheels[0]
	rig.model.owner[wheel] = 1
	reg.vehicle(rig,Transform3D.IDENTITY,rig.state)
	assert(reg.records[rig.vehicle].parts["Колёса"] == 3 and reg.records[rig.vehicle].kg < car.kg)
	reg.records.clear()
	var station := Station.new()
	world.add_child(station)
	station.setup(true)
	assert(inspect_mounts(ui,rig,station))
	assert(placement_checks(ui,rig))
	var chest := Station.DEFINITION+"/1"
	reg.station(station,[{"container_id":Station.container_id(0),"owner_item_id":chest}])
	var eye := Station.chest_position(0)+Vector3.BACK*3
	var end := eye+Vector3.FORWARD*8
	assert(reg.nearest(eye,end,eye).id == chest)
	ui.display(reg.nearest(eye,end,eye))
	assert(ui.selected_container_id == Station.container_id(0) and "Alt+F" in ui.text.text)
	assert(reg.nearest(eye,end,eye+Vector3.BACK*10).is_empty())
	assert(reg.records.has("earth/station"))
	var model := Registry.Assembly.new()
	model.seed_room()
	reg.construction(model,model.rows[0].id)
	var first: Dictionary = reg.records.values().back()
	reg.construction(model,model.rows[-1].id)
	assert(first.id == reg.records.values().back().id and first.boxes.size() >= 28)
	ui.display(first)
	assert(ui.selected_part == str(model.rows[0].id))
	assert(choose(ui,KEY_RIGHT))
	assert(ui.selected_part != str(model.rows[0].id))
	model.surfaces.register_site(-1,"Дом",Vector3.ZERO,[AABB(Vector3.ZERO,Vector3.ONE)])
	reg.construction(model,-1)
	assert(reg.records["earth/site/1"].title == "Дом")
	ui.display(reg.records["earth/site/1"])
	assert(ui.selected_part == "1" and ui.selected_id == "earth/site/1")
	world.station = station
	var camera := Camera3D.new()
	world.add_child(camera)
	camera.position = eye
	var app := {"_range":world,"_workshop":{"model":model},"_kart_view":null,
		"_grid_chests":[{"container_id":Station.container_id(0),"owner_item_id":chest}]}
	world.transform = Transform3D(Basis(Vector3.UP,0.5),Vector3(500,10,40))
	assert(reg.inspect(app,camera,eye).id == chest)
	app._grid_chests.clear()
	assert(reg.inspect(app,camera,eye).get("id","") != chest and not reg.records.has(chest))
	var view := preload("res://scripts/research/vehicles/earth_kart_client.gd").new()
	world.add_child(view)
	view.serial = 1
	view.shown = Registry.Rig.START.duplicate()
	view.shown.x = 0.0
	view.shown.z = 0.0
	view.shown.h = 0.0
	view.add_child(view.rig)
	app._kart_view = view
	camera.position = Vector3(0,0.45,3)
	assert(reg.inspect(app,camera,camera.position).id == rig.vehicle)
	var runtime := InventoryFixture.new()
	runtime.earth_soil = {"map":runtime}
	app.m3_multiplayer_client_runtime = runtime
	camera.position = Vector3(-1,3,0)
	camera.rotation.x = -PI*.5
	ui.sample(app,camera,true)
	assert(ui.placement().support == "battery" and ui.ghost.visible)
	runtime.selected = 1
	runtime.item_graph_updated.emit(runtime.get_item_graph_snapshot())
	ui.sample(app,camera)
	assert(not ui.ghost.visible and ui.placement().is_empty())
	assert(not view.rig.has_passenger_seat())
	var base: String = "grid/"+view.rig.vehicle
	Sockets.project(view.rig,{base:{"revision":1,"owner":"a"},base+"/p1":{
		"kind":"seat","item_id":"kit","at_mm":[-1000,1240,0],"size_mm":[640,880,560],
		"support":"battery","turn":2}})
	assert(view.rig.has_passenger_seat() and view.rig.mounted_view.get_child_count()==1)
	# The camera can hit the fixed battery just below the passenger cushion.
	var at := Transform3D(Basis(Vector3.UP,0.72),Vector3(8,0,25))
	reg.records.clear()
	reg.vehicle(view.rig,at,view.shown)
	var side := at*Vector3(-3,.72,0)
	var support := reg.nearest(side,at*Vector3(-1,.72,0),side)
	assert(support.members[support.aim].id == "battery")
	support.actor = "a"
	ui.display(support)
	assert(ui.selected_slot.is_empty())
	support.held = {"kind":"wrench"}
	ui.display(support)
	assert(ui.selected_slot == "p1" and ui.selected_part == "kit")
	assert("ЛКМ" in ui.text.text)
	assert(choose(ui,KEY_RIGHT) and ui.selected_slot == "stock_battery")
	assert(choose(ui,KEY_0) and ui.selected_slot == "p1")
	var second := support.duplicate()
	second.members = support.members.duplicate()
	second.members.append({"id":"extra","slot":"p2"})
	view.rig.mounts.p2 = {"support":"battery"}
	assert(ui._wrench_target(second,second.aim) == second.aim)
	assert(ui._wrench_target(second,second.members.size()-1) == second.members.size()-1)
	view.rig.mounts.erase("p2")
	var saved: Dictionary = view.rig.mounts.p1
	view.rig.mounts.erase("p1")
	assert(choose(ui,KEY_0) and ui.selected_slot == "stock_battery")
	reg.vehicle(view.rig,at,view.shown)
	var stock := reg.nearest(side,at*Vector3(-1,.72,0),side)
	stock.held = {"kind":"wrench"}
	stock.actor = "a"
	ui.display(stock)
	assert(ui.selected_part == "battery" and ui.selected_slot == "stock_battery")
	assert("Аккумулятор багги" in ui.text.text and "ЛКМ" in ui.text.text)
	assert(choose(ui,KEY_RIGHT) and ui.selected_slot == "stock_seat")
	assert(choose(ui,KEY_0) and ui.selected_slot == "stock_battery")
	view.rig.mounts.p1 = saved
	var passenger: Transform3D = view.rig.passenger_seat()
	assert(passenger.origin.is_equal_approx(Vector3(-1,1.18,0)))
	assert(passenger.basis.x.is_equal_approx(Vector3.LEFT))
	view.mine = true
	view.riding = true
	view.passenger = "a"
	var seated := reg.seated(app,Vector3.ZERO)
	assert(not seated.parked)
	assert(seated.passenger_part == "kit" and seated.members.back().device)
	assert(seated.members.back().status == "Пассажир a")
	view.mine = false
	view.riding = false
	view.passenger = ""
	Sockets.project(view.rig,{})
	assert(not view.rig.has_passenger_seat())
	for key: String in Sockets.Modules.NAMES:
		var definition := Sockets.module_definition(key)
		var id := Sockets.module_id(view.rig.vehicle,key)
		var item := {"definition_id":definition,"item_id":id,"quantity":1,
			"location":{"kind":"INVENTORY","player_id":"a"}}
		var held := Inspector.held({"inventories":{"a":{"selected_hotbar_index":0,"hotbar":[id]}},"items":[item]},"a")
		assert(held.kind == "module" and held.key == key)
		Sockets.project(view.rig,{base:{"owner":"a","revision":2,"missing":{key:true}}})
		reg.vehicle(view.rig,at,view.shown)
		var row: Dictionary = reg.records[view.rig.vehicle]
		for part in row.members:
			assert(Sockets.module_key(part.id) != key)
		row.held = held
		row.actor = "a"
		row.feet = at*Vector3(-1.8,0,0)
		ui.display(row)
		assert(ui.placement().get("factory_slot") == "stock_"+key and ui.ghost.visible)
		assert(ui.placement_item_id == id)
		Sockets.project(view.rig,{base:{"owner":"a","revision":3,"battery_charge_j":321.0}})
		assert(view.rig.part_installed(key))
		if key == "battery":
			assert(view.rig.state.q == 321.0)
	for kind in ["panel","beam"]:
		var shape := Sockets.placement(view.rig,kind,{"support":"battery","hit_mm":[-1100,800,0],"face":2,"turn":1})
		assert(not shape.is_empty())
		view.rig.mounts.p1 = shape
		var attach := {"support":"p1","hit_mm":Sockets.mm(shape.at+Vector3.UP*shape.size.y*.5),"face":2,"turn":1}
		assert(not Sockets.placement(view.rig,"block",attach).is_empty())
		view.rig.mounts.clear()
	runtime.earth_soil.clear()
	view.camera.free()
	view.hud.free()
	view.free()
	ui.display({})
	assert(not ui.outline.visible)
	ui.close()
	assert(not ui.visible)
	print("EARTH_GRID_INSPECTOR PASS")
	quit()
