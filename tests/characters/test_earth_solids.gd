extends SceneTree

const Buildings = preload("res://scripts/world/earth/earth_buildings.gd")
const Materials = preload("res://scripts/world/earth/earth_item_materials.gd")
const Compiler = preload("res://scripts/world/earth/earth_fabric_compiler.gd")
const RangeView = preload("res://scripts/world/earth/earth_mvp_range.gd")
const Map = preload("res://scripts/world/earth/earth_voxel_map.gd")
var failures := 0


func _initialize() -> void:
	call_deferred("_run")


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		push_error(message)


func _run() -> void:
	for kind in Materials.SIMPLE.keys() + Compiler.RECIPES.keys():
		var rigid := RigidBody3D.new()
		var model := Compiler.build(kind,rigid)
		_check(model.success and rigid.get_child_count() > 0 and rigid.physics_material_override != null
				and Materials.STRENGTH.has(model.material),kind)
		rigid.free()
	var area := RangeView.new()
	root.add_child(area)
	area.setup_server(Map.new())
	var station = area.station
	station.sync(15)
	_check(area.post_count == 160,"perimeter")
	for key in station.fixtures:
		var solid: StaticBody3D = station.fixtures[key].node
		_check(solid.physics_material_override != null and solid.get_child_count() > 0,key)
	await physics_frame
	await physics_frame
	for key in ["sign/1","table/0"]:
		var y := 1.8 if key == "sign/1" else 0.8
		var query := PhysicsRayQueryParameters3D.create(Vector3(-1.87,y,-3),Vector3(-1.87,y,-5.3))
		var space := area.get_world_3d().direct_space_state
		var hit := space.intersect_ray(query)
		_check(not hit.is_empty() and hit.collider == station.fixtures[key].node,"ray " + key)
		station.strike(key)
		_check(not space.intersect_ray(query).is_empty(),"first hit " + key)
		station.strike(key)
		await physics_frame
		_check(space.intersect_ray(query).is_empty(),"removed " + key)
	var soil := Buildings.Excavation.new()
	Buildings.Movement.earth_floor = soil
	var pose := Transform3D(Basis.IDENTITY,Vector3(0,0.16,0))
	soil.update_item_obstacles({"test":{"key":"crate"}},{"test":pose})
	var start := Vector3(0,0,0.55)
	var finish := Vector3(0,0,0.35)
	_check(Buildings.Movement.slide_walls(start,finish).z > 0.42,"crate blocks feet")
	soil.update_item_obstacles({},{})
	_check(Buildings.Movement.slide_walls(start,finish) == finish,"pickup clears feet")
	Buildings.Movement.earth_floor = null
	area.free()
	_house()
	print("EARTH_SOLIDS failures=", failures)
	quit(int(failures > 0))


func _house() -> void:
	var server := Buildings.new()
	var client := Buildings.new()
	root.add_child(server)
	root.add_child(client)
	server.add_child(server.towers)
	client.add_child(client.towers)
	var plan := Buildings.Plan.new(0)
	var home := Buildings.Home.new()
	var model := Buildings.MeshBatch.new()
	server.add_child(home)
	client.add_child(model)
	home.setup(plan,false)
	model.setup(plan)
	server.houses.append(home)
	server.plans.append(plan)
	client.plans.append(plan)
	client.views.append(model)
	client.mount_masks.append(home.hp.duplicate())
	client.reports.append({"phase":home.SLEEP,"removed":0})
	var row := {"transport_session_id":"test","orientation_yaw":0.0,
		"position":Buildings.SITES[0]+Vector3(-1.44,0,4)}
	var event := server.strike("a",row,0.0,1)
	_check(event.site == 0 and home.moving.size() > 0,"brick wall")
	if event.site == 0 and not home.moving.is_empty():
		var id := int(event.target)
		_check(not home.hp[id],"detached")
		server._last_ms.clear()
		var second := server.strike("a",row,0.0,2)
		_check(second.get("target") == id,"repeat hit on real debris")
		_check(home.taken.has(id) and not home.debris().has(id),"moving brick crushed")
		home._compact()
		var next: int = home.rest.keys()[0]
		home.crush(next)
		_check(home.taken.has(next) and not home.debris().has(next),"resting brick crushed")
		home._compact()
		home.phase = home.SLEEP
		var packet := server.pack_state(0,home.snapshot())
		client.receive(packet)
		_check(client.reports[0].get("crushed_parts") == 2,"rejoin frame")
		var site: Vector3 = Buildings.SITES[0]
		var boxes: Array = Buildings.Movement.earth_walls[Vector2(site.x,site.z)]
		_check(boxes.size() == plan.count-2,"no phantom collision")
		var copy := plan.pose[id]
		_check(plan.intersect(copy.origin,copy.origin+Vector3.UP*0.01,home.hp,0,home.debris()).x != id,"no phantom target")
	server.free()
	client.free()
	Buildings.Movement.earth_walls.clear()
