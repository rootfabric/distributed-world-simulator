extends SceneTree
## Local playable trial. Fixed, graded part of the real range, no network.
const Space = preload("trunk_space.gd")
const Timber = Space.Timber
const Cut = preload("trunk_cut.gd")
const Grove = Space.Grove
const TARGET := Vector2i(4, -12)
var space := Space.new()
var camera := Camera3D.new()
var player := CharacterBody3D.new()
var grove: Grove
var hud: Label
var _visible_trees := {}
var _cooldown := 0.0
var _ready := false
var _swing := 0.0
var _capture_mode := false


func _initialize() -> void:
	_setup.call_deferred()


func _setup() -> void:
	root.add_child(space)
	var floor_body := StaticBody3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(320, 1, 320)
	var surface := CollisionShape3D.new()
	surface.shape = box
	floor_body.add_child(surface)
	floor_body.position = Vector3(40, -0.5, -150)
	root.add_child(floor_body)
	var tree := space.tree_at(TARGET)
	var start: Vector3 = tree.pose.origin + Vector3.BACK * 2.8
	var capsule := CapsuleShape3D.new()
	capsule.height = 1.8
	capsule.radius = 0.28
	var shape := CollisionShape3D.new()
	shape.shape = capsule
	shape.position.y = 0.9
	player.add_child(shape)
	player.position = Vector3(start.x, 0.01, start.z)
	camera.position.y = 1.55
	player.add_child(camera)
	root.add_child(player)
	space.focus([player.position])
	if DisplayServer.get_name() == "headless":
		# A failed GDScript assertion stops its coroutine, not the process.
		create_timer(30.0).timeout.connect(quit.bind(1))
		await _check()
		return
	var floor_mesh := MeshInstance3D.new()
	floor_mesh.mesh = PlaneMesh.new()
	floor_mesh.mesh.size = Vector2(320, 320)
	floor_mesh.position = Vector3(40, 0, -150)
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = preload("res://assets/earth_flight/grass_path_2.jpg")
	mat.uv1_scale = Vector3(65, 65, 1)
	mat.albedo_color = Color("98a379")
	mat.roughness = 1
	floor_mesh.material_override = mat
	root.add_child(floor_mesh)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-48, -37, 0)
	sun.light_energy = 0.9
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 55
	root.add_child(sun)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color("aecede")
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("eeffee")
	env.ambient_light_energy = 0.62
	env.fog_enabled = true
	env.fog_density = 0.009
	camera.environment = env
	root.msaa_3d = Viewport.MSAA_4X
	grove = Grove.new()
	root.add_child(grove)
	grove.set_process(false)
	grove.bind(Grove.Soil.new())
	# Fixed visual patches let us isolate the cost of collision streaming.
	for x in range(-2, 3):
		for z in range(-4, 1):
			var job := {"key":Vector3i(x, z, 1), "lod":Grove.NEAR, "groups":{}}
			space.builder.jobs = [job]
			space.builder.build()
			grove._publish(job)
			for entries in job.groups.values():
				for entry in entries:
					if entry.group < Grove.HAZEL:
						_visible_trees[entry.pose.origin] = entry
	space.builder.jobs.clear()
	hud = Label.new()
	hud.position = Vector2(22, 18)
	hud.add_theme_font_size_override("font_size", 18)
	hud.add_theme_constant_override("outline_size", 6)
	root.add_child(hud)
	var sight := Label.new()
	sight.text = "+"
	sight.add_theme_font_size_override("font_size", 28)
	sight.add_theme_constant_override("outline_size", 5)
	sight.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	sight.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	root.add_child(sight)
	sight.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_ready = true
	if OS.get_cmdline_user_args().size() >= 2 and OS.get_cmdline_user_args()[0] == "--capture":
		_capture_mode = true
		await _capture()
		return
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	root.window_input.connect(_input)
	root.close_requested.connect(quit)


func _input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		player.rotate_y(-event.relative.x * 0.0025)
		camera.rotation.x = clampf(camera.rotation.x - event.relative.y * 0.0025, -1.35, 1.35)
	if event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_LEFT:
			_swing = Timber.TOOL_J
		if event.button_index == MOUSE_BUTTON_RIGHT:
			_swing = Timber.LIGHT_J


func _physics_process(dt: float) -> bool:
	if not _ready:
		return false
	if not _capture_mode and Input.is_physical_key_pressed(KEY_ESCAPE):
		quit()
		return false
	var wish := Vector3(int(Input.is_physical_key_pressed(KEY_D)) - int(Input.is_physical_key_pressed(KEY_A)),
		0, int(Input.is_physical_key_pressed(KEY_S)) - int(Input.is_physical_key_pressed(KEY_W)))
	if _capture_mode:
		wish = Vector3.ZERO
	space.focus([player.position])
	player.velocity = player.basis * wish.normalized() * 5.0 + Vector3.DOWN
	player.move_and_slide()
	player.position.x = clampf(player.position.x, 10, 63)
	player.position.z = clampf(player.position.z, -165, -128)
	_cooldown -= dt
	if _swing > 0 and _cooldown <= 0.0:
		_chop()
		_cooldown = 0.35
	_swing = 0.0
	_status()
	return false


func _status() -> void:
	var target := space.aim(camera.global_position, -camera.global_basis.z)
	var prompt := "Подойдите к стволу" if space.falling.is_empty() else "Разрыв волокон   •   Верхушка отделена"
	if not target.is_empty():
		var wood: Timber = space.timber.get(target.cell)
		prompt = "Древесина   •   Целый ствол"
		if wood:
			var state := wood.state(wood.seam(target.height))
			prompt = "Древесина   •   %.2f м   •   %s   •   %.1f / %.0f Дж/кг" % [
				state.height, state.stage, state.work, wood.law.tear]
	hud.text = "Рубка     •     Коллайдеры  %d     •     Отделённые стволы  %d\n%s\nWASD   движение      ЛКМ   сильный удар      ПКМ   слабый      Esc   выход" % [
		space.active.size(), space.falling.size(), prompt]


func _chop() -> void:
	var result := space.strike(camera.global_position, -camera.global_basis.z, _swing)
	if result.is_empty():
		return
	var wood: Timber = space.timber[result.cell]
	var tree := space.tree_at(result.cell)
	var entry: Dictionary = _visible_trees[tree.pose.origin]
	if not entry.has("standing"):
		var standing := MeshInstance3D.new()
		standing.mesh = Grove.TEMPLATES[entry.group]
		standing.transform = entry.pose
		space.add_child(standing)
		entry.standing = standing
		var hidden := Transform3D(Basis(Vector3.ZERO, Vector3.ZERO, Vector3.ZERO), Vector3.ZERO)
		entry.batch.set_instance_transform(entry.index, hidden)
	var height: float = tree.pose.basis.y.length()
	if wood.cut == 0:
		Cut.mark(entry.standing, wood, height)
		return
	var log_body: RigidBody3D = space.falling[result.cell]
	var pieces := Cut.split(Grove.TEMPLATES[entry.group], wood.cut / height)
	entry.standing.set_surface_override_material(0, null)
	entry.standing.mesh = pieces[0]
	var visual := MeshInstance3D.new()
	visual.mesh = pieces[1]
	visual.transform = log_body.transform.affine_inverse() * entry.pose
	log_body.add_child(visual)


func _capture() -> void:
	var folder := OS.get_cmdline_user_args()[1]
	for frame in 300:
		await physics_frame
		if frame == 10 or frame == 45:
			_swing = Timber.LIGHT_J
		if frame == 82:
			_swing = Timber.TOOL_J
		if frame == 84:
			if not space.falling.has(TARGET):
				push_error("The trial did not fell the targeted tree")
				quit(1)
				return
			camera.top_level = true
			camera.global_position = player.position + Vector3(-8, 3.0, 0)
			camera.look_at(Vector3(35.75, 3.0, -153))
		if frame == 250:
			camera.global_position = player.position + Vector3(-0.9, 2.35, -1.65)
			camera.look_at(space.tree_at(TARGET).pose.origin + Vector3.UP * 1.47)
		if frame in [4, 35, 70, 154, 230, 275] or ("--frames" in OS.get_cmdline_user_args() and frame % 2 == 0):
			await RenderingServer.frame_post_draw
			root.get_texture().get_image().save_png(folder + "/trunk-%d.png" % frame)
	quit()


func _check() -> void:
	await physics_frame
	await physics_frame
	assert(_check_wood())
	var eye := camera.global_position
	var direction := Vector3.FORWARD
	assert(space.aim(eye, direction).get("cell") == TARGET)
	assert(player.test_move(player.transform, direction * 3.5))
	var home := player.position
	var origin: Vector3 = space.tree_at(TARGET).pose.origin
	var count := space.active.size()
	var created := space.spawned
	space.focus([home])
	assert(space.spawned == created and space.removed == 0)
	space.focus([home, home])
	assert(space.active.size() == count)
	space.focus([origin + Vector3.UP * 100])
	assert(space.active.is_empty())
	space.focus([home])
	space.focus([origin + Vector3.BACK * 28])
	assert(space.active.has(TARGET))
	space.focus([origin + Vector3.BACK * 35])
	assert(not space.active.has(TARGET))
	space.focus([home, origin + Vector3.BACK * 35])
	assert(space.active.has(TARGET))
	await physics_frame
	assert(space.strike(eye, direction, -1.0).is_empty() and space.timber.is_empty())
	var first := space.strike(eye, direction, Timber.LIGHT_J)
	assert(first.cell == TARGET and first.state.stage == "Смятие")
	var wood: Timber = space.timber[TARGET]
	assert(space.active.has(TARGET))
	space.focus([])
	assert(space.active.is_empty())
	space.focus([home])
	await physics_frame
	assert(wood.state(wood.seam(first.height)).work == first.state.work)
	var second := space.strike(eye, direction, Timber.LIGHT_J)
	assert(second.state.stage == "Излом волокон")
	var last := space.strike(eye, direction)
	assert(last.state.stage == "Разрыв" and space.falling.size() == 1)
	assert(wood.graph.broken == 1 and is_equal_approx(wood.stump_kg + wood.detached_kg, wood.total_kg))
	assert(is_equal_approx(space.falling[TARGET].mass, wood.detached_kg))
	print("wood J/kg=", [first.state.work, second.state.work, last.state.work],
		" cut m=", wood.cut, " stump/log kg=", [wood.stump_kg, wood.detached_kg])
	assert(space.strike(eye, direction).is_empty())
	for i in 180:
		await physics_frame
	var tilt := absf(space.falling[TARGET].basis.y.dot(Vector3.UP))
	print("trunk tilt cosine=", tilt)
	assert(tilt < 0.45)
	for i in 195:
		await physics_frame
	assert(space.falling.is_empty())
	space.focus([])
	space.focus([home])
	await physics_frame
	assert(space.active.has(TARGET) and not space.active[TARGET].has_meta("cell"))
	assert(is_equal_approx(space.active[TARGET].get_child(0).shape.height, wood.cut))
	assert(player.test_move(player.transform, direction * 3.5))
	assert(space.aim(eye, direction).is_empty())
	var ray := PhysicsRayQueryParameters3D.create(eye + Vector3.UP, eye + Vector3.UP + direction * 3.5)
	assert(space.get_world_3d().direct_space_state.intersect_ray(ray).is_empty())
	space.focus([])
	_measure()
	print("TRUNK TRIAL PASS")
	quit()


func _check_wood() -> bool:
	for kind in range(Grove.SPRUCE, Grove.OAK + 1):
		var y := 0.14625
		var start := Time.get_ticks_usec()
		var halves := Cut.split(Grove.TEMPLATES[kind], y)
		print("split ", kind, " us=", Time.get_ticks_usec() - start, " seam=", halves[0].get_aabb().end.y," ",halves[1].get_aabb().position.y)
		# Godot adds a small epsilon to mesh bounds.
		assert(absf(halves[0].get_aabb().end.y - y) < 0.00002)
		assert(absf(halves[1].get_aabb().position.y - y) < 0.00002)
		for part in halves:
			assert(part.get_surface_count() >= 2)
	var tree := space.tree_at(TARGET)
	var pine := Timber.new(tree)
	var oak := Timber.new({"group":Grove.OAK, "pose":tree.pose})
	var thick_pose: Transform3D = tree.pose
	thick_pose.basis = thick_pose.basis.scaled_local(Vector3(1.5, 1, 1.5))
	var thick := Timber.new({"group":Grove.PINE, "pose":thick_pose})
	var h := 3 * pine.step
	var sample := Timber.new(tree)
	var edge: Dictionary = sample.graph.bonds[sample.seam(h)]
	assert(sample.strike(h, edge.opening * 0.01).stage == "Целый ствол")
	assert(sample.strike(h, edge.opening * 0.98).stage == "Излом волокон")
	assert(sample.strike(h, edge.opening * 0.02).stage == "Разрыв")
	var damage: float = pine.strike(h, Timber.LIGHT_J).damage
	assert(is_equal_approx(oak.strike(h, Timber.LIGHT_J).damage * 1.5, damage))
	assert(is_equal_approx(thick.strike(h, Timber.LIGHT_J).damage * 2.25, damage))
	assert(pine.strike(h + pine.step, Timber.LIGHT_J).damage < 1)
	assert(pine.state(pine.seam(h)).damage == damage)
	assert(pine.strike(h, NAN).is_empty() and pine.strike(h, 0).is_empty())
	assert(pine.strike(h, 10000).stage == "Разрыв" and pine.cut == h)
	assert(pine.strike(h, 10000).is_empty() and pine.graph.broken == 1)
	return true


func _measure() -> void:
	var total := 0
	var radius := int(Grove.RADIUS / Grove.STEP)
	for x in range(-radius, radius):
		for z in range(-radius, radius):
			total += int(not space.tree_at(Vector2i(x,z)).is_empty())
	print("tree count=", total)
	for actors in [1, 2, 8]:
		var samples := []
		var counts := []
		var before := space.spawned
		var released := space.removed
		for step in 256:
			var points := []
			for j in actors:
				points.append(space.builder._map.point(-256 + step * 2, 1, -156 - j * 100))
			var start := Time.get_ticks_usec()
			space.focus(points)
			samples.append(Time.get_ticks_usec() - start)
			counts.append(space.active.size())
		samples.sort()
		counts.sort()
		print("actors=", actors, " active median/max=", counts[128], "/", counts.back(),
			" focus us median/p95=", samples[128], "/", samples[243], " spawned=", space.spawned-before)
		space.focus([])
		assert(space.active.is_empty() and space.spawned - before == space.removed - released)
