extends SceneTree
const Inspector = preload("res://scripts/world/earth/earth_grid_inspector.gd")
const Registry = preload("res://scripts/world/earth/earth_grid_registry.gd")
const Station = Registry.Station

class RangeFixture extends Node3D:
	var station

func _initialize() -> void:
	run.call_deferred()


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
	model.surfaces.register_site(-1,"Дом",Vector3.ZERO,[AABB(Vector3.ZERO,Vector3.ONE)])
	reg.construction(model,-1)
	assert(reg.records["earth/site/1"].title == "Дом")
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
