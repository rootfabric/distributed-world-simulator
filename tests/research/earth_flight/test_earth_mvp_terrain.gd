extends SceneTree

const Earth = preload("res://scripts/world/earth/earth_flight_world.gd")
var failed := false

func _initialize() -> void:
	_test.call_deferred()

func check(valid: bool, label: String) -> void:
	if not valid:
		push_error(label)
		failed = true

func _test() -> void:
	var world := Earth.new()
	root.add_child(world)
	check(world.setup(), "setup")
	var anchor := world.get_surface_anchor()
	check(world._surface.cover == null, "demo cover disabled")
	check(world.get_canonical_spawn_direction() == world.find_biome_direction("grassland"), "spawn")
	for x in [-81, -80, -5, 0, 5, 80, 81]:
		for z in [-141, -140, -60, 0, 20, 21]:
			var p: Vector3 = anchor + world.surface_east * x - world.surface_north * z
			check(world.get_surface_height(p) == Earth.SITE_ELEVATION_M, "level perimeter")
			check(absf(world.get_altitude(world.get_surface_point(p))) < 0.0001, "contact")
	var origin := anchor + world.surface_center_direction * 1.75
	world.update_for_view(origin, origin, true)
	var camera := Camera3D.new()
	root.add_child(camera)
	camera.make_current()
	for offset in [Vector3.ZERO, Vector3(2.0, 2.0, 3.0), Vector3(0.0, 0.0, 130.0), Vector3(110., 100., 0.)]:
		camera.position = offset
		world._process(0.016)
		var mat: ShaderMaterial = world._surface.materials[0]
		var eye: float = mat.get_shader_parameter("eye")
		var grade: float = mat.get_shader_parameter("base")
		var delta: Vector3 = mat.get_shader_parameter("pad_delta")
		var expected: Vector3 = origin + offset
		check(absf(grade + eye - (expected.length()-world.planet_radius_m)) < 0.001, "height")
		check(delta.distance_to((expected.normalized() - world._surface.pad_center) * world.planet_radius_m)<0.001,"fixed pad")
		check(world._surface.global_position.distance_to(camera.global_position)<0.0001, "camera")
		check(camera.environment != null and camera.environment.sky != null, "sky")
	check(world.get_surface_height(world._surface.direction(0.0,-150.0)) == 0.0, "ocean")
	check(world.get_surface_height(world._surface.direction(27.99,86.92)) > 5000.0, "distant mountains")
	var server := Earth.new()
	server.render_enabled = false
	root.add_child(server)
	check(server.setup(), "CPU setup")
	check(server.earth_light == null and server._surface.get_child_count() == 0, "no graphics on M3")
	for offset_m in [-400, -140, -5, 21, 100, 240, 1000, 19000, 1000000]:
		var pos: Vector3 = anchor - world.surface_north * offset_m
		check(absf(server.get_surface_height(pos) - world.get_surface_height(pos)) < 0.001, "CPU and client terrain")
	print("EARTH_MVP_TERRAIN ", "FAIL" if failed else "PASS")
	quit(int(failed))
