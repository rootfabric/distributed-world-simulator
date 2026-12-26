extends Node3D
## Stage 0 interactive water test range — Russian UI, SDF rock + interval water visuals,
## floating bodies, source jets, pump/siphon pipes, flow arrows, side-by-side CA comparison,
## and programmatic hooks for screenshot capture on gl_compatibility (opengl3).

const Scenarios = preload("res://scripts/research/water/water_stage0_scenarios.gd")
const SurfaceMesh = preload("res://scripts/research/water/water_surface_mesh.gd")

var ctx: Dictionary = {}
var current_index: int = -1

var rock_node: MeshInstance3D = null
var water_node: MeshInstance3D = null
var ca_water_node: MeshInstance3D = null
var arrows_mi: MeshInstance3D = null
var arrows_mesh: ImmediateMesh = null
var fx_root: Node3D = null
var bodies_root: Node3D = null
var bodies_container: Node3D = null
var label_root: Node3D = null
var body_meshes: Array = []

var rock_mat: StandardMaterial3D = null
var water_mat: StandardMaterial3D = null
var ca_mat: StandardMaterial3D = null
var stream_mat: StandardMaterial3D = null
var arrow_mat: StandardMaterial3D = null

var camera: Camera3D = null
var fly_speed: float = 24.0
var yaw: float = 0.0
var pitch: float = -0.5
var mouse_look_active: bool = false

var paused: bool = false
var speed_mult: float = 1.0
var sim_accum: float = 0.0
var show_arrows: bool = false
var demo_mode: bool = false
var demo_timer: float = 0.0
var demo_cursor: int = 0

var mesh_timer: float = 0.0
var hud_timer: float = 0.0
var visual_time: float = 0.0
var last_action_text: String = "Выберите сценарий и нажимайте кнопки действий."
var tick_times: Array = []
var last_water_rebuild_ms: float = 0.0
var bound_grid = null

# UI nodes.
var ui_layer: CanvasLayer = null
var scenario_btns: Array = []
var action_box: VBoxContainer = null
var pause_btn: Button = null
var demo_btn: Button = null
var arrows_btn: Button = null
var hud_label: Label = null
var action_label: Label = null
var top_banner: Label = null

# Capture mode flags.
var capture_mode: bool = false
var manual_drive: bool = false


func _ready() -> void:
	_setup_materials()
	_setup_world_and_camera()
	_build_static_nodes()
	_build_ui()
	load_scenario(0)


func _setup_materials() -> void:
	rock_mat = StandardMaterial3D.new()
	rock_mat.vertex_color_use_as_albedo = true
	rock_mat.albedo_color = Color(0.95, 0.89, 0.82, 1.0)
	rock_mat.roughness = 0.92
	rock_mat.metallic = 0.0
	rock_mat.cull_mode = BaseMaterial3D.CULL_DISABLED

	water_mat = StandardMaterial3D.new()
	water_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	water_mat.albedo_color = Color(1.0, 1.0, 1.0, 0.90)
	water_mat.vertex_color_use_as_albedo = true
	water_mat.roughness = 0.10
	water_mat.metallic = 0.05
	water_mat.cull_mode = BaseMaterial3D.CULL_DISABLED

	ca_mat = StandardMaterial3D.new()
	ca_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	ca_mat.albedo_color = Color(1.0, 1.0, 1.0, 0.92)
	ca_mat.vertex_color_use_as_albedo = true
	ca_mat.roughness = 0.15
	ca_mat.cull_mode = BaseMaterial3D.CULL_DISABLED

	stream_mat = StandardMaterial3D.new()
	stream_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	stream_mat.albedo_color = Color(0.35, 0.88, 1.0, 0.62)
	stream_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	stream_mat.cull_mode = BaseMaterial3D.CULL_DISABLED

	arrow_mat = StandardMaterial3D.new()
	arrow_mat.albedo_color = Color(0.65, 1.0, 0.15, 1.0)
	arrow_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	arrow_mat.cull_mode = BaseMaterial3D.CULL_DISABLED


func _setup_world_and_camera() -> void:
	var env_node := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var psm := ProceduralSkyMaterial.new()
	psm.sky_top_color = Color(0.30, 0.52, 0.82)
	psm.sky_horizon_color = Color(0.72, 0.83, 0.96)
	psm.ground_horizon_color = Color(0.62, 0.68, 0.74)
	psm.ground_bottom_color = Color(0.28, 0.32, 0.36)
	psm.sky_curve = 0.12
	sky.sky_material = psm
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.68, 0.74, 0.82)
	env.ambient_light_energy = 0.88
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	env_node.environment = env
	add_child(env_node)

	var sun := DirectionalLight3D.new()
	sun.light_color = Color(1.0, 0.97, 0.90)
	sun.light_energy = 1.15
	sun.rotation_degrees = Vector3(-52.0, -28.0, 0.0)
	sun.shadow_enabled = true
	add_child(sun)

	# Secondary soft fill light from opposite side to illuminate cave mouths and bridge undersides.
	var fill := DirectionalLight3D.new()
	fill.light_color = Color(0.75, 0.86, 1.0)
	fill.light_energy = 0.45
	fill.rotation_degrees = Vector3(-30.0, 155.0, 0.0)
	fill.shadow_enabled = false
	add_child(fill)

	camera = Camera3D.new()
	camera.fov = 55.0
	camera.near = 0.2
	camera.far = 2500.0
	add_child(camera)
	camera.current = true


func _build_static_nodes() -> void:
	rock_node = MeshInstance3D.new()
	rock_node.name = "RockMesh"
	rock_node.material_override = rock_mat
	add_child(rock_node)

	water_node = MeshInstance3D.new()
	water_node.name = "WaterMesh"
	water_node.material_override = water_mat
	add_child(water_node)

	ca_water_node = MeshInstance3D.new()
	ca_water_node.name = "CAWaterMesh"
	ca_water_node.material_override = ca_mat
	add_child(ca_water_node)

	arrows_mesh = ImmediateMesh.new()
	arrows_mi = MeshInstance3D.new()
	arrows_mi.name = "FlowArrows"
	arrows_mi.mesh = arrows_mesh
	arrows_mi.material_override = arrow_mat
	arrows_mi.visible = false
	add_child(arrows_mi)

	# Ground context plane beneath stands.
	var ground_mi := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(900, 900)
	ground_mi.mesh = pm
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.30, 0.35, 0.30)
	gm.roughness = 1.0
	ground_mi.material_override = gm
	ground_mi.position = Vector3(10, -2.4, 0)
	add_child(ground_mi)

	fx_root = Node3D.new()
	fx_root.name = "Effects"
	add_child(fx_root)

	bodies_root = Node3D.new()
	bodies_root.name = "Bodies"
	add_child(bodies_root)
	bodies_container = bodies_root

	label_root = Node3D.new()
	label_root.name = "Labels"
	add_child(label_root)


func _build_ui() -> void:
	ui_layer = CanvasLayer.new()
	ui_layer.name = "UILayer"
	add_child(ui_layer)

	# --- Left controls panel ---
	var left_panel := PanelContainer.new()
	left_panel.name = "LeftPanel"
	left_panel.position = Vector2(10, 10)
	left_panel.custom_minimum_size = Vector2(282, 0)
	var left_style := StyleBoxFlat.new()
	left_style.bg_color = Color(0.08, 0.11, 0.16, 0.88)
	left_style.border_color = Color(0.25, 0.55, 0.8, 0.8)
	left_style.set_border_width_all(1)
	left_style.set_corner_radius_all(6)
	left_style.content_margin_left = 8
	left_style.content_margin_right = 8
	left_style.content_margin_top = 8
	left_style.content_margin_bottom = 8
	left_panel.add_theme_stylebox_override("panel", left_style)
	ui_layer.add_child(left_panel)

	var left_vbox := VBoxContainer.new()
	left_vbox.add_theme_constant_override("separation", 4)
	left_panel.add_child(left_vbox)

	var title := Label.new()
	title.text = "Стенд воды — Этап 0 (codex/water-r1)"
	title.add_theme_font_size_override("font_size", 16)
	title.add_theme_color_override("font_color", Color(0.55, 0.9, 1.0))
	left_vbox.add_child(title)

	var sub := Label.new()
	sub.text = "SDF-интервалы · целые мл · консервация объёма"
	sub.add_theme_font_size_override("font_size", 11)
	sub.add_theme_color_override("font_color", Color(0.75, 0.82, 0.9))
	left_vbox.add_child(sub)

	var sc_scroll := ScrollContainer.new()
	sc_scroll.custom_minimum_size = Vector2(0, 34)
	left_vbox.add_child(sc_scroll)

	var scen_grid := GridContainer.new()
	scen_grid.columns = 2
	scen_grid.add_theme_constant_override("h_separation", 4)
	scen_grid.add_theme_constant_override("v_separation", 4)
	left_vbox.add_child(scen_grid)

	var titles: PackedStringArray = Scenarios.scenario_titles()
	for i in titles.size():
		var b := Button.new()
		var short_names := ["1. Чаша и порог", "2. U-труба vs CA", "3. Пещера 40%", "4. Плотина и шлюз", "5. Река и насос", "6. 24 тыс. колонок"]
		b.text = short_names[i]
		b.custom_minimum_size = Vector2(126, 29)
		b.add_theme_font_size_override("font_size", 11)
		var idx: int = i
		b.pressed.connect(func() -> void: load_scenario(idx))
		scen_grid.add_child(b)
		scenario_btns.append(b)

	var sep1 := HSeparator.new()
	left_vbox.add_child(sep1)

	var act_title := Label.new()
	act_title.text = "Действия со сценарием:"
	act_title.add_theme_font_size_override("font_size", 12)
	act_title.add_theme_color_override("font_color", Color(0.85, 0.92, 1.0))
	left_vbox.add_child(act_title)

	action_box = VBoxContainer.new()
	action_box.add_theme_constant_override("separation", 4)
	left_vbox.add_child(action_box)

	var sep2 := HSeparator.new()
	left_vbox.add_child(sep2)

	var row1 := HBoxContainer.new()
	row1.add_theme_constant_override("separation", 4)
	left_vbox.add_child(row1)
	pause_btn = _make_small_btn(row1, "Пауза (P)", func() -> void:
		paused = not paused
		_update_buttons_text()
	)
	_make_small_btn(row1, "Шаг (N)", func() -> void:
		paused = true
		advance_ticks_sync(1)
		_update_buttons_text()
	)
	_make_small_btn(row1, "Сброс (R)", func() -> void:
		load_scenario(current_index)
	)

	var row2 := HBoxContainer.new()
	row2.add_theme_constant_override("separation", 4)
	left_vbox.add_child(row2)
	arrows_btn = _make_small_btn(row2, "Стрелки (G)", func() -> void:
		show_arrows = not show_arrows
		_update_arrows()
		_update_buttons_text()
	)
	demo_btn = _make_small_btn(row2, "Демо (F)", func() -> void:
		demo_mode = not demo_mode
		demo_timer = 0.0
		_update_buttons_text()
	)

	var row3 := HBoxContainer.new()
	row3.add_theme_constant_override("separation", 4)
	left_vbox.add_child(row3)
	var spd_lbl := Label.new()
	spd_lbl.text = "Скорость:"
	spd_lbl.add_theme_font_size_override("font_size", 11)
	row3.add_child(spd_lbl)
	for mult_v in [0.5, 1.0, 2.0, 4.0]:
		var m: float = mult_v
		_make_small_btn(row3, ("x%d" % int(m)) if m == floor(m) else "x0.5", func() -> void:
			speed_mult = m
		)

	action_label = Label.new()
	action_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	action_label.custom_minimum_size = Vector2(260, 0)
	action_label.add_theme_font_size_override("font_size", 11)
	action_label.add_theme_color_override("font_color", Color(1.0, 0.86, 0.35))
	left_vbox.add_child(action_label)

	# --- Right HUD metrics panel ---
	var right_panel := PanelContainer.new()
	right_panel.name = "RightHUD"
	right_panel.anchor_left = 1.0
	right_panel.anchor_right = 1.0
	right_panel.offset_left = -415.0
	right_panel.offset_right = -10.0
	right_panel.offset_top = 10.0
	right_panel.custom_minimum_size = Vector2(405, 0)
	var rstyle := StyleBoxFlat.new()
	rstyle.bg_color = Color(0.08, 0.11, 0.16, 0.86)
	rstyle.border_color = Color(0.25, 0.55, 0.8, 0.8)
	rstyle.set_border_width_all(1)
	rstyle.set_corner_radius_all(6)
	rstyle.content_margin_left = 10
	rstyle.content_margin_right = 10
	rstyle.content_margin_top = 8
	rstyle.content_margin_bottom = 8
	right_panel.add_theme_stylebox_override("panel", rstyle)
	ui_layer.add_child(right_panel)

	hud_label = Label.new()
	hud_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hud_label.custom_minimum_size = Vector2(385, 0)
	hud_label.add_theme_font_size_override("font_size", 11)
	hud_label.add_theme_color_override("font_color", Color(0.92, 0.96, 1.0))
	right_panel.add_child(hud_label)

	# Top center banner (scenario build / demo notices).
	top_banner = Label.new()
	top_banner.anchor_left = 0.5
	top_banner.anchor_right = 0.5
	top_banner.offset_left = -220.0
	top_banner.offset_right = 220.0
	top_banner.offset_top = 8.0
	top_banner.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	top_banner.add_theme_font_size_override("font_size", 14)
	top_banner.add_theme_color_override("font_color", Color(0.5, 0.95, 1.0))
	top_banner.text = ""
	ui_layer.add_child(top_banner)


func _make_small_btn(parent: Node, txt: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = txt
	b.custom_minimum_size = Vector2(72, 28)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.add_theme_font_size_override("font_size", 11)
	b.pressed.connect(cb)
	parent.add_child(b)
	return b


func _update_buttons_text() -> void:
	if pause_btn != null:
		pause_btn.text = "Пуск (P)" if paused else "Пауза (P)"
	if demo_btn != null:
		demo_btn.text = "Демо: ВКЛ (F)" if demo_mode else "Демо (F)"
	if arrows_btn != null:
		arrows_btn.text = "Стрелки: ВКЛ" if show_arrows else "Стрелки (G)"


func load_scenario(index: int) -> void:
	current_index = index
	paused = false
	sim_accum = 0.0
	demo_mode = false
	demo_timer = 0.0
	demo_cursor = 0
	tick_times.clear()
	var t0: int = Time.get_ticks_usec()
	ctx = Scenarios.create_scenario(index)
	var create_ms: float = float(Time.get_ticks_usec() - t0) * 0.001
	bound_grid = ctx["sim"].grid
	last_action_text = "Сценарий загружен за %.0f мс. Нажимайте кнопки действий или Демо." % create_ms

	# Rebuild rock mesh.
	rock_node.mesh = ctx["field"].build_rock_mesh()
	_clear_node_children(fx_root)
	_clear_node_children(label_root)
	_clear_node_children(bodies_container)
	body_meshes.clear()

	# Sync initial water and CA meshes.
	_rebuild_water_meshes()
	_sync_body_meshes()
	_rebuild_fx()
	_update_arrows()
	_update_buttons_text()

	# Scenario buttons highlight.
	for i in scenario_btns.size():
		var b: Button = scenario_btns[i]
		b.modulate = Color(0.65, 1.0, 0.75) if i == index else Color(1, 1, 1)

	# Rebuild action buttons.
	_clear_node_children(action_box)
	for item in Scenarios.scenario_actions(index):
		var aid: String = item["id"]
		var b := Button.new()
		b.text = item["label"]
		b.custom_minimum_size = Vector2(256, 28)
		b.add_theme_font_size_override("font_size", 11)
		b.pressed.connect(func() -> void: apply_scenario_action(aid))
		action_box.add_child(b)

	# Scenario 3D labels.
	if index == 1:
		_add_label3d("НАШ СОЛВЕР", Vector3(0.0, 10.0, -3.0), Color(0.05, 0.4, 1.0), 36)
		_add_label3d("ЭТАЛОН 3D CA", Vector3(36.0, 10.0, -3.0), Color(0.95, 0.5, 0.05), 36)
	elif index == 2:
		_add_label3d("Верхнее озеро (9 м)", Vector3(-5.0, 12.6, -1.0), Color(0.5, 0.95, 1.0), 36)
		
	set_camera_pose(ctx["camera_pos"], ctx["camera_target"], 86.0 if index == 1 else 0.0)
	_update_hud()


func _add_label3d(txt: String, pos: Vector3, col: Color, fsize: int) -> void:
	var l := Label3D.new()
	l.text = txt
	l.position = pos
	l.pixel_size = 0.024 if fsize > 30 else 0.014
	l.font_size = fsize
	l.modulate = col
	l.outline_size = 12
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.no_depth_test = false
	label_root.add_child(l)


func _clear_node_children(node: Node) -> void:
	for c in node.get_children():
		node.remove_child(c)
		c.queue_free()


func apply_scenario_action(action_id: String) -> void:
	if action_id == "large_bench_300" and not capture_mode:
		run_large_bench_async()
		return
	var msg: String = Scenarios.apply_action(ctx, action_id)
	last_action_text = msg
	if ctx["sim"].grid != bound_grid:
		bound_grid = ctx["sim"].grid
		rock_node.mesh = ctx["field"].build_rock_mesh()
		# Recreate CA reference unaffected by topology on left (CA lives on its own rock U-tube, unchanged in Scenario 1 unless rebuilt — Scenario 2 has CA in index 1 which only toggles plug in left rock; CA open_mask unaffected since gallery only in interval bridge! Keep CA reference as is.)
	_rebuild_water_meshes()
	_sync_body_meshes()
	_rebuild_fx()
	_update_arrows()
	_update_hud()
	if action_label != null:
		action_label.text = last_action_text


func run_large_bench_async() -> void:
	paused = true
	last_action_text = "Бенчмарк 300 тиков выполняется…"
	var times: Array = []
	for i in 300:
		ctx["sim"].step()
		times.append(float(ctx["sim"].last_tick_ms))
		if i % 5 == 0:
			_update_hud()
			await get_tree().process_frame
	times.sort()
	var mean: float = 0.0
	for t in times:
		mean += float(t)
	mean /= 300.0
	var p95: float = float(times[int(285)])
	ctx["meta"]["last_bench"] = {"mean_ms": mean, "p95_ms": p95, "max_ms": float(times[299])}
	last_action_text = "Бенчмарк: среднее %.2f мс/тик, p95 %.2f мс, баланс %d мл" % [mean, p95, ctx["sim"].balance_error_ml()]
	_update_buttons_text()
	_rebuild_water_meshes()
	_update_hud()


func advance_ticks_sync(n: int, with_floaters: bool = true, ca_passes: int = 2) -> void:
	var sim = ctx["sim"]
	for _i in n:
		sim.step()
		if ctx["ca"] != null:
			ctx["ca"].step(ca_passes)
		if with_floaters:
			ctx["floaters"].step(sim.tick_dt * 0.5)
			ctx["floaters"].step(sim.tick_dt * 0.5)
		tick_times.append(float(sim.last_tick_ms))
		if tick_times.size() > 120:
			tick_times.pop_front()
	visual_time += float(n) * float(sim.tick_dt)
	if sim.grid != bound_grid:
		bound_grid = sim.grid
		rock_node.mesh = ctx["field"].build_rock_mesh()
	_rebuild_water_meshes()
	_sync_body_meshes()
	_rebuild_fx()
	_update_arrows()
	_update_hud()


func set_camera_pose(pos: Vector3, target: Vector3, ortho_size: float = 0.0) -> void:
	camera.position = pos
	if ortho_size > 0.0:
		camera.projection = Camera3D.PROJECTION_ORTHOGONAL
		camera.size = ortho_size
	else:
		camera.projection = Camera3D.PROJECTION_PERSPECTIVE
	var dir_v: Vector3 = (target - pos).normalized()
	yaw = atan2(-dir_v.x, -dir_v.z)
	pitch = asin(clampf(dir_v.y, -0.99, 0.99))
	camera.look_at(target, Vector3.UP)
	var e: Vector3 = camera.rotation
	pitch = e.x
	yaw = e.y


func _process(delta: float) -> void:
	if manual_drive:
		return
	_handle_camera_input(delta)

	if ctx.is_empty():
		return

	if not paused:
		sim_accum += delta * speed_mult
		var tick_dt: float = float(ctx["sim"].tick_dt)
		var steps_done: int = 0
		var max_steps: int = 4 if ctx["ca"] == null else 1
		while sim_accum >= tick_dt and steps_done < max_steps:
			sim_accum -= tick_dt
			ctx["sim"].step()
			# On CA stand run CA at own pace (passes=2 per water tick) so side-by-side comparison advances.
			if ctx["ca"] != null:
				ctx["ca"].step(2)
			ctx["floaters"].step(tick_dt * 0.5)
			ctx["floaters"].step(tick_dt * 0.5)
			tick_times.append(float(ctx["sim"].last_tick_ms))
			if tick_times.size() > 120:
				tick_times.pop_front()
			steps_done += 1
		if sim_accum > tick_dt * 6.0:
			sim_accum = tick_dt * 2.0
		if ctx["sim"].grid != bound_grid:
			bound_grid = ctx["sim"].grid
			rock_node.mesh = ctx["field"].build_rock_mesh()
		visual_time += delta * speed_mult
		# Continuous interpolation of floaters every frame for smooth motion.
		_sync_body_transforms_only()

	mesh_timer += delta
	if mesh_timer >= 0.14 and not paused:
		mesh_timer = 0.0
		_rebuild_water_meshes()
		_sync_body_transforms_only()
		_rebuild_fx()
		_update_arrows()

	if demo_mode and not paused:
		demo_timer += delta
		if demo_timer >= 4.0:
			demo_timer = 0.0
			var seq: Array = Scenarios.demo_actions(current_index)
			if not seq.is_empty():
				var aid: String = seq[demo_cursor % seq.size()]
				demo_cursor += 1
				apply_scenario_action(aid)

	hud_timer += delta
	if hud_timer >= 0.2:
		hud_timer = 0.0
		_update_hud()


func _physics_process(_delta: float) -> void:
	if capture_mode:
		return


func _handle_camera_input(delta: float) -> void:
	if manual_drive:
		return
	mouse_look_active = Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT)
	if not mouse_look_active:
		var move := Vector3.ZERO
		var basis_cam: Basis = camera.global_transform.basis
		if Input.is_key_pressed(KEY_W):
			move -= basis_cam.z
		if Input.is_key_pressed(KEY_S):
			move += basis_cam.z
		if Input.is_key_pressed(KEY_D):
			move += basis_cam.x
		if Input.is_key_pressed(KEY_A):
			move -= basis_cam.x
		if Input.is_key_pressed(KEY_E):
			move.y += 1.0
		if Input.is_key_pressed(KEY_Q):
			move.y -= 1.0
		if move.length_squared() > 0.0:
			camera.position += move.normalized() * fly_speed * delta


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		var key: int = event.keycode
		if key >= KEY_1 and key <= KEY_6:
			load_scenario(key - KEY_1)
		elif key == KEY_P:
			paused = not paused
			_update_buttons_text()
		elif key == KEY_N:
			paused = true
			advance_ticks_sync(1)
			_update_buttons_text()
		elif key == KEY_R:
			load_scenario(current_index)
		elif key == KEY_G:
			show_arrows = not show_arrows
			_update_arrows()
			_update_buttons_text()
		elif key == KEY_F:
			demo_mode = not demo_mode
			demo_timer = 0.0
			_update_buttons_text()
	elif event is InputEventMouseMotion and mouse_look_active:
		var mm: InputEventMouseMotion = event
		yaw -= mm.relative.x * 0.004
		pitch = clampf(pitch - mm.relative.y * 0.004, -1.45, 1.45)
		camera.rotation = Vector3(pitch, yaw, 0.0)
	elif event is InputEventMouseButton:
		var mb: InputEventMouseButton = event
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			fly_speed = clampf(fly_speed * 1.18, 2.0, 220.0)
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			fly_speed = clampf(fly_speed / 1.18, 2.0, 220.0)


func _rebuild_water_meshes() -> void:
	if ctx.is_empty():
		return
	var t0: int = Time.get_ticks_usec()
	water_node.mesh = SurfaceMesh.build_water_mesh(ctx["sim"], visual_time)
	if ctx["ca"] != null:
		ca_water_node.visible = true
		ca_water_node.mesh = SurfaceMesh.build_ca_surface_mesh(ctx["ca"], visual_time)
	else:
		ca_water_node.visible = false
		ca_water_node.mesh = null
	last_water_rebuild_ms = float(Time.get_ticks_usec() - t0) * 0.001


func _sync_body_meshes() -> void:
	if ctx.is_empty():
		return
	var bodies: Array = ctx["floaters"].bodies
	# Rebuild body mesh pool if count changed (e.g. user added floaters).
	if body_meshes.size() != bodies.size():
		_clear_node_children(bodies_container)
		body_meshes.clear()
		for b in bodies:
			var body_obj = b
			var mi := MeshInstance3D.new()
			var bm := BoxMesh.new()
			bm.size = body_obj.half_size * 2.0
			mi.mesh = bm
			var m := StandardMaterial3D.new()
			m.albedo_color = body_obj.color
			m.roughness = 0.5
			mi.material_override = m
			mi.position = body_obj.pos
			bodies_container.add_child(mi)
			body_meshes.append(mi)
	_sync_body_transforms_only()


func _sync_body_transforms_only() -> void:
	if ctx.is_empty():
		return
	var bodies: Array = ctx["floaters"].bodies
	for i in mini(body_meshes.size(), bodies.size()):
		var mi: MeshInstance3D = body_meshes[i]
		mi.position = bodies[i].pos


func _rebuild_fx() -> void:
	if ctx.is_empty():
		return
	_clear_node_children(fx_root)
	var sim = ctx["sim"]

	# Source streams (translucent falling water columns from source position down to water/floor).
	for src in sim.sources:
		if not src["enabled"] or float(src["rate_m3s"]) <= 0.0:
			continue
		var pos: Vector3 = src["pos"]
		var surf_below: float = float(sim.surface_level_in_column(pos))
		if surf_below < -100.0 or surf_below > pos.y:
			surf_below = maxf(float(sim.grid.y_min), pos.y - 10.0)
		var h: float = maxf(0.5, pos.y - surf_below)
		var cm := CylinderMesh.new()
		var rad: float = 0.28 if float(src.get("spread_half", 0.0)) < 1.0 else 0.7
		cm.top_radius = rad
		cm.bottom_radius = rad * 0.85
		cm.height = h
		cm.radial_segments = 16
		var mi := MeshInstance3D.new()
		mi.mesh = cm
		mi.material_override = stream_mat
		mi.position = Vector3(pos.x, pos.y - h * 0.5, pos.z)
		fx_root.add_child(mi)

	# PipeLinks (siphons / pressure conduits) and PumpLinks rendered as colored pipes.
	for pipe in sim.pipes:
		var active_p: bool = pipe["enabled"] and pipe["primed"] and absf(float(pipe["last_q_m3s"])) > 0.01
		var col := Color(0.25, 0.85, 1.0, 0.75) if active_p else Color(0.55, 0.62, 0.68, 0.5)
		_add_tube_between(pipe["pos_from"], pipe["pos_to"], 0.38, col)

	for pump in sim.pumps:
		if not pump["enabled"]:
			continue
		var col := Color(1.0, 0.62, 0.15, 0.8)
		_add_tube_between(pump["pos_from"], pump["pos_to"], 0.3, col)
		# Direction arrow marker halfway along pump tube.
		var mid: Vector3 = (pump["pos_from"] + pump["pos_to"]) * 0.5
		_add_label3d_fx("Насос ↑ %.1f м³/с" % float(pump["rate_m3s"]), mid + Vector3(0, 1.2, 0), Color(1.0, 0.8, 0.3))

	# Enabled FlowZones faint colored volume outlines.
	for zone in sim.flow_zones:
		if not zone["enabled"]:
			continue
		var box: AABB = zone["box"]
		var bm := BoxMesh.new()
		bm.size = box.size
		var mi := MeshInstance3D.new()
		mi.mesh = bm
		var m := StandardMaterial3D.new()
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.albedo_color = Color(1.0, 0.85, 0.2, 0.075)
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
		mi.material_override = m
		mi.position = box.get_center()
		fx_root.add_child(mi)


func _add_label3d_fx(txt: String, pos: Vector3, col: Color) -> void:
	var l := Label3D.new()
	l.text = txt
	l.position = pos
	l.pixel_size = 0.014
	l.font_size = 28
	l.modulate = col
	l.outline_size = 10
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	fx_root.add_child(l)


func _add_tube_between(a: Vector3, b: Vector3, radius: float, col: Color) -> void:
	var d := b - a
	var length: float = d.length()
	if length < 0.2:
		return
	var cm := CylinderMesh.new()
	cm.top_radius = radius
	cm.bottom_radius = radius
	cm.height = length
	cm.radial_segments = 14
	var mi := MeshInstance3D.new()
	mi.mesh = cm
	var m := StandardMaterial3D.new()
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.albedo_color = col
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	mi.material_override = m
	mi.position = (a + b) * 0.5
	var y_axis: Vector3 = d.normalized()
	var ref: Vector3 = Vector3.FORWARD if absf(y_axis.dot(Vector3.FORWARD)) < 0.99 else Vector3.RIGHT
	var x_axis: Vector3 = y_axis.cross(ref).normalized()
	var z_axis: Vector3 = x_axis.cross(y_axis).normalized()
	mi.basis = Basis(x_axis, y_axis, z_axis)
	fx_root.add_child(mi)


func _update_arrows() -> void:
	if arrows_mesh == null:
		return
	arrows_mesh.clear_surfaces()
	arrows_mi.visible = show_arrows
	if not show_arrows or ctx.is_empty():
		return
	var sim = ctx["sim"]
	var verts := PackedVector3Array()
	for s in sim.slot_count():
		if int(sim.vol_ml[s]) <= 0:
			continue
		if (s % 3) != 0:
			continue
		var fv: Vector3 = sim.s_flow[s]
		var hvel := Vector3(fv.x, 0.0, fv.z)
		if hvel.length() < 0.35:
			continue
		if verts.size() >= 210:
			break
		var dir: Vector3 = hvel.normalized()
		var side := Vector3(-dir.z, 0.0, dir.x)
		var p: Vector3 = sim.grid.s_pos[s]
		p.y = float(sim.grid.level_from_vol_ml(s, int(sim.vol_ml[s]))) + 0.32
		var tip: Vector3 = p + dir * 1.05
		var left: Vector3 = p - dir * 0.55 + side * 0.5
		var right: Vector3 = p - dir * 0.55 - side * 0.5
		verts.append_array(PackedVector3Array([tip, left, right]))
	if verts.is_empty():
		return
	arrows_mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLES, arrow_mat)
	for v in verts:
		arrows_mesh.surface_add_vertex(v)
	arrows_mesh.surface_end()


func _update_hud() -> void:
	if hud_label == null or ctx.is_empty():
		return
	if action_label != null:
		action_label.text = last_action_text
	var sim = ctx["sim"]
	var lines := PackedStringArray()
	lines.append("══ " + str(ctx["title"]) + " ══")
	if demo_mode:
		lines.append("▶ РЕЖИМ ДЕМО активен (следующее действие каждые 4 с)")
	lines.append("")
	# Wrap description into readable paragraphs (Label autowrap handles wrapping).
	lines.append(str(ctx["description"]))
	lines.append("")
	for sl in Scenarios.scenario_status_lines(ctx):
		lines.append("- " + sl)
	lines.append("")
	var mean_ms := 0.0
	for t in tick_times:
		mean_ms += float(t)
	if tick_times.size() > 0:
		mean_ms /= float(tick_times.size())
	lines.append("ОБЪЁМ И БАЛАНС")
	lines.append("Вода в мире: %.2f м³ (%.1f л)" % [sim.ledger_total_m3(), sim.total_volume_ml() * 0.001])
	lines.append("Источники долили: %.2f м³ · Стоки слито: %.2f м³" % [float(sim.external_poured_ml) * 1e-6, float(sim.external_drained_ml) * 1e-6])
	lines.append("Ошибка баланса: %d мл  (должна быть 0)" % sim.balance_error_ml())
	lines.append("Перестройка сетки (выравнивание мл): %d мл" % sim.last_rebase_mismatch_ml)
	lines.append("")
	lines.append("ПРОИЗВОДИТЕЛЬНОСТЬ")
	lines.append("Шаг воды: последний %.2f мс, средний %.2f мс" % [float(sim.last_tick_ms), mean_ms])
	lines.append("Активных слотов: %d · мокрых: %d · спящих мокрых: %d" % [sim.active_list.size(), sim.count_wet_slots(), sim.count_sleeping_wet()])
	lines.append("Слотов-интервалов: %d · связей: %d · групп: %d" % [sim.slot_count(), sim.edge_count(), sim.last_group_count])
	if manual_drive:
		lines.append("Построение меша воды: %.1f мс · режим покадрового прогона (съёмка)" % last_water_rebuild_ms)
	else:
		lines.append("Построение меша воды: %.1f мс · FPS: %d" % [last_water_rebuild_ms, Engine.get_frames_per_second()])
	lines.append("Плывущих тел: %d · Скорость симуляции: x%.1f %s" % [ctx["floaters"].bodies.size(), speed_mult, "(ПАУЗА)" if paused else ""])
	lines.append("Камера: скорость %.0f м/с (колесо мыши)" % fly_speed)
	lines.append("")
	lines.append("УПРАВЛЕНИЕ: WASD/Q/E — камера, зажать ПКМ — поворот мышью, колесо — скорость камеры. Клавиши 1–6 — сценарии, P — пауза, N — шаг, R — сброс, G — стрелки, F — демо.")
	hud_label.text = "\n".join(lines)


# --- Programmatic screenshot capture support ---

func step_sim_only(n: int, ca_passes: int = 2) -> void:
	var sim = ctx["sim"]
	for _i in n:
		sim.step()
		if ctx["ca"] != null:
			ctx["ca"].step(ca_passes)
		ctx["floaters"].step(sim.tick_dt * 0.5)
		ctx["floaters"].step(sim.tick_dt * 0.5)
		tick_times.append(float(sim.last_tick_ms))
		if tick_times.size() > 120:
			tick_times.pop_front()
	visual_time += float(n) * float(sim.tick_dt)


func refresh_all() -> void:
	if sim_changed_grid():
		bound_grid = ctx["sim"].grid
		rock_node.mesh = ctx["field"].build_rock_mesh()
	_rebuild_water_meshes()
	_sync_body_meshes()
	_rebuild_fx()
	_update_arrows()
	_update_buttons_text()
	_update_hud()


func sim_changed_grid() -> bool:
	if ctx.is_empty():
		return false
	return ctx["sim"].grid != bound_grid

