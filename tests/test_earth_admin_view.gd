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
	root.add_child(view)
	var on: Array[String] = ["on"]
	var off: Array[String] = ["off"]
	assert(not view.command(on,"world.zones").success)
	assert(not view.command(on,"world.colliders").success)
	assert(not view.is_processing())
	admin = true
	assert(view.command(on,"world.zones").success)
	assert(view.zones.get_child_count() == 40)
	var body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	shape.shape = BoxShape3D.new()
	body.add_child(shape)
	root.add_child(body)
	assert(view.command(on,"world.colliders").success)
	view._draw_near(Vector3.ZERO)
	assert(view.lines.mesh != null)
	shape.disabled = true
	view._draw_near(Vector3.ZERO)
	assert(view.lines.mesh == null)
	body.free()
	View.Movement.earth_walls[Vector2.ZERO] = [AABB(Vector3.ZERO,Vector3.ONE)]
	view._draw_near(Vector3.ZERO)
	assert(view.lines.mesh.surface_get_array_len(0) == 24)
	View.Movement.earth_walls.clear()
	View.Movement.earth_floor = preload("res://scripts/world/earth/earth_excavation.gd").new()
	view._draw_near(Vector3.ZERO)
	assert(view.lines.mesh.surface_get_array_len(0) > 24)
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
	view.lunar = true
	view._process(0.25)
	assert(view.server_label.text.begins_with("C") and not view.zones.visible)
	assert(view.command(off,"world.zones").success)
	assert(view.command(off,"world.colliders").success)
	assert(not view.is_processing())
	print("ADMIN VIEW PASS")
	quit()
