extends SceneTree
## Inspect a generated patch with the same triangles as the static physics body.
const Layers = preload("res://scripts/world/planetary/generation/surface_layers.gd")
const Patch = preload("res://scripts/world/planetary/generation/terrain_patch.gd")
var presets := [
	["earth", 23.0, 10.0, 13, "Сахара", "e6b675"],
	["earth", 45.83, 6.86, 12, "Альпы", "afb7b9"],
	["earth", -3.0, -62.0, 13, "Амазония", "849667"],
	["moon", 12.0, 26.0, 10, "Луна", "a4a3a0"],
	["test_satellite", 35.0, 30.0, 8, "Спутник", "a58877"],
	["test_planet", 15.0, 40.0, 12, "Планета", "bc996e"],
]
var profiles: Dictionary
var camera := Camera3D.new()
var light := DirectionalLight3D.new()
var surface := MeshInstance3D.new()
var physics := StaticBody3D.new()
var collision := CollisionShape3D.new()
var label := Label.new()
var index := 0
var segments := 128
var base := false
var centre_delta := 0.0
var yaw := 0.6
var pitch := 0.66
var distance := 1.3
var span := 1.0
var custom := []
var keys := {}


func _initialize() -> void:
	call_deferred("_boot")


func _boot() -> void:
	profiles = JSON.parse_string(FileAccess.get_file_as_string(Layers.PROFILES))
	var args := OS.get_cmdline_user_args()
	if args.size() == 3 and profiles.has(args[0]) and args[1].is_valid_float() and args[2].is_valid_float():
		var lat := args[1].to_float()
		var lon := args[2].to_float()
		if absf(lat) > 90 or absf(lon) > 180:
			quit(1)
			return
		var level := clampi(roundi(log(profiles[args[0]].radius_m / 900.0) / log(2)), 1, 24)
		custom = [args[0], lat, lon, level, args[0], "c9b28a"]
	elif not args.is_empty() and args[0] != "--check":
		push_error("Expected body_id latitude longitude")
		quit(1)
		return
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color("192331")
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("dceaff")
	env.ambient_light_energy = 0.43
	camera.environment = env
	camera.fov = 48
	camera.far = 80000
	light.rotation_degrees = Vector3(-26, -42, 0)
	light.light_energy = 1.35
	physics.add_child(collision)
	for node in [surface, physics, camera, light, label]:
		root.add_child(node)
	label.position = Vector2(24, 20)
	label.add_theme_font_size_override("font_size", 18)
	label.add_theme_constant_override("outline_size", 6)
	if args.has("--check"):
		run_checks()
	else:
		rebuild()


func patch_level(_body, requested: int) -> int:
	return requested


func rebuild() -> void:
	var target: Array = presets[index] if custom.is_empty() else custom
	var profile: Dictionary = profiles[target[0]].duplicate(true)
	if base:
		profile.terrain.intensity = 0.0
	var generator := Layers.create(profile)
	var direction := Layers.Generator.direction(target[1], target[2])
	var level := patch_level(generator, target[3])
	var cell := Layers.Generator.address(direction, level)
	var patch := Patch.build(generator, cell, level, segments)
	var up: Vector3 = patch.origin.normalized()
	var east := up.cross(Vector3.UP if absf(up.y) < 0.95 else Vector3.RIGHT).normalized()
	var rotation := Basis(east, up, east.cross(up)).transposed()
	surface.mesh = Patch.mesh(patch)
	surface.basis = rotation
	var material := StandardMaterial3D.new()
	material.albedo_color = Color(target[5])
	material.roughness = 0.94
	surface.material_override = material
	physics.basis = rotation
	collision.shape = Patch.collider(patch)
	span = patch.vertices[0].distance_to(patch.vertices[segments])
	var cell_up := Layers.Generator.center(cell, level)
	var t: Dictionary = generator.sample(cell_up).layers.terrain
	centre_delta = t.delta_m
	label.text = "%s    ·    %s    ·    %.0f м    ·    %d × %d\n" % [
		target[4], "Исходная карта" if base else "Рельеф PLANET-3", span, segments, segments]
	label.text += "Центр ячейки    %.1f м    ·    Δ %+.1f м    ·    уклон %.1f°\n" % [
		t.elevation_m, t.delta_m, t.slope_deg]
	label.text += "1–6  место     B  сравнение     L  сетка     ← → ↑ ↓  камера     + −  масштаб"
	populate(generator, cell, patch, rotation)


func populate(_body, _cell, _patch, _rotation) -> void:
	pass


func _process(delta: float) -> bool:
	if not camera.is_inside_tree():
		return false
	for key in range(KEY_1, KEY_1 + presets.size()) + [KEY_B, KEY_L]:
		var pressed := Input.is_key_pressed(key)
		if pressed and not keys.get(key, false):
			select_key(key)
		keys[key] = pressed
	yaw += delta * (int(Input.is_key_pressed(KEY_RIGHT)) - int(Input.is_key_pressed(KEY_LEFT)))
	pitch = clampf(pitch + delta * (int(Input.is_key_pressed(KEY_UP)) - int(Input.is_key_pressed(KEY_DOWN))), 0.15, 1.55)
	distance = clampf(distance + delta * (int(Input.is_key_pressed(KEY_MINUS)) -
		int(Input.is_key_pressed(KEY_EQUAL) or Input.is_key_pressed(KEY_PLUS))), 0.22, 3.0)
	camera.position = Vector3(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch)) * span * distance
	camera.look_at(Vector3.ZERO)
	return false


func select_key(key: int) -> void:
	if key >= KEY_1 and key < KEY_1 + presets.size():
		custom.clear()
		index = key - KEY_1
	elif key == KEY_B:
		base = not base
	elif key == KEY_L:
		segments = 32 if segments == 128 else segments * 2
	rebuild()


func run_checks() -> void:
	segments = 32
	for i in presets.size():
		index = i
		rebuild()
		await physics_frame
		await physics_frame
		var faces := surface.mesh.get_faces()
		var worst := 0.0
		for triangle in [127, 385, 1056, 1732]:
			var a := surface.basis * faces[3 * triangle]
			var b := surface.basis * faces[3 * triangle + 1]
			var c := surface.basis * faces[3 * triangle + 2]
			var centre := (a + b + c) / 3.0
			var normal := (c - a).cross(b - a).normalized()
			var ray := PhysicsRayQueryParameters3D.create(centre + normal * 0.25, centre - normal * 0.25)
			var hit := physics.get_world_3d().direct_space_state.intersect_ray(ray)
			if hit.is_empty() or hit.position.distance_to(centre) > 0.01:
				push_error("Face contact failed " + str(i) + " " + str(hit))
				quit(1)
				return
			worst = maxf(worst, hit.position.distance_to(centre))
		print("LAB_RAY ", i, " worst_m=", worst)
	select_key(KEY_B)
	if not base or not is_zero_approx(centre_delta):
		push_error("Base relief toggle failed")
		quit(1)
		return
	select_key(KEY_L)
	if surface.mesh.get_faces().size() != 64 * 64 * 6:
		push_error("Resolution toggle failed")
		quit(1)
		return
	print("TERRAIN_LAB_PASS")
	quit(0)
