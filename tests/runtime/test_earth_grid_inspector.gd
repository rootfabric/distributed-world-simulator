extends SceneTree
const Inspector = preload("res://scripts/world/earth/earth_grid_inspector.gd")
const Registry = preload("res://scripts/world/earth/earth_grid_registry.gd")
const Station = Registry.Station
const Sockets = Registry.Rig.Sockets

class RangeFixture extends Node3D:
	var station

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
	var chest := Station.DEFINITION+"/1"
	reg.station(station,[{"container_id":Station.container_id(0),"owner_item_id":chest}])
	var eye := Station.chest_position(0)+Vector3.BACK*3
	var end := eye+Vector3.FORWARD*8
	assert(reg.nearest(eye,end,eye).id == chest)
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
	view.camera.free()
	view.hud.free()
	view.free()
	ui.display({})
	assert(not ui.outline.visible)
	ui.close()
	assert(not ui.visible)
	print("EARTH_GRID_INSPECTOR PASS")
	quit()
