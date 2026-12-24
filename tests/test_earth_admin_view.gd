extends SceneTree
const View = preload("res://scripts/world/earth/admin_view.gd")
var admin := false

class Client:
	var id := "a"
	func get_local_player_id() -> String:
		return id

func check_registry() -> void:
	var app = preload("res://scripts/app/earth_char1_avatar_app.gd").new()
	var client := Client.new()
	app.m3_multiplayer_client_runtime = client
	app._mvp_free_camera = true
	app._m3_attached = true
	app._range = app.RangeView.new()
	root.add_child(app._range)
	var key: String = app.Probe.KEY
	var registry = preload("res://scripts/core/command_registry.gd").new()
	OS.set_environment(key,"a".repeat(64))
	app.register_runtime_commands(registry,"test")
	assert(registry.execute_line("world.zones on").success)
	assert(registry.execute_line("world.colliders on").success)
	assert(not registry.execute_line("world.zones maybe").success)
	client.id = "b"
	assert(not registry.execute_line("world.colliders on").success)
	OS.unset_environment(key)
	registry.unregister_owner("test")
	app.register_runtime_commands(registry,"test")
	assert(not registry.has_command("world.zones"))
	assert(not registry.has_command("world.colliders"))
	app._range.station.free()
	app._range.free()
	app.free()
	print("EARTH ADMIN REGISTRY PASS")


func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	check_registry()
	var view := View.new()
	view.allowed = func(): return admin
	var earth := Node3D.new()
	var moon := Node3D.new()
	root.add_child(earth)
	root.add_child(moon)
	earth.add_child(view)
	var on: Array[String] = ["on"]
	var off: Array[String] = ["off"]
	assert(not view.command(on,"world.zones").success)
	assert(not view.command(on,"world.colliders").success)
	assert(not view.is_processing())
	admin = true
	assert(view.command(on,"world.zones").success)
	assert(view.zones.get_child_count() == 33)
	var body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	shape.shape = BoxShape3D.new()
	body.add_child(shape)
	earth.add_child(body)
	assert(view.command(on,"world.colliders").success)
	view._draw_near(Vector3.ZERO)
	assert(view.lines.mesh != null)
	view.switch_body(moon,true)
	view._draw_near(Vector3.ZERO)
	assert(view.lines.mesh == null)
	var rock := body.duplicate()
	moon.add_child(rock)
	view._draw_near(Vector3.ZERO)
	assert(view.lines.mesh != null)
	view.switch_body(earth,false)
	body.collision_layer = 0
	body.collision_mask = 0
	view._draw_near(Vector3.ZERO)
	assert(view.lines.mesh == null)
	body.collision_layer = 1
	shape.disabled = true
	view._draw_near(Vector3.ZERO)
	assert(view.lines.mesh == null)
	rock.free()
	body.free()
	View.Movement.earth_walls[Vector2.ZERO] = [AABB(Vector3.ZERO,Vector3.ONE)]
	view._draw_near(Vector3.ZERO)
	assert(view.lines.mesh.surface_get_array_len(0) == 24)
	View.Movement.earth_walls.clear()
	View.Movement.earth_floor = preload("res://scripts/world/earth/earth_excavation.gd").new()
	view._draw_near(Vector3.ZERO)
	assert(view.lines.mesh.surface_get_array_len(0) > 24)
	var soil = View.Movement.earth_floor
	var hill := preload("res://scripts/world/earth/hill/hill_field.gd").new()
	hill.seed()
	var dirty := {}
	for x in range(-16,-12):
		for z in range(-11,-6):
			for y in range(-1,4):
				dirty[Vector3i(x,y,z)] = true
	soil.update_hill(hill,dirty)
	var cave := Vector3(-28,1.7,-13)
	view._draw_near(cave)
	var ceiling := false
	var side := false
	for key in view.voxel_tiles:
		var tile = view.voxel_tiles[key]
		assert(tile.node.mesh.surface_get_array_index_len(0) > 0)
		for normal in tile.source.normals:
			ceiling = ceiling or normal.y < -0.7
			side = side or abs(normal.x) > 0.7
	print("CAVE tiles=",view.voxel_tiles.size()," ceiling=",ceiling," wall=",side)
	assert(ceiling and side)
	if OS.get_environment("ADMIN_CAPTURE") == "1":
		var eye := Camera3D.new()
		earth.add_child(eye)
		eye.position = Vector3(-28,1.7,-10)
		eye.current = true
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png("res://artifacts/admin-cave.png")
		eye.position = Vector3(0,45,90)
		eye.look_at(Vector3(0,0,-60))
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png("res://artifacts/admin-field.png")
		eye.free()
	var first = view.voxel_tiles.keys()[0]
	var old = view.voxel_tiles[first].node
	view._draw_near(cave)
	assert(view.voxel_tiles[first].node == old)
	soil.update_hill(hill,{first:true})
	view._draw_near(cave)
	assert(view.voxel_tiles[first].node != old)
	view.switch_body(moon,true)
	assert(view.voxel_tiles.is_empty() and view.lines.mesh == null)
	var dig := preload("res://scripts/world/earth/earth_dig_view.gd").new()
	moon.add_child(dig)
	var model := MeshInstance3D.new()
	dig.add_child(model)
	model.mesh = BoxMesh.new()
	dig._models[Vector3i.ZERO] = model
	view.moon_mesh = dig
	var lunar_soil = preload("res://scripts/world/moon_range/terrain.gd").new()
	view._sync_voxels(Vector3.ZERO,lunar_soil)
	assert(view.voxel_tiles.size() == 1)
	dig._models.clear()
	view._sync_voxels(Vector3.ZERO,lunar_soil)
	assert(view.voxel_tiles.is_empty())
	view.switch_body(earth,false)
	View.Movement.earth_floor = null
	assert(view.command(off,"world.zones").success)
	assert(view.lines != null and view.zones == null)
	admin = false
	view._process(0.2)
	assert(not view.is_processing() and view.lines == null)
	admin = true
	var camera := Camera3D.new()
	root.add_child(camera)
	camera.position = Vector3(0,2,26)
	assert(view.command(on,"world.zones").success)
	assert(view.command(on,"world.colliders").success)
	await process_frame
	await process_frame
	assert(view.is_processing())
	assert(view.server_label.text.begins_with("A"))
	camera.position = Vector3.ZERO
	view._process(0.25)
	assert(view.server_label.text.begins_with("B"))
	view.switch_body(moon,true)
	view._process(0.25)
	assert(view.server_label.text.begins_with("C") and not view.zones.visible)
	assert(view.command(off,"world.zones").success)
	assert(view.command(off,"world.colliders").success)
	assert(not view.is_processing())
	print("ADMIN VIEW PASS")
	quit()
