extends Node3D
## Interactive testbed ("стенд") for surface-connected cave types generated on
## the Earth MVP relief and stored in the simulation's voxel field format
## (standard 1 m cut spheres in EarthField.cuts + 16 m EarthVoxelPages .v1 files).

const Catalog = preload("res://scripts/world/planetary/caves/cave_catalog.gd")
const CaveGen = preload("res://scripts/world/planetary/caves/cave_generator.gd")
const VolScript = preload("res://scripts/research/caves/cave_volume.gd")
const ViewScript = preload("res://scripts/research/caves/voxel_view.gd")
const DiscScript = preload("res://scripts/research/caves/surface_disc.gd")
const SchemScript = preload("res://scripts/research/caves/cave_schematic.gd")
const CaveFieldScript = preload("res://scripts/research/caves/cave_field.gd")
const ExplorerScript = preload("res://scripts/research/surface_cave/explorer.gd")
const DigScript = preload("res://scripts/world/earth/earth_excavation.gd")
const BiomeSelectorScript = preload("res://scripts/world/planetary/caves/cave_biome_selector.gd")
const BiomeMapViewScript = preload("res://scripts/research/caves/biome_map_view.gd")
const ElevScript = preload("res://scripts/research/earth_flight/elevation.gd")
const ReliefScript = preload("res://scripts/world/earth/earth_relief.gd")

const BIOME_PRESETS := [
	{"name": "Карст влажного леса (Альпы, карбонаты)", "lat": 46.5, "lon": 11.0, "types": ["karst_dendritic", "karst_labyrinth", "karst_shaft"], "lith": "limestone", "landform": "", "czone": ["temperate_humid", "equatorial_humid"]},
	{"name": "Лавовая трубка (базальтовый пояс)", "lat": 28.3, "lon": -16.6, "types": ["lava_tube"], "lith": "basalt", "landform": ""},
	{"name": "Эоловые гроты пустыни (песчаник)", "lat": 23.5, "lon": 46.0, "types": ["aeolian_alcove"], "lith": "sandstone", "landform": "", "czone": ["subtropical_dry", "arid_dry"]},
	{"name": "Морской грот в береговом склоне", "lat": 43.2, "lon": 6.0, "types": ["sea_cave"], "lith": "", "landform": "coast"},
	{"name": "Высокогорные тектонические трещины", "lat": 45.95, "lon": 7.8, "types": ["tectonic_fissure"], "lith": "", "landform": ["steep_rock", "mountain"]},
	{"name": "Суффозионные трубы (лёсс/тундра)", "lat": 63.0, "lon": 90.0, "types": ["suffosion_pipe"], "lith": "clay", "landform": ["plain", "hillslope"]},
	{"name": "Ледниковый мулен на ледниковом куполе", "lat": 72.0, "lon": -38.0, "types": ["glacier_moulin"], "lith": "", "landform": "glacier"},
]

const SUN_PLANET_DIR := Vector3(0.48, 0.76, 0.43)

var vol # CaveVolume
var view # VoxelView
var map # EarthVoxelMap
var surface_disc
var player: CharacterBody3D
var camera := Camera3D.new()
var headlamp := SpotLight3D.new()
var sun := DirectionalLight3D.new()
var sky_env := Environment.new()
var lights_root := Node3D.new()
var markers_root := Node3D.new()
var traces_root := Node3D.new()
var gallery_root := Node3D.new()

var current_cave := {}
var cave_type := "karst_dendritic"
var length_val := 130.0
var size_val := 6.5
var branch_val := 0.55
var seed_val := 2026
var surface_mode_idx := 0 # 0 drain, 1 rock, 2 base
var surface_seed := 20260726
var site_idx := 1
var site_ox := -460.0
var site_oz := -520.0
var site_heading := 0.65
var site_counter := 0

var cam_mode := "orbit" # orbit | fly | walk
var orbit_target := Vector3.ZERO
var orbit_azim := 0.75
var orbit_elev := 0.58
var orbit_dist := 190.0
var fly_speed := 26.0
var cut_mode := 1 # 0 off, 1 vertical longitudinal, 2 horizontal slice
var cut_offset := 0.0
var cut_slider_min := -100.0
var cut_slider_max := 100.0
var lights_on := true
var markers_on := true
var traces_on := false

var gallery_mode := false
var gallery_plots := [] # Array of {vol, view, cave, idx, label_node, ready}
var gallery_pending: Array = []
var gallery_timer := 0.0
var focused_gallery_idx := 0
var gallery_base := Vector2(520.0, 620.0)
var gallery_spacing := 225.0
var gallery_row_step := 230.0

const GALLERY_SHORT := ["Древовид.", "Лабиринт", "Шахта", "Лава", "Морская", "Трещины", "Валуны", "Эоловая", "Ледник", "Суффозия"]

# UI refs
var left_panel := PanelContainer.new()
var single_box := VBoxContainer.new()
var gallery_box := VBoxContainer.new()
var type_option := OptionButton.new()
var surface_option := OptionButton.new()
var site_option := OptionButton.new()
var schematic_mode_opt := OptionButton.new()
var len_slider := HSlider.new()
var size_slider := HSlider.new()
var branch_slider := HSlider.new()
var cut_slider := HSlider.new()
var cut_mode_label := Label.new()
var len_val_lbl := Label.new()
var size_val_lbl := Label.new()
var branch_val_lbl := Label.new()
var len_meaning_lbl := Label.new()
var size_meaning_lbl := Label.new()
var seed_spin := SpinBox.new()
var surf_seed_spin := SpinBox.new()
var origin_lbl := Label.new()
var shape_lbl := Label.new()
var examples_lbl := Label.new()
var group_lbl := Label.new()
var stats_lbl := Label.new()
var banner_lbl := Label.new()
var help_lbl := Label.new()
var schematic: Control
var gen_btn := Button.new()
var gallery_btn := Button.new()
var lights_btn := Button.new()
var markers_btn := Button.new()
var traces_btn := Button.new()
var schematic_btn := Button.new()

var status_text := ""
var busy_mesh := false
var mesh_progress_serial := 0
var studio_done_serial := 0
var _studio_serial := 0
var _grid_cache_key := ""
var _grid_rect_cached := Rect2()
var _grid_center_xz := Vector2.ZERO
var _grid_half := 0.0
var _seed_timer := Timer.new()
var _dig_serial := 100
var _orbit_drag := false
var _pan_drag := false
var _fly_look_drag := false

# Self-test / auto tour hooks
var _tour_dir := ""
var _quick_dir := ""
var _gshots_dir := ""
var _biome_tour_dir := ""
var biome_selector = null
var biome_preset_opt: OptionButton = null
var biome_map_overlay: ColorRect = null
var biome_map_view: Control = null
var _biome_map_job := {}
var _last_biome_info := {}
var _has_biome_info := false
var _biome_active_preset_idx := -1
var _run_self_test_flag := false
var _initial_done := false
var last_self_test := {}


func _ready() -> void:
	name = "CaveLab"
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_setup_environment()
	_setup_studio()
	_setup_player()
	_build_ui()

	_seed_timer.one_shot = true
	_seed_timer.wait_time = 0.30
	_seed_timer.timeout.connect(func(): request_generate())
	add_child(_seed_timer)

	# Parse command-line args (both after `--` and direct user flags).
	var parsed_args := OS.get_cmdline_user_args().duplicate()
	for a in OS.get_cmdline_args():
		if (a == "--self-test" or a.begins_with("--auto-tour=") or a.begins_with("--quick-shots=") or a.begins_with("--gallery-shots=") or a.begins_with("--biome-tour=")) and not parsed_args.has(a):
			parsed_args.append(a)
	for arg in parsed_args:
		if arg.begins_with("--auto-tour="):
			_tour_dir = arg.get_slice("=", 1)
		elif arg.begins_with("--biome-tour="):
			_biome_tour_dir = arg.get_slice("=", 1)
		elif arg.begins_with("--quick-shots="):
			_quick_dir = arg.get_slice("=", 1)
		elif arg.begins_with("--gallery-shots="):
			_gshots_dir = arg.get_slice("=", 1)
		elif arg == "--self-test":
			_run_self_test_flag = true
		elif arg.begins_with("--type="):
			var tid := arg.get_slice("=", 1)
			if Catalog.TYPES.has(tid):
				cave_type = tid
		elif arg.begins_with("--seed="):
			seed_val = int(arg.get_slice("=", 1))
		elif arg.begins_with("--length="):
			length_val = float(arg.get_slice("=", 1))
		elif arg.begins_with("--size="):
			size_val = float(arg.get_slice("=", 1))
		elif arg.begins_with("--cut="):
			cut_mode = int(arg.get_slice("=", 1))

	_sync_ui_from_params(true)
	request_generate()
	_initial_done = true

	if _tour_dir != "" or _quick_dir != "" or _gshots_dir != "" or _biome_tour_dir != "" or _run_self_test_flag:
		# Hard watchdog: never leave a hung automated process running.
		get_tree().create_timer(900.0).timeout.connect(func():
			print("CAVE_AUTOMATION_WATCHDOG_TIMEOUT")
			OS.kill(OS.get_process_id()))
	if _tour_dir != "":
		call_deferred("_run_auto_tour", _tour_dir)
	elif _quick_dir != "":
		call_deferred("_run_quick_shots", _quick_dir)
	elif _gshots_dir != "":
		call_deferred("_run_gallery_shots", _gshots_dir)
	elif _biome_tour_dir != "":
		call_deferred("_run_biome_tour", _biome_tour_dir)
	elif _run_self_test_flag:
		call_deferred("_run_self_test")


func _setup_environment() -> void:
	var world_env := WorldEnvironment.new()
	sky_env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.20, 0.42, 0.72)
	sky_mat.sky_horizon_color = Color(0.72, 0.82, 0.92)
	sky_mat.ground_bottom_color = Color(0.20, 0.19, 0.16)
	sky_mat.ground_horizon_color = Color(0.65, 0.68, 0.70)
	sky.sky_material = sky_mat
	sky_env.sky = sky
	sky_env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	sky_env.ambient_light_color = Color(0.88, 0.88, 0.85)
	sky_env.ambient_light_energy = 0.45
	sky_env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	sky_env.fog_enabled = true
	sky_env.fog_light_color = Color(0.70, 0.78, 0.88)
	sky_env.fog_density = 0.00035
	sky_env.fog_sky_affect = 0.0
	world_env.environment = sky_env
	add_child(world_env)

	sun.name = "Sun"
	sun.light_color = Color(1.0, 0.95, 0.87)
	sun.light_energy = 1.45
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 260.0
	sun.shadow_bias = 0.04
	sun.shadow_normal_bias = 1.2
	add_child(sun)
	_set_sun_direction()

	camera.name = "StandCamera"
	camera.near = 0.08
	camera.far = 60000.0
	camera.fov = 68.0
	camera.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	camera.current = true
	add_child(camera)
	headlamp.name = "Headlamp"
	headlamp.light_color = Color(1.0, 0.95, 0.86)
	headlamp.light_energy = 3.4
	headlamp.spot_range = 34.0
	headlamp.spot_angle = 40.0
	headlamp.spot_attenuation = 1.25
	headlamp.position = Vector3(0.12, -0.12, 0.0)
	camera.add_child(headlamp)

	# Lights pool for interior illumination.
	for i in range(24):
		var omni := OmniLight3D.new()
		omni.light_color = Color(1.0, 0.84, 0.62)
		omni.light_energy = 3.0
		omni.omni_range = 24.0
		omni.omni_attenuation = 1.15
		omni.shadow_enabled = false
		lights_root.add_child(omni)
	lights_root.name = "CaveLights"
	add_child(lights_root)
	markers_root.name = "EntranceMarkers"
	add_child(markers_root)
	traces_root.name = "PassageTraces"
	add_child(traces_root)
	gallery_root.name = "GalleryRoot"
	add_child(gallery_root)


func _set_sun_direction() -> void:
	var dir_field: Vector3 = (map.anchor * SUN_PLANET_DIR.normalized()) if map != null else Vector3(0.4, 0.8, 0.4)
	sun.global_basis = Basis.looking_at((-dir_field).normalized(), Vector3.UP)


func _setup_studio() -> void:
	vol = VolScript.new()
	map = vol.map
	surface_disc = DiscScript.new()
	surface_disc.name = "SurfaceDisc"
	surface_disc.setup_surface(map._dem)
	add_child(surface_disc)

	view = ViewScript.new()
	view.name = "StudioView"
	add_child(view)
	vol.mesh_ready.connect(_on_studio_mesh_ready)
	vol.rebuilt.connect(_on_studio_incremental)


func _setup_player() -> void:
	player = ExplorerScript.new()
	player.name = "StandExplorer"
	player.visible = false
	add_child(player)


# ---------------------------------------------------------------------------
# UI
# ---------------------------------------------------------------------------
func _make_label(text: String, font_size := 13, col := Color(0.90, 0.93, 0.97), wrap := true) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", font_size)
	l.add_theme_color_override("font_color", col)
	if wrap:
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.mouse_filter = Control.MOUSE_FILTER_PASS
	return l


func _make_button(text: String, cb: Callable, min_w := 0.0) -> Button:
	var b := Button.new()
	b.text = text
	b.add_theme_font_size_override("font_size", 12)
	b.focus_mode = Control.FOCUS_NONE
	if min_w > 0.0:
		b.custom_minimum_size.x = min_w
	b.pressed.connect(cb)
	return b


func _slider_row(parent: Control, title: String, min_v: float, max_v: float, step_v: float, initial: float, val_lbl: Label) -> HSlider:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 6)
	var t := _make_label(title, 12, Color(0.88, 0.90, 0.94), false)
	t.custom_minimum_size.x = 108
	h.add_child(t)
	var s := HSlider.new()
	s.min_value = min_v
	s.max_value = max_v
	s.step = step_v
	s.value = initial
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s.custom_minimum_size.y = 20
	s.focus_mode = Control.FOCUS_NONE
	h.add_child(s)
	val_lbl.add_theme_font_size_override("font_size", 12)
	val_lbl.custom_minimum_size.x = 52
	val_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	h.add_child(val_lbl)
	parent.add_child(h)
	return s


func _build_ui() -> void:
	var canvas := CanvasLayer.new()
	canvas.name = "UILayer"
	add_child(canvas)

	# Left control panel.
	left_panel.anchor_left = 0.0
	left_panel.anchor_top = 0.0
	left_panel.anchor_right = 0.0
	left_panel.anchor_bottom = 1.0
	left_panel.offset_left = 10
	left_panel.offset_top = 10
	left_panel.offset_right = 406
	left_panel.offset_bottom = -10
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.08, 0.10, 0.14, 0.88)
	sb.border_color = Color(0.25, 0.36, 0.45, 0.8)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(6)
	sb.content_margin_left = 10
	sb.content_margin_right = 10
	sb.content_margin_top = 8
	sb.content_margin_bottom = 8
	left_panel.add_theme_stylebox_override("panel", sb)
	canvas.add_child(left_panel)

	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	left_panel.add_child(scroll)
	var root_vbox := VBoxContainer.new()
	root_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root_vbox.add_theme_constant_override("separation", 5)
	scroll.add_child(root_vbox)

	root_vbox.add_child(_make_label("ПЕЩЕРЫ НА ПОВЕРХНОСТИ · СТЕНД R1", 15, Color(0.55, 0.95, 0.86), false))
	root_vbox.add_child(_make_label("Воксели симуляции: сферы R=1 м → EarthField + SurfaceNet, страницы 16 м (.v1)", 11, Color(0.68, 0.76, 0.85)))

	root_vbox.add_child(single_box)
	root_vbox.add_child(gallery_box)
	gallery_box.visible = false

	# --- Single cave studio controls ---
	single_box.add_theme_constant_override("separation", 4)
	single_box.add_child(_make_label("Тип пещеры (клавиши 1–9, 0 или Tab):", 12, Color(0.8, 0.86, 0.92), false))
	for id in Catalog.IDS:
		type_option.add_item(Catalog.get_type(id).title)
	type_option.focus_mode = Control.FOCUS_NONE
	type_option.item_selected.connect(func(idx: int): _select_type_index(idx))
	single_box.add_child(type_option)
	single_box.add_child(_make_label("Пещера по биому и региону планеты:", 11, Color(0.55, 0.90, 0.80), false))
	var biome_row := HBoxContainer.new()
	biome_preset_opt = OptionButton.new()
	biome_preset_opt.focus_mode = Control.FOCUS_NONE
	biome_preset_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for bp: Dictionary in BIOME_PRESETS:
		biome_preset_opt.add_item(String(bp.name))
	biome_preset_opt.add_theme_font_size_override("font_size", 10)
	biome_row.add_child(biome_preset_opt)
	biome_row.add_child(_make_button("По биому", func(): _generate_biome_preset_cave(biome_preset_opt.selected)))
	single_box.add_child(biome_row)
	group_lbl = _make_label("", 11, Color(0.62, 0.86, 0.90))
	single_box.add_child(group_lbl)

	origin_lbl = _make_label("", 11, Color(0.84, 0.86, 0.90))
	single_box.add_child(origin_lbl)
	shape_lbl = _make_label("", 11, Color(0.74, 0.80, 0.86))
	single_box.add_child(shape_lbl)
	examples_lbl = _make_label("", 10, Color(0.62, 0.68, 0.76))
	single_box.add_child(examples_lbl)

	var spec := Catalog.get_type(cave_type)
	len_val_lbl.text = "%d м" % int(length_val)
	len_slider = _slider_row(single_box, "Длина", spec.len_min, spec.len_max, 1.0, length_val, len_val_lbl)
	len_slider.drag_ended.connect(func(changed: bool):
		if changed:
			length_val = len_slider.value
			len_val_lbl.text = "%d м" % int(length_val)
			request_generate())
	len_slider.value_changed.connect(func(v: float): len_val_lbl.text = "%d м" % int(v))
	len_meaning_lbl = _make_label("", 10, Color(0.62, 0.70, 0.78))
	single_box.add_child(len_meaning_lbl)

	size_val_lbl.text = "%.1f м" % size_val
	size_slider = _slider_row(single_box, "Размер", spec.size_min, spec.size_max, 0.5, size_val, size_val_lbl)
	size_slider.drag_ended.connect(func(changed: bool):
		if changed:
			size_val = size_slider.value
			size_val_lbl.text = "%.1f м" % size_val
			request_generate())
	size_slider.value_changed.connect(func(v: float): size_val_lbl.text = "%.1f м" % v)
	size_meaning_lbl = _make_label("", 10, Color(0.62, 0.70, 0.78))
	single_box.add_child(size_meaning_lbl)

	branch_val_lbl.text = "%d%%" % int(branch_val * 100.0)
	branch_slider = _slider_row(single_box, "Разветвлён.", 0.0, 100.0, 5.0, branch_val * 100.0, branch_val_lbl)
	branch_slider.drag_ended.connect(func(changed: bool):
		if changed:
			branch_val = branch_slider.value / 100.0
			branch_val_lbl.text = "%d%%" % int(branch_slider.value)
			request_generate())
	branch_slider.value_changed.connect(func(v: float): branch_val_lbl.text = "%d%%" % int(v))

	# Seed row.
	var seed_row := HBoxContainer.new()
	seed_row.add_child(_make_label("Сид пещеры", 12, Color(0.88, 0.9, 0.94), false))
	seed_spin.min_value = 0
	seed_spin.max_value = 9999999
	seed_spin.value = seed_val
	seed_spin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	seed_spin.value_changed.connect(func(v: float):
		seed_val = int(v)
		_seed_timer.start())
	seed_row.add_child(seed_spin)
	seed_row.add_child(_make_button("Сид+1 (F4)", func(): next_seed()))
	single_box.add_child(seed_row)

	single_box.add_child(HSeparator.new())
	single_box.add_child(_make_label("Рельеф поверхности (генерация Earth):", 12, Color(0.8, 0.86, 0.92), false))
	surface_option.add_item("Скалы и сток (drain)")
	surface_option.add_item("Скалы (rock)")
	surface_option.add_item("Карта высот (base 0)")
	surface_option.focus_mode = Control.FOCUS_NONE
	surface_option.item_selected.connect(func(idx: int):
		surface_mode_idx = idx
		_grid_cache_key = ""
		request_generate())
	single_box.add_child(surface_option)
	var ss_row := HBoxContainer.new()
	ss_row.add_child(_make_label("Сид рельефа", 12, Color(0.88, 0.9, 0.94), false))
	surf_seed_spin.min_value = 1
	surf_seed_spin.max_value = 2147483647
	surf_seed_spin.value = surface_seed
	surf_seed_spin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	surf_seed_spin.value_changed.connect(func(v: float):
		surface_seed = int(v)
		_grid_cache_key = ""
		_seed_timer.start())
	ss_row.add_child(surf_seed_spin)
	single_box.add_child(ss_row)

	site_option.add_item("Окрестности старта (ровная поляна)")
	site_option.add_item("Холмы и балки (вне площадки)")
	site_option.add_item("Альпийский склон (DEM Альп)")
	site_option.add_item("Место с карты биомов (координаты)")
	site_option.focus_mode = Control.FOCUS_NONE
	site_option.item_selected.connect(func(idx: int):
		site_idx = idx
		_apply_site_preset()
		_grid_cache_key = ""
		request_generate())
	single_box.add_child(site_option)
	single_box.add_child(_make_button("Другое место / новый азимут", func():
		site_counter += 1
		var a := float(site_counter) * 2.39996
		var r := 380.0 + float(site_counter % 5) * 120.0
		site_ox = 30.0 + cos(a) * r
		site_oz = 70.0 + sin(a) * r
		site_heading = fposmod(site_heading + 0.83, TAU)
		_grid_cache_key = ""
		request_generate()))

	gen_btn = _make_button("СГЕНЕРИРОВАТЬ (применить параметры)", func(): request_generate())
	gen_btn.custom_minimum_size.y = 30
	single_box.add_child(gen_btn)
	single_box.add_child(_make_button("Сбросить копание (восстановить пещеру)", func():
		if gallery_mode:
			leave_gallery()
		request_generate()))

	# Cutaway controls.
	single_box.add_child(HSeparator.new())
	single_box.add_child(_make_button("Режим разреза: переключить (V)", func(): cycle_cutaway()))
	cut_mode_label = _make_label("", 11, Color(0.55, 0.95, 0.86), false)
	single_box.add_child(cut_mode_label)
	var cut_sbox := VBoxContainer.new()
	single_box.add_child(cut_sbox)
	var cut_val_lbl := Label.new()
	cut_slider = _slider_row(cut_sbox, "Срез (смещ.)", -80.0, 80.0, 0.5, 0.0, cut_val_lbl)
	cut_slider.drag_ended.connect(func(_ch: bool):
		cut_offset = cut_slider.value
		view.invalidate_cap()
		apply_cutaway_visuals())
	cut_slider.value_changed.connect(func(v: float):
		cut_offset = v
		if cut_mode != 0 and not gallery_mode and view != null:
			# Live clip movement while dragging; cap texture rebakes on release.
			view.update_clip_plane_uniforms(_compute_cut_plane_for(current_cave, current_cave.focus_center))
		if cut_mode_label != null:
			var names := {0: "Разрез выключен", 1: "Вертикальный срез", 2: "Горизонтальный срез"}
			cut_mode_label.text = str(names.get(cut_mode, "")) + " (смещение %.1f м)" % v)

	# Bookmark / camera buttons grid.
	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", 4)
	grid.add_theme_constant_override("v_separation", 4)
	single_box.add_child(_make_label("Камера и просмотр:", 12, Color(0.8, 0.86, 0.92), false))
	single_box.add_child(grid)
	grid.add_child(_make_button("Обзор 3/4", func(): view_overview(true)))
	grid.add_child(_make_button("У входа", func(): view_entrance(false)))
	grid.add_child(_make_button("Вход пешком", func(): walk_at_entrance()))
	grid.add_child(_make_button("В зале (полёт)", func(): view_inside_hall()))
	grid.add_child(_make_button("Сверху (план)", func(): view_top_plan()))
	grid.add_child(_make_button("Разрез авто", func(): auto_cutaway()))

	lights_btn = _make_button("Свет в пещерах: ВКЛ", func(): toggle_lights())
	markers_btn = _make_button("Маркеры входов: ВКЛ", func(): toggle_markers())
	traces_btn = _make_button("Оси ходов: ВЫКЛ", func(): toggle_traces())
	single_box.add_child(lights_btn)
	single_box.add_child(markers_btn)
	single_box.add_child(traces_btn)
	single_box.add_child(_make_button("Копать лучом из камеры (E / ЛКМ)", func(): dig_from_camera()))

	gallery_btn = _make_button("ГАЛЕРЕЯ: ВСЕ 10 ТИПОВ РЯДОМ (G)", func(): enter_gallery())
	gallery_btn.custom_minimum_size.y = 32
	single_box.add_child(gallery_btn)

	# Schematic box.
	single_box.add_child(HSeparator.new())
	var sch_row := HBoxContainer.new()
	sch_row.add_child(_make_label("Схема ходов:", 12, Color(0.8, 0.86, 0.92), false))
	schematic_btn = _make_button("Профиль / План", func():
		schematic.mode = "profile" if schematic.mode == "plan" else "plan"
		schematic.queue_redraw())
	sch_row.add_child(schematic_btn)
	single_box.add_child(sch_row)
	schematic = SchemScript.new()
	schematic.custom_minimum_size = Vector2(340, 175)
	schematic.mode = "profile"
	single_box.add_child(schematic)

	# --- Gallery side panel box ---
	gallery_box.add_theme_constant_override("separation", 6)
	gallery_box.add_child(_make_label("ГАЛЕРЕЯ ТИПОВ ПЕЩЕР", 14, Color(0.55, 0.95, 0.86), false))
	gallery_box.add_child(_make_label("Все 10 типов сгенерированы рядом на одном реальном рельефе. Нажмите номер (1–9, 0) для фокуса камеры, Enter — открыть выбранный тип в студии.", 11, Color(0.8, 0.85, 0.9)))
	gallery_box.add_child(_make_button("Общий план всех 10 типов", func(): _gallery_frame_all()))
	gallery_box.add_child(_make_button("Выйти из галереи в студию (G)", func(): leave_gallery()))
	var g_list := VBoxContainer.new()
	g_list.name = "GalleryTypeList"
	gallery_box.add_child(g_list)
	gallery_box.add_child(_make_label("Разрезы галереи: клавиша V переключает режим, кнопки ниже сразу ставят тип среза.", 11, Color(0.7, 0.78, 0.85)))
	gallery_box.add_child(_make_button("Вертикальные срезы типов", func():
		cut_mode = 1
		cut_offset = 0.0
		for plot in gallery_plots:
			plot.view.invalidate_cap()
		apply_cutaway_visuals()))
	gallery_box.add_child(_make_button("Горизонтальные срезы (план)", func():
		cut_mode = 2
		cut_offset = 0.0
		for plot in gallery_plots:
			plot.view.invalidate_cap()
		apply_cutaway_visuals()))
	var g_off_lbl := _make_label("Сдвиг среза: 0 м", 11, Color(0.8, 0.86, 0.92), false)
	gallery_box.add_child(g_off_lbl)
	var g_off_slider := HSlider.new()
	g_off_slider.min_value = -30.0
	g_off_slider.max_value = 30.0
	g_off_slider.step = 1.0
	g_off_slider.focus_mode = Control.FOCUS_NONE
	g_off_slider.value_changed.connect(func(v: float):
		cut_offset = v
		g_off_lbl.text = "Сдвиг среза: %.0f м" % v)
	g_off_slider.drag_ended.connect(func(_c: bool):
		for plot in gallery_plots:
			plot.view.invalidate_cap()
		apply_cutaway_visuals())
	gallery_box.add_child(g_off_slider)

	# Right-top stats panel.
	var stat_panel := PanelContainer.new()
	stat_panel.anchor_left = 1.0
	stat_panel.anchor_right = 1.0
	stat_panel.anchor_top = 0.0
	stat_panel.anchor_bottom = 0.0
	stat_panel.offset_left = -392
	stat_panel.offset_right = -10
	stat_panel.offset_top = 10
	stat_panel.offset_bottom = 270
	stat_panel.add_theme_stylebox_override("panel", sb)
	canvas.add_child(stat_panel)
	stats_lbl = _make_label("", 11, Color(0.88, 0.94, 0.96))
	stats_lbl.autowrap_mode = TextServer.AUTOWRAP_OFF
	stat_panel.add_child(stats_lbl)

	# Banner status top-center-left (right of left panel).
	banner_lbl = _make_label("", 14, Color(0.95, 0.98, 1.0), false)
	banner_lbl.position = Vector2(418, 12)
	banner_lbl.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9))
	banner_lbl.add_theme_constant_override("outline_size", 6)
	canvas.add_child(banner_lbl)

	# Bottom hint bar.
	help_lbl = _make_label("", 11, Color(0.90, 0.94, 0.98), false)
	help_lbl.anchor_top = 1.0
	help_lbl.anchor_bottom = 1.0
	help_lbl.offset_left = 418
	help_lbl.offset_top = -58
	help_lbl.offset_bottom = -8
	help_lbl.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.95))
	help_lbl.add_theme_constant_override("outline_size", 6)
	canvas.add_child(help_lbl)

	# Always-visible quick action bar below banner (right of left panel).
	var quick_bar := HBoxContainer.new()
	quick_bar.position = Vector2(418, 42)
	quick_bar.add_theme_constant_override("separation", 5)
	var qb_items := [
		["Обзор", func(): view_overview(true)],
		["У входа", func(): view_entrance(false)],
		["Пешком у входа", func(): walk_at_entrance()],
		["В зале", func(): view_inside_hall()],
		["Сверху", func(): view_top_plan()],
		["Разрез (V)", func(): cycle_cutaway()],
		["Авто-срез", func(): auto_cutaway()],
		["Свет", func(): toggle_lights()],
		["Все типы (G)", func(): if gallery_mode: leave_gallery() else: enter_gallery()],
		["Карта биомов", func(): toggle_biome_map()],
	]
	for item in qb_items:
		var b := _make_button(item[0], item[1])
		quick_bar.add_child(b)
	canvas.add_child(quick_bar)

	# Planet biome & cave-regime map overlay (hidden by default).
	biome_map_overlay = ColorRect.new()
	biome_map_overlay.color = Color(0.06, 0.08, 0.11, 1.0)
	biome_map_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	biome_map_overlay.visible = false
	biome_map_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	canvas.add_child(biome_map_overlay)
	biome_map_view = BiomeMapViewScript.new()
	biome_map_view.set_anchors_preset(Control.PRESET_FULL_RECT)
	biome_map_overlay.add_child(biome_map_view)
	biome_map_view.site_picked.connect(func(_lat: float, _lon: float): _refresh_biome_map_status())
	biome_map_view.site_generate_requested.connect(func(): _generate_biome_at_map_point())
	var map_btns := VBoxContainer.new()
	map_btns.anchor_left = 1.0
	map_btns.anchor_right = 1.0
	map_btns.offset_left = -340.0
	map_btns.offset_right = -22.0
	map_btns.offset_top = 376.0
	map_btns.offset_bottom = 520.0
	map_btns.add_theme_constant_override("separation", 8)
	map_btns.add_child(_make_button("Переключить: Биомы / Типы пещер", func():
		biome_map_view.mode_biomes = not bool(biome_map_view.mode_biomes)
		biome_map_view.queue_redraw()))
	map_btns.add_child(_make_button("Пещера в точке (по биому места)", func(): _generate_biome_at_map_point()))
	map_btns.add_child(_make_button("Закрыть карту (Esc)", func(): close_biome_map()))
	biome_map_overlay.add_child(map_btns)

	_populate_gallery_type_list()


func _populate_gallery_type_list() -> void:
	for child in gallery_box.get_children():
		if child is VBoxContainer and child.name == "GalleryTypeList":
			var vb: VBoxContainer = child
			for c in vb.get_children():
				c.queue_free()
			for i in range(Catalog.IDS.size()):
				var idx := i
				vb.add_child(_make_button("%d. %s" % [i + 1 if i < 9 else 0, Catalog.TYPES[Catalog.IDS[i]].title], func(): open_gallery_in_studio(idx)))


# ---------------------------------------------------------------------------
# Parameters and generation
# ---------------------------------------------------------------------------
func surface_key() -> String:
	match surface_mode_idx:
		2:
			return "base 0"
		1:
			return "rock %d" % surface_seed
		_:
			return "drain %d" % surface_seed


func _apply_site_preset() -> void:
	match site_idx:
		0:
			site_ox = 30.0
			site_oz = 70.0
			site_heading = 0.42
		1:
			# Deterministic scenic hill site outside the graded pad: strong local relief
			# without vertical cliff walls, giving real roof cover and slope mouths.
			var m = vol.map
			var best_score: float = -1e9
			var best_o := Vector2(-420.0, -440.0)
			var best_h: float = 0.0
			for ring_r: float in [360.0, 480.0, 620.0]:
				for k in range(16):
					var a: float = TAU * float(k) / 16.0
					var ox: float = cos(a) * ring_r
					var oz: float = sin(a) * ring_r
					var h0: float = CaveFieldScript.surface_elevation_at(m, ox, oz)
					var h1: float = CaveFieldScript.surface_elevation_at(m, ox + 70.0, oz)
					var h2: float = CaveFieldScript.surface_elevation_at(m, ox - 70.0, oz)
					var h3: float = CaveFieldScript.surface_elevation_at(m, ox, oz + 70.0)
					var h4: float = CaveFieldScript.surface_elevation_at(m, ox, oz - 70.0)
					var lo_h: float = minf(minf(h0, h1), minf(minf(h2, h3), h4))
					var hi_h: float = maxf(maxf(h0, h1), maxf(maxf(h2, h3), h4))
					var relief := hi_h - lo_h
					if relief < 8.0 or relief > 55.0:
						continue
					var score: float = -absf(relief - 24.0) - ring_r * 0.004
					if score > best_score:
						best_score = score
						best_o = Vector2(ox, oz)
						var gx := (h1 - h2) * 0.5
						var gz := (h3 - h4) * 0.5
						# Point main cave axis into uphill slope (downhill mouths open naturally).
						best_h = atan2(gz, gx) if Vector2(gx, gz).length() > 0.01 else a
			site_ox = best_o.x
			site_oz = best_o.y
			site_heading = best_h
		2:
			# Alps patch coordinate conversion (lat, lon -> tangent metres).
			var m := Vector2(map.geographic(46.575, 7.915).x, map.geographic(46.575, 7.915).y)
			site_ox = m.x
			site_oz = m.y
			site_heading = 0.9
		3:
			# Coordinates supplied by biome map / biome planner: keep site_ox, site_oz, site_heading.
			pass


func _sync_ui_from_params(full_ranges: bool) -> void:
	if full_ranges:
		type_option.select(Catalog.index_of(cave_type))
		surface_option.select(surface_mode_idx)
		site_option.select(site_idx)
		_apply_site_preset()
		var spec: Dictionary = Catalog.get_type(cave_type)
		length_val = spec.len_def
		size_val = spec.size_def
		branch_val = float(spec.branch_def)
	branch_ranges()


func branch_ranges() -> void:
	var spec: Dictionary = Catalog.get_type(cave_type)
	len_slider.min_value = spec.len_min
	len_slider.max_value = spec.len_max
	length_val = clampf(length_val, float(spec.len_min), float(spec.len_max))
	len_slider.set_value_no_signal(length_val)
	len_val_lbl.text = "%d м" % int(length_val)
	size_slider.min_value = spec.size_min
	size_slider.max_value = spec.size_max
	size_val = clampf(size_val, float(spec.size_min), float(spec.size_max))
	size_slider.set_value_no_signal(size_val)
	size_val_lbl.text = "%.1f м" % size_val
	branch_slider.set_value_no_signal(branch_val * 100.0)
	branch_val_lbl.text = "%d%%" % int(branch_val * 100.0)
	seed_spin.set_value_no_signal(seed_val)
	surf_seed_spin.set_value_no_signal(surface_seed)
	surface_option.select(surface_mode_idx)
	type_option.select(Catalog.index_of(cave_type))
	site_option.select(site_idx)
	_update_type_texts()


func _update_type_texts() -> void:
	var spec: Dictionary = Catalog.get_type(cave_type)
	group_lbl.text = "%s\nСтроение: %s" % [spec.group, spec.form]
	origin_lbl.text = spec.origin
	shape_lbl.text = "Форма: " + str(spec.shape)
	examples_lbl.text = "Примеры: " + str(spec.examples)
	len_meaning_lbl.text = str(spec.length_meaning)
	size_meaning_lbl.text = str(spec.size_meaning)


func _select_type_index(idx: int) -> void:
	if gallery_mode:
		# Focus plot in gallery (wrapping).
		focused_gallery_idx = posmod(idx, maxi(1, gallery_plots.size()))
		if focused_gallery_idx < gallery_plots.size() and gallery_plots[focused_gallery_idx].cave != null:
			var c = gallery_plots[focused_gallery_idx].cave
			orbit_target = c.focus_center
			orbit_dist = maxf(130.0, c.bounds.size.length() * 0.95)
			orbit_elev = deg_to_rad(32.0)
		return
	cave_type = Catalog.id_at(idx)
	_sync_ui_from_params(true)
	request_generate()


func next_seed() -> void:
	seed_val = (seed_val + 1) % 2147483647
	if gallery_mode:
		return
	branch_ranges()
	request_generate()


func _make_height_fn(m):
	return func(x: float, z: float) -> float:
		return CaveFieldScript.surface_local_y_at(m, x, z)


func request_generate() -> void:
	if gallery_mode:
		leave_gallery()
	_studio_serial += 1
	mesh_progress_serial = _studio_serial
	studio_done_serial = -1
	busy_mesh = true
	status_text = "Генерация объёма пещеры..."
	_update_status_labels()

	var t_g0 := Time.get_ticks_msec()
	var gen = CaveGen.new()
	var params := {
		"type": cave_type, "length": length_val, "size": size_val,
		"branching": branch_val, "seed": seed_val, "heading": site_heading,
		"origin_x": site_ox, "origin_z": site_oz, "height_fn": _make_height_fn(map),
	}
	var r: Dictionary = gen.generate(params)
	var gen_ms := Time.get_ticks_msec() - t_g0
	current_cave = r

	# Field preparation (height grid cache for same site/surface).
	_set_sun_direction()
	var rect: Rect2 = r.grid_rect
	var grid_ms := 0.0
	var need_grid := true
	var want_center := Vector2(site_ox, site_oz)
	var want_half := maxf(170.0, maxf(rect.size.x, rect.size.y) * 0.65)
	if _grid_cache_key == surface_key() and _grid_rect_cached.grow(-2.0).encloses(rect) and want_center.distance_to(_grid_center_xz) < maxf(10.0, _grid_half - want_half * 0.7):
		need_grid = false
		vol.field.fast_natural = true
		vol.field._sync_grid_ref()
		vol.field.clear_cache(true)
	if need_grid:
		status_text = "Построение сетки высот рельефа..."
		_update_status_labels()
		var grid_rect := Rect2(want_center - Vector2.ONE * want_half, Vector2.ONE * (want_half * 2.0))
		grid_ms = vol.prepare_field_for_rect(surface_key(), grid_rect, 30.0, 0.5)
		_grid_cache_key = surface_key()
		_grid_rect_cached = grid_rect
		_grid_center_xz = want_center
		_grid_half = want_half + 30.0
	else:
		vol._set_surface(surface_key())

	var folder := ProjectSettings.globalize_path("user://cave_stand/%d/studio" % OS.get_process_id())
	var t_l0 := Time.get_ticks_msec()
	vol.load_pages_async_disk(r.pages, folder, surface_key())
	current_cave["gen_ms"] = gen_ms
	current_cave["grid_ms"] = grid_ms
	current_cave["disk_load_ms"] = Time.get_ticks_msec() - t_l0

	# Style and overlays.
	var style: Dictionary = Catalog.get_type(cave_type).duplicate()
	style["id"] = cave_type
	view.set_style(style)
	view.set_region(r.bounds, 70.0)
	_rebuild_overlays_for(r, view, true)
	schematic.set_cave(r)
	apply_cutaway_visuals()
	view_inside_focus_default()

	status_text = "Строим воксельную сетку в фоне..."
	_update_status_labels()


func _rebuild_overlays_for(cave_data: Dictionary, target_view, is_studio: bool) -> void:
	if not is_studio:
		return
	# Interior point lights pool.
	var pts := []
	for ch: Dictionary in cave_data.get("chambers", []):
		pts.append({"p": ch.pos + Vector3(0, minf(float(ch.radii.y) * 0.35, 5.0), 0), "r": maxf(20.0, maxf(float(ch.radii.x), float(ch.radii.z)) * 2.8)})
	var passages: Array = cave_data.get("passages", [])
	if passages.size() > 0:
		var stride := maxi(1, passages.size() / 10)
		for i in range(0, passages.size(), stride):
			var p: PackedVector3Array = passages[i]
			if p.size() >= 4:
				pts.append({"p": p[p.size() / 2] + Vector3(0, 0.8, 0), "r": 18.0})
	var lamps := lights_root.get_children()
	for i in range(lamps.size()):
		var lamp: OmniLight3D = lamps[i]
		if i < mini(lamps.size(), pts.size()):
			lamp.position = pts[i].p
			lamp.omni_range = pts[i].r
			lamp.visible = lights_on and not gallery_mode
		else:
			lamp.visible = false
	lights_root.visible = lights_on and not gallery_mode

	# Entrance labels & rings.
	for c in markers_root.get_children():
		c.queue_free()
	if is_studio:
		var ring_mesh := TorusMesh.new()
		ring_mesh.inner_radius = 1.7
		ring_mesh.outer_radius = 2.3
		ring_mesh.rings = 20
		ring_mesh.ring_segments = 8
		var ring_mat := StandardMaterial3D.new()
		ring_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		ring_mat.albedo_color = Color(1.0, 0.78, 0.22)
		ring_mat.emission_enabled = true
		ring_mat.emission = Color(1.0, 0.72, 0.18)
		var n_ent := mini(12, cave_data.get("entrances", []).size())
		for i in range(n_ent):
			var e: Dictionary = cave_data.entrances[i]
			var sp: Vector3 = e.surface_pos
			var mi := MeshInstance3D.new()
			mi.mesh = ring_mesh
			mi.material_override = ring_mat
			mi.position = sp + Vector3(0.0, 0.18, 0.0)
			markers_root.add_child(mi)
			var lbl := Label3D.new()
			lbl.text = "Вход %d" % (i + 1)
			lbl.font_size = 28
			lbl.pixel_size = 0.018
			lbl.billboard = BaseMaterial3D.BILLBOARD_ENABLED
			lbl.modulate = Color(1.0, 0.88, 0.36)
			lbl.outline_modulate = Color(0, 0, 0, 0.95)
			lbl.outline_size = 8
			lbl.position = sp + Vector3(0.0, 5.2 + float(i % 3) * 1.2, 0.0)
			markers_root.add_child(lbl)
	markers_root.visible = markers_on and is_studio

	# Passage traces.
	for c in traces_root.get_children():
		c.queue_free()
	if is_studio:
		var im := ImmediateMesh.new()
		var tmat := StandardMaterial3D.new()
		tmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		tmat.vertex_color_use_as_albedo = true
		tmat.albedo_color = Color.WHITE
		im.surface_begin(Mesh.PRIMITIVE_LINES, tmat)
		var col_main := Color(1.0, 0.82, 0.28, 1.0)
		var col_side := Color(0.32, 0.95, 0.88, 1.0)
		var main_pass: PackedVector3Array = cave_data.main_path
		for p: PackedVector3Array in cave_data.passages:
			var is_main := (p == main_pass)
			im.surface_set_color(col_main if is_main else col_side)
			for k in range(p.size() - 1):
				im.surface_add_vertex(p[k])
				im.surface_set_color(col_main if is_main else col_side)
				im.surface_add_vertex(p[k + 1])
		im.surface_end()
		var tmi := MeshInstance3D.new()
		tmi.mesh = im
		traces_root.add_child(tmi)
	traces_root.visible = traces_on and is_studio


func _on_studio_mesh_ready(full: bool, _updated: Dictionary) -> void:
	if gallery_mode:
		return
	studio_done_serial = mesh_progress_serial
	busy_mesh = false
	view.sync_from_volume(vol, full, vol.tiles if full else _updated)
	view.rebuild_ground_patch(vol)
	surface_disc.update_dig_mask(vol.field)
	apply_cutaway_visuals()
	_update_status_labels()


func _on_studio_incremental(updated: Dictionary) -> void:
	if gallery_mode:
		return
	view.sync_from_volume(vol, false, updated)
	surface_disc.update_dig_mask(vol.field)
	if cut_mode != 0:
		view.rebuild_ground_patch(vol)
	_update_status_labels()


func _update_status_labels() -> void:
	if gallery_mode:
		var ready_n := 0
		var total_st := 0
		var total_tr := 0
		var total_kb := 0.0
		for plot in gallery_plots:
			if plot.ready: ready_n += 1
			if plot.cave != null:
				total_st += int(plot.cave.stamps)
				total_kb += float(plot.cave.pages_bytes) / 1024.0
			if plot.vol != null:
				total_tr += int(plot.vol.last_total_tris)
		var mode_names := {0: "выключен", 1: "вертикальные срезы", 2: "горизонтальные срезы"}
		stats_lbl.text = "\n".join([
			"ГАЛЕРЕЯ ТИПОВ ПЕЩЕР (5 × 2)",
			"Построено участков: %d / 10" % ready_n,
			"Рельеф: %s" % surface_key(),
			"Режим среза: %s" % str(mode_names.get(cut_mode, "")),
			"Сдвиг среза: %.1f м" % cut_offset,
			"Всего штампов R=1 м: %d" % total_st,
			"Суммарно данных .v1: %.1f КБ" % total_kb,
			"Треугольников пещер: %d" % total_tr,
			"Профиль рельефа общий для всех 10",
			"Номера клавиш 1–9,0 — фокус на участке",
			"Enter — открыть выбранный тип в студии",
			"Камера: %s" % _fmt_v(camera.global_position),
		])
		help_lbl.text = "Галерея: ЛКМ тянуть — вращать, колесо — зум, 1–9/0 — подлететь к участку, Enter — открыть в студии, V — режим разреза, G — выйти в студию"
		return
	if current_cave.is_empty():
		return
	var spec: Dictionary = Catalog.get_type(cave_type)
	var ground_lbl := "Готово" if not busy_mesh else ("Строится…" + str(vol._jobs.size()))
	var mode_names := {0: "Разрез выключен", 1: "Вертикальный срез вдоль оси", 2: "Горизонтальный срез сверху"}
	cut_mode_label.text = mode_names[cut_mode] if mode_names.has(cut_mode) else ""
	cut_mode_label.add_theme_font_size_override("font_size", 10)
	banner_lbl.text = "%s   ·   %s   ·   сид %d" % [spec.title, ground_lbl, int(current_cave.get("seed", seed_val))]

	var vol_m3 := 0.0
	for ch: Dictionary in current_cave.get("chambers", []):
		var r: Vector3 = ch.radii
		vol_m3 += 4.18879 * r.x * r.y * r.z
	var b: AABB = current_cave.bounds
	var stats := []
	stats.append("ТИП: %s" % spec.title)
	stats.append("Группа: %s" % spec.group)
	stats.append("Длина заданная: %.0f м" % float(current_cave.length))
	stats.append("Главный ход (по оси): %.1f м" % float(current_cave.main_length_m))
	stats.append("Все ходы суммарно: %.1f м" % float(current_cave.axis_total_m))
	stats.append("Размер (параметр): %.1f м" % float(current_cave.size))
	stats.append("Полостей/залов: %d   Входов на поверхность: %d" % [int(current_cave.chamber_count), int(current_cave.entrance_count)])
	stats.append("Габарит следа: %.0f × %.0f × %.0f м" % [b.size.x, b.size.y, b.size.z])
	stats.append("Воксельные штампы (R=1 м): %d" % int(current_cave.stamps))
	stats.append("Страниц 16 м: %d   Данные .v1: %.1f КБ" % [int(current_cave.pages_count), float(current_cave.pages_bytes) / 1024.0])
	stats.append("В поле cuts: %d штампов" % int(vol.active_cuts))
	stats.append("Меш-тайлов: %d   Треугольников: %d" % [int(vol.last_meshed_tiles), int(vol.last_total_tris)])
	stats.append("Сборка сетки: %.2f с   Генерация: %d мс" % [float(vol.rebuild_ms) / 1000.0, int(current_cave.get("gen_ms", 0))])
	if _has_biome_info and absf(float(_last_biome_info.get("origin_x", 999999.0)) - site_ox) < 0.5 and absf(float(_last_biome_info.get("origin_z", 999999.0)) - site_oz) < 0.5:
		stats.append("Биом: %s (%s)" % [str(_last_biome_info.get("biome_ru", "")), str(_last_biome_info.get("climate_zone", ""))])
		stats.append("Порода: %s · рельеф: %s" % [str(_last_biome_info.get("lithology_ru", "")), str(_last_biome_info.get("landform", ""))])
		stats.append("Вероятность в ячейке: %.0f%% · цель: %.1f°/%.1f°" % [float(_last_biome_info.get("p_cave_local", 0.0)) * 100.0, float(_last_biome_info.get("target_lat_deg", _last_biome_info.get("origin_lat_deg", 0.0))), float(_last_biome_info.get("target_lon_deg", _last_biome_info.get("origin_lon_deg", 0.0)))])
	stats.append("SHA256 вокселей: %s" % str(vol.checksum).substr(0, 16))
	var cam_p := camera.global_position
	stats.append("Камера: %s   Режим: %s" % [_fmt_v(cam_p), _mode_name_ru()])
	stats_lbl.text = "\n".join(stats)

	help_lbl.text = "1–9,0 тип · Tab след.тип · F4 сид · V разрез · C камера(обзор/полёт/пешком) · B точки обзора · G галерея · ЛКМ(в захвате)/E копать · F фонарь · Esc курсор\nОбзор: ЛКМ тянуть — вращать, ПКМ/СКМ — двигать цель, колесо — зум  |  Полёт: WASD+Space/Ctrl (скорость колесом %.0f м/с), ЛКМ тянуть/захват — обзор" % fly_speed


func _mode_name_ru() -> String:
	if cam_mode == "orbit": return "Обзор"
	if cam_mode == "fly": return "Полёт"
	return "Пешком"


static func _fmt_v(v: Vector3) -> String:
	return "(%.1f, %.1f, %.1f)" % [v.x, v.y, v.z]


# ---------------------------------------------------------------------------
# Cutaway
# ---------------------------------------------------------------------------
func _compute_cut_plane_for(cave_data: Dictionary, target_pos: Vector3) -> Vector4:
	if cut_mode == 2:
		# Horizontal slice at offset relative to auto height (near main tunnel axis height).
		var axis_y := _avg_y(cave_data.get("main_path", PackedVector3Array()))
		return Vector4(0.0, 1.0, 0.0, axis_y + cut_offset)
	# Vertical plane through type-specific longitudinal axis, discarding viewer side.
	var cc: Vector3 = cave_data.get("cut_center", cave_data.focus_center)
	var cn: Vector3 = cave_data.get("cut_normal", Vector3(-float(cave_data.get("axis_u", Vector3.RIGHT).z), 0.0, float(cave_data.get("axis_u", Vector3.RIGHT).x)))
	var n := Vector3(cn.x, 0.0, cn.z)
	if n.length_squared() < 0.01:
		n = Vector3.FORWARD
	n = n.normalized()
	var center := Vector3(cc.x, 0.0, cc.z)
	var ref_pos := camera.global_position
	if (Vector3(ref_pos.x, 0.0, ref_pos.z) - center).dot(n) < 0.0:
		n = -n
	var w := n.dot(center) + cut_offset
	return Vector4(n.x, 0.0, n.z, w)


static func _avg_y(path: PackedVector3Array) -> float:
	if path.is_empty():
		return 0.0
	var s := 0.0
	for p in path:
		s += p.y
	return s / float(path.size())


func auto_cutaway() -> void:
	cut_offset = 0.0
	if cut_mode == 0:
		cut_mode = 1
	cut_slider.min_value = -60.0
	cut_slider.max_value = 60.0
	cut_slider.set_value_no_signal(0.0)
	apply_cutaway_visuals()


func cycle_cutaway() -> void:
	cut_mode = (cut_mode + 1) % 3
	cut_offset = 0.0
	cut_slider.set_value_no_signal(0.0)
	apply_cutaway_visuals()


func _update_gallery_label_positions() -> void:
	var vh: float = get_viewport().get_visible_rect().size.y
	var f := (vh * 0.5) / tan(deg_to_rad(camera.fov * 0.5))
	for plot in gallery_plots:
		if plot.get("label") == null:
			continue
		var base_pt := Vector3(plot.px, _gy_global(plot.px, plot.pz), plot.pz)
		var vn = plot.get("view")
		if vn != null and vn.cap_node != null and vn.cap_node.mesh != null and cut_mode == 1:
			var aabb: AABB = vn.cap_node.get_aabb()
			if aabb.size.length_squared() > 1.0:
				var top_c: Vector3 = vn.cap_node.global_transform * Vector3(aabb.get_center().x, aabb.end.y, aabb.get_center().z)
				base_pt = top_c
		elif plot.cave != null:
			var cc: Vector3 = plot.cave.get("cut_center", plot.cave.focus_center)
			if cut_mode == 2:
				base_pt = Vector3(cc.x, _avg_y(plot.cave.main_path) + cut_offset, cc.z)
			else:
				base_pt = Vector3(cc.x, maxf(cc.y + 10.0, _gy_global(cc.x, cc.z) + 4.0) + 10.0, cc.z)
		var d_est := maxf(20.0, camera.global_position.distance_to(base_pt))
		var shift_px := 30.0 if cut_mode != 0 else 44.0
		var lp: Vector3 = base_pt + camera.global_basis.y * (shift_px * d_est / f)
		plot.label.position = lp
		var d_lbl := maxf(20.0, camera.global_position.distance_to(lp))
		plot.label.pixel_size = 11.0 * d_lbl / (f * 30.0)


func apply_cutaway_visuals() -> void:
	_update_gallery_label_positions()
	var active := cut_mode != 0
	lights_root.visible = lights_on and not gallery_mode and not active
	if not gallery_mode:
		markers_root.visible = markers_on and not active
		if cut_mode_label != null:
			var names := {0: "Разрез выключен", 1: "Вертикальный срез вдоль оси", 2: "Горизонтальный срез сверху"}
			cut_mode_label.text = str(names.get(cut_mode, ""))
		surface_disc.visible = not active
		if current_cave.is_empty():
			return
		var plane := _compute_cut_plane_for(current_cave, current_cave.focus_center)
		view.set_cutaway(active, plane, active, vol, cut_mode)
		view.patch_node.material_override = view.patch_mat
		if stats_lbl != null:
			_update_status_labels()
	else:
		surface_disc.visible = not active
		for plot in gallery_plots:
			if plot.get("view") != null and plot.get("cave") != null:
				var plane_p := Vector4.ZERO
				if cut_mode == 1:
					# Parallel vertical cuts through each slot's target Z.
					plane_p = Vector4(0.0, 0.0, 1.0, float(plot.get("cut_z", plot.pz)) + cut_offset)
				elif cut_mode == 2:
					plane_p = Vector4(0.0, 1.0, 0.0, _avg_y(plot.cave.main_path) + cut_offset)
				# Hide local ground sheets in gallery so cross-section cards read cleanly without hanging skirts.
				plot.view.set_cutaway(active, plane_p, false, plot.vol, cut_mode)
				plot.view.patch_node.visible = false


# ---------------------------------------------------------------------------
# Camera & bookmarks
# ---------------------------------------------------------------------------
func view_overview(set_cut := true) -> void:
	if gallery_mode:
		_gallery_frame_all()
		return
	cam_mode = "orbit"
	player.visible = false
	var bs: Vector3 = current_cave.bounds.size
	var cc: Vector3 = current_cave.get("cut_center", current_cave.get("focus_center", Vector3(site_ox, 0, site_oz)))
	orbit_target = cc
	var cn: Vector3 = current_cave.get("cut_normal", Vector3(0, 0, 1))
	var n := Vector3(cn.x, 0.0, cn.z).normalized()
	orbit_azim = atan2(n.x, n.z)
	orbit_elev = 0.24
	var span_ref := maxf(maxf(bs.x, bs.z), bs.y * 1.2)
	orbit_dist = clampf(span_ref * 1.05, 45.0, 650.0)
	_update_camera_immediate()
	if set_cut:
		cut_mode = 1
		cut_offset = 0.0
	apply_cutaway_visuals()


func view_inside_focus_default() -> void:
	# Default studio framing when generating a cave.
	if cut_mode != 0:
		view_overview(false)
	else:
		cam_mode = "orbit"
		orbit_target = current_cave.get("focus_center", Vector3(site_ox, 0, site_oz))
		orbit_elev = 0.48
		orbit_azim = 0.7
		orbit_dist = clampf(current_cave.bounds.size.length() * 0.85, 50.0, 650.0)
		_update_camera_immediate()


func view_entrance(keep_cut := false) -> void:
	if current_cave.is_empty():
		return
	if gallery_mode:
		leave_gallery()
	cam_mode = "orbit"
	player.visible = false
	if not keep_cut and cut_mode != 0:
		cut_mode = 0
		apply_cutaway_visuals()
	var ent: Dictionary = current_cave.get("entrances", [{}])[0]
	var sp: Vector3 = ent.surface_pos
	orbit_target = sp.lerp(ent.look_target, 0.22)
	var out_v: Vector3 = Vector3(ent.outside_pos.x - sp.x, 0.0, ent.outside_pos.z - sp.z)
	if out_v.length_squared() < 0.1:
		out_v = Vector3(1, 0, 0)
	out_v = out_v.normalized()
	orbit_azim = atan2(out_v.x, out_v.z)
	orbit_elev = 0.30
	orbit_dist = clampf(float(current_cave.size) * 2.8, 14.0, 65.0)
	_update_camera_immediate()


func view_inside_hall() -> void:
	if current_cave.is_empty():
		return
	if gallery_mode:
		leave_gallery()
	cam_mode = "fly"
	player.visible = false
	cut_mode = 0
	cut_offset = 0.0
	apply_cutaway_visuals()
	fly_speed = clampf(float(current_cave.size) * 1.6, 4.0, 30.0)
	var target: Vector3 = current_cave.get("inside_hall_pos", current_cave.focus_center)
	var main: PackedVector3Array = current_cave.main_path
	# Position slightly inside chamber, look along main tunnel direction.
	var d := Vector3(1, 0, 0)
	if main.size() >= 2:
		d = (main[mini(main.size() - 1, main.size() / 2 + 3)] - main[maxi(0, main.size() / 2 - 3)])
		d.y = 0.0
		if d.length_squared() < 0.01:
			d = Vector3(1, 0, 0)
		d = d.normalized()
	# Stand on one side of largest hall looking across it to show span, floor and openings.
	var ch: Dictionary = current_cave.get("largest_chamber", {})
	var side_dir := Vector3(d.z, 0.0, -d.x).normalized()
	if side_dir.length_squared() < 0.1:
		side_dir = Vector3(1, 0, 0)
	var rad_x: float = maxf(3.0, float(ch.get("radii", Vector3(5, 4, 5)).x))
	camera.global_position = target - side_dir * (rad_x * 0.62) + Vector3(0.0, 1.1, 0.0)
	var look_dir := (side_dir + Vector3(0.0, -0.06, 0.0)).normalized()
	camera.global_basis = Basis.looking_at(look_dir, Vector3.UP).orthonormalized()
	orbit_target = camera.global_position - camera.global_basis.z * 12.0
	orbit_azim = atan2(-d.x, -d.z)
	orbit_elev = 0.0
	if DisplayServer.get_name() != "headless":
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func view_top_plan() -> void:
	if current_cave.is_empty():
		return
	if gallery_mode:
		leave_gallery()
	cam_mode = "orbit"
	player.visible = false
	cut_mode = 2
	cut_offset = 0.0
	apply_cutaway_visuals()
	orbit_target = current_cave.focus_center
	orbit_elev = 1.38
	orbit_azim = 0.0
	orbit_dist = clampf(current_cave.bounds.size.length() * 0.72, 60.0, 700.0)
	_update_camera_immediate()


func walk_at_entrance() -> void:
	if current_cave.is_empty():
		return
	if gallery_mode:
		leave_gallery()
	cut_mode = 0
	cut_offset = 0.0
	apply_cutaway_visuals()
	var out_p: Vector3 = current_cave.get("spawn_outside", current_cave.focus_center)
	var look_p: Vector3 = current_cave.get("look_from_outside", current_cave.focus_center)
	place_player_walk(out_p, look_p)


func place_player_walk(pos_hint: Vector3, look_target: Vector3) -> void:
	cam_mode = "walk"
	player.visible = true
	var hit: Vector3 = vol.trace(pos_hint + Vector3(0.0, 5.0, 0.0), Vector3.DOWN, 30.0)
	var feet := hit + Vector3(0.0, 0.25, 0.0) if hit.is_finite() else pos_hint + Vector3(0.0, 1.2, 0.0)
	player.global_position = feet
	player.velocity = Vector3.ZERO
	player.reset_motion()
	var dir := look_target - (feet + Vector3(0.0, 1.5, 0.0))
	if dir.length_squared() > 0.01:
		player.rotation.y = atan2(-dir.x, -dir.z)
		player.eye.rotation.x = clampf(asin(clampf(dir.normalized().y, -0.95, 0.95)), -0.9, 0.9)
	camera.global_transform = player.eye.global_transform
	if DisplayServer.get_name() != "headless":
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	_update_status_labels()


func _update_camera_immediate() -> void:
	if not gallery_mode:
		camera.projection = Camera3D.PROJECTION_PERSPECTIVE
	var up := (orbit_target - Vector3(0.0, -6371969.0, 0.0)).normalized()
	var horiz := Vector3(sin(orbit_azim), 0.0, cos(orbit_azim))
	horiz = (horiz - up * horiz.dot(up)).normalized()
	var dir_from_target := (horiz * cos(orbit_elev) + up * sin(orbit_elev)).normalized()
	camera.global_position = orbit_target + dir_from_target * orbit_dist
	var look_dir := -dir_from_target
	camera.global_basis = Basis.looking_at(look_dir, up).orthonormalized()


# ---------------------------------------------------------------------------
# Gallery
# ---------------------------------------------------------------------------
func enter_gallery() -> void:
	if gallery_mode:
		return
	# Finish/ignore studio UI states cleanly.
	gallery_mode = true
	cam_mode = "orbit"
	player.visible = false
	lights_root.visible = false
	markers_root.visible = false
	traces_root.visible = false
	view.visible = false
	left_panel.visible = true
	single_box.visible = false
	gallery_box.visible = true

	for c in gallery_root.get_children():
		c.queue_free()
	gallery_plots.clear()
	gallery_pending.clear()

	# Pick a gentle-relief patch of real surface so all 10 plots sit at similar elevation.
	gallery_base = _find_gentle_gallery_center()
	var cols := 5
	for i in range(10):
		var col := i % cols
		var row := int(i / cols)
		var px := gallery_base.x + (float(col) - 2.0) * 250.0
		var pz := gallery_base.y + (float(row) - 0.5) * 380.0
		var plot_vol = VolScript.new()
		# Share the single already-loaded DEM / surface map across all gallery volumes.
		plot_vol.map = map
		plot_vol.field.map = map
		plot_vol.use_fast_natural = true
		plot_vol.map.relief = plot_vol.Relief.new(surface_key())
		var plot_view = ViewScript.new()
		plot_view.set_style(Catalog.get_type(Catalog.IDS[i]))
		gallery_root.add_child(plot_view)
		plot_view.visible = true
		plot_view.patch_node.visible = false
		var lbl := Label3D.new()
		lbl.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		lbl.font_size = 30
		lbl.pixel_size = 0.5
		lbl.modulate = Color(0.96, 0.98, 1.0)
		lbl.outline_modulate = Color(0, 0, 0, 0.95)
		lbl.outline_size = 10
		gallery_root.add_child(lbl)
		lbl.outline_size = 14
		lbl.position = Vector3(px, 40.0, pz)
		var plot := {"vol": plot_vol, "view": plot_view, "cave": null, "idx": i, "label": lbl, "ready": false, "px": px, "pz": pz}
		gallery_plots.append(plot)
		gallery_pending.append(i)
		var pv = plot_vol
		pv.mesh_ready.connect(_on_gallery_plot_mesh.bind(pv))

	cut_mode = 1
	cut_offset = 0.0
	gallery_timer = 0.05
	apply_cutaway_visuals()
	_update_status_labels()
	banner_lbl.text = "Галерея: генерация 10 типов пещер (0/10 готово)..."


func _gy_global(x: float, z: float) -> float:
	return CaveFieldScript.surface_local_y_at(vol.map, x, z)


func _find_gentle_gallery_center() -> Vector2:
	# Sample candidate centres on real Earth relief; choose the one with smallest height spread
	# across the 5x2 plot slots so cross-sections form an orderly planar showcase.
	var best_c := Vector2(520.0, 620.0)
	var best_spread := INF
	for gy in range(-2, 3):
		for gx in range(-4, 5):
			var cx := 520.0 + float(gx) * 420.0
			var cz := 620.0 + float(gy) * 520.0
			var mn := INF
			var mx := -INF
			for col in range(5):
				for row in range(2):
					var sx := cx + (float(col) - 2.0) * 250.0
					var sz := cz + (float(row) - 0.5) * 380.0
					var g := _gy_global(sx, sz)
					mn = minf(mn, g)
					mx = maxf(mx, g)
			var spread := mx - mn
			# Prefer close to gallery reference on ties.
			if spread < best_spread - 0.5:
				best_spread = spread
				best_c = Vector2(cx, cz)
	return best_c


func _process_gallery_queue(delta: float) -> void:
	if not gallery_mode:
		return
	gallery_timer -= delta
	if gallery_timer <= 0.0 and not gallery_pending.is_empty():
		var idx: int = gallery_pending.pop_front()
		_build_gallery_plot(idx)
		gallery_timer = 0.35


func _build_gallery_plot(idx: int) -> void:
	if idx >= gallery_plots.size():
		return
	var plot: Dictionary = gallery_plots[idx]
	var type_id: String = Catalog.IDS[idx]
	var spec: Dictionary = Catalog.get_type(type_id)
	var pv = plot.vol
	pv.map.relief = pv.Relief.new(surface_key())
	var gen = CaveGen.new()
	# Target slot XZ from exact regular grid; target cut-center Y near local passage level.
	var px0: float = plot.px
	var pz0: float = plot.pz
	var target_pt := Vector3(px0, _gy_global(px0, pz0) - 12.0, pz0)
	var ox := target_pt.x
	var oz := target_pt.z
	var r: Dictionary = {}
	# Compensate origin for generator's internal slope-seek / center offsets so actual cut center hits the slot.
	for attempt in range(4):
		var params := {
			"type": type_id, "length": spec.len_def, "size": spec.size_def,
			"branching": spec.branch_def, "seed": seed_val + idx * 13, "heading": 0.0,
			"origin_x": ox, "origin_z": oz, "height_fn": _make_height_fn(pv.map),
		}
		r = gen.generate(params)
		var cc: Vector3 = r.get("cut_center", r.focus_center)
		var dx_err: float = target_pt.x - cc.x
		var dz_err: float = target_pt.z - cc.z
		if Vector2(dx_err, dz_err).length() < 2.0:
			break
		ox = clampf(ox + dx_err, target_pt.x - 160.0, target_pt.x + 160.0)
		oz = clampf(oz + dz_err, target_pt.z - 160.0, target_pt.z + 160.0)
	plot["cut_z"] = target_pt.z
	var px: float = float(plot.px)
	var pz: float = float(plot.pz)
	plot.cave = r
	pv.prepare_field_for_rect(surface_key(), r.grid_rect, 28.0, 0.5)
	var folder := ProjectSettings.globalize_path("user://cave_stand/%d/gallery_%d" % [OS.get_process_id(), idx])
	pv.load_pages_async_disk(r.pages, folder, surface_key())
	var style: Dictionary = spec.duplicate()
	style["id"] = type_id
	plot.view.set_style(style)
	plot.view.set_ground_rect_direct(Rect2(px - 110.0, pz - 110.0, 220.0, 220.0))
	plot.view.rebuild_ground_patch(pv)
	plot.label.text = "%d. %s\nL%d · S%.1f" % [idx + 1 if idx < 9 else 0, GALLERY_SHORT[idx], int(round(float(r.main_length_m))), float(spec.size_def)]
	apply_cutaway_visuals()


func _on_gallery_plot_mesh(_full: bool, _updated: Dictionary, pv) -> void:
	for plot in gallery_plots:
		if plot.vol == pv:
			plot.view.sync_from_volume(pv, true, pv.tiles)
			plot.ready = true
			plot.label.modulate = Color(0.85, 1.0, 0.92)
			break
	var ready_cnt := 0
	for plot in gallery_plots:
		if plot.ready:
			ready_cnt += 1
	banner_lbl.text = "Галерея: готово %d / 10 пещер (каждая настоящие воксели симуляции)" % ready_cnt
	apply_cutaway_visuals()


func gallery_all_ready() -> bool:
	if gallery_plots.size() != 10:
		return false
	for plot in gallery_plots:
		if not plot.ready or plot.cave == null:
			return false
	return true


func _gallery_frame_all() -> void:
	cam_mode = "orbit"
	camera.projection = Camera3D.PROJECTION_PERSPECTIVE
	orbit_azim = 0.0
	orbit_elev = deg_to_rad(32.0)
	orbit_dist = 1180.0
	var sum_y := 0.0
	var cnt := 0
	for plot in gallery_plots:
		if plot.cave != null:
			sum_y += float((plot.cave.get("cut_center", plot.cave.focus_center) as Vector3).y)
			cnt += 1
	var target_y: float = (sum_y / float(cnt)) if cnt > 0 else (_gy_global(gallery_base.x, gallery_base.y) - 12.0)
	orbit_target = Vector3(gallery_base.x, target_y, gallery_base.y)
	_update_camera_immediate()
	camera.force_update_transform()


func leave_gallery() -> void:
	if not gallery_mode:
		return
	gallery_mode = false
	gallery_pending.clear()
	for plot in gallery_plots:
		if plot.get("view") != null and is_instance_valid(plot.view):
			plot.view.queue_free()
		if plot.get("label") != null and is_instance_valid(plot.label):
			plot.label.queue_free()
	gallery_plots.clear()
	for c in gallery_root.get_children():
		c.queue_free()
	view.visible = true
	lights_root.visible = lights_on
	markers_root.visible = markers_on
	traces_root.visible = traces_on
	single_box.visible = true
	gallery_box.visible = false
	if not current_cave.is_empty():
		apply_cutaway_visuals()
		view_inside_focus_default()
	_update_status_labels()


func open_gallery_in_studio(idx: int) -> void:
	idx = clampi(idx, 0, Catalog.IDS.size() - 1)
	var type_id: String = Catalog.IDS[idx]
	var spec: Dictionary = Catalog.get_type(type_id)
	if idx < gallery_plots.size() and gallery_plots[idx].cave != null:
		# Keep plot parameters & site center by switching site to custom coordinates.
		var c = gallery_plots[idx].cave
		length_val = float(c.length)
		size_val = float(c.size)
		branch_val = float(c.branching)
		seed_val = int(c.seed)
		site_ox = float(gallery_plots[idx].px)
		site_oz = float(gallery_plots[idx].pz)
		site_heading = 0.0
	else:
		cave_type = type_id
		length_val = float(spec.len_def)
		size_val = float(spec.size_def)
	branch_val = float(spec.branch_def) if branch_val <= 0.0 else branch_val
	cave_type = type_id
	leave_gallery()
	length_val = float(spec.len_def) if length_val < float(spec.len_min) else length_val
	site_option.select(site_idx)
	branch_ranges()
	request_generate()


# ---------------------------------------------------------------------------
# Lights, markers, traces toggles & digging
# ---------------------------------------------------------------------------
func toggle_lights() -> void:
	lights_on = not lights_on
	lights_btn.text = "Свет в пещерах: " + ("ВКЛ" if lights_on else "ВЫКЛ")
	lights_root.visible = lights_on and not gallery_mode


func toggle_markers() -> void:
	markers_on = not markers_on
	markers_btn.text = "Маркеры входов: " + ("ВКЛ" if markers_on else "ВЫКЛ")
	markers_root.visible = markers_on and not gallery_mode


func toggle_traces() -> void:
	traces_on = not traces_on
	traces_btn.text = "Оси ходов: " + ("ВКЛ" if traces_on else "ВЫКЛ")
	traces_root.visible = traces_on and not gallery_mode


func dig_from_camera() -> bool:
	if gallery_mode or vol == null:
		return false
	var origin := camera.global_position
	var dir := -camera.global_basis.z
	var hit: Vector3 = vol.trace(origin, dir, 8.0)
	if not hit.is_finite():
		# Try slightly further for digging stand convenience.
		hit = vol.trace(origin, dir, 18.0)
	if not hit.is_finite():
		status_text = "Луч не попал в породу (дальность 18 м)"
		return false
	var mm: Vector3 = ((hit - dir * 0.42) * 1000.0).round()
	var key := Vector3i((mm / 16000.0).floor())
	var before: int = vol.active_cuts
	# Apply standard simulation cut directly via field + pages store + parallel rebuild.
	vol._last_ms.clear()
	vol.store.append(mm)
	var pts: Array = vol.field.pages.get(key, []).duplicate()
	pts.append(Vector3(mm))
	vol.field.pages[key] = pts
	var dirty := {}
	vol.field.add_cut(mm, dirty)
	vol.active_cuts += 1
	vol.revision += 1
	vol._rebuild(dirty)
	last_self_test["last_dig_added"] = int(vol.active_cuts) - before
	_update_status_labels()
	return vol.active_cuts > before


# ---------------------------------------------------------------------------
# Input & per-frame updates
# ---------------------------------------------------------------------------
func _typing_in_text() -> bool:
	var f := get_viewport().gui_get_focus_owner()
	return f != null and (f is LineEdit)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		var code: int = event.physical_keycode if event.physical_keycode != 0 else event.keycode
		if _typing_in_text() and code != KEY_ESCAPE:
			return
		match code:
			KEY_1: _select_type_index(0)
			KEY_2: _select_type_index(1)
			KEY_3: _select_type_index(2)
			KEY_4: _select_type_index(3)
			KEY_5: _select_type_index(4)
			KEY_6: _select_type_index(5)
			KEY_7: _select_type_index(6)
			KEY_8: _select_type_index(7)
			KEY_9: _select_type_index(8)
			KEY_0: _select_type_index(9)
			KEY_TAB:
				if gallery_mode:
					_select_type_index(focused_gallery_idx + 1)
				else:
					_select_type_index(Catalog.index_of(cave_type) + 1)
			KEY_F4:
				next_seed()
			KEY_V:
				cycle_cutaway()
			KEY_G:
				if gallery_mode: leave_gallery()
				else: enter_gallery()
			KEY_ENTER, KEY_KP_ENTER:
				if gallery_mode:
					open_gallery_in_studio(focused_gallery_idx)
			KEY_C:
				cycle_camera_mode()
			KEY_B:
				cycle_bookmark()
			KEY_F:
				headlamp.visible = not headlamp.visible
			KEY_M:
				toggle_markers()
			KEY_L:
				toggle_lights()
			KEY_T:
				toggle_traces()
			KEY_E:
				dig_from_camera()
			KEY_ESCAPE:
				if biome_map_overlay != null and biome_map_overlay.visible:
					close_biome_map()
					get_viewport().set_input_as_handled()
					return
				get_viewport().gui_release_focus()
				if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
					Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
				else:
					Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		return

	if event is InputEventMouseButton:
		get_viewport().gui_release_focus()
		var mb: InputEventMouseButton = event
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			if cam_mode == "orbit":
				orbit_dist = clampf(orbit_dist * 0.90, 4.0, 4000.0)
			elif cam_mode == "fly":
				fly_speed = clampf(fly_speed * 1.15, 1.0, 220.0)
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			if cam_mode == "orbit":
				orbit_dist = clampf(orbit_dist * 1.11, 4.0, 4000.0)
			elif cam_mode == "fly":
				fly_speed = clampf(fly_speed / 1.15, 1.0, 220.0)
		elif mb.button_index == MOUSE_BUTTON_LEFT:
			if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
				if mb.pressed and cam_mode in ["walk", "fly"]:
					dig_from_camera()
			else:
				if cam_mode == "orbit":
					_orbit_drag = mb.pressed
				elif cam_mode == "fly":
					_fly_look_drag = mb.pressed
					if mb.pressed and cam_mode == "fly":
						pass
		elif mb.button_index in [MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MIDDLE]:
			if cam_mode == "orbit" and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
				_pan_drag = mb.pressed

	if event is InputEventMouseMotion and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		var mm: InputEventMouseMotion = event
		if cam_mode == "orbit":
			if _orbit_drag:
				orbit_azim -= mm.relative.x * 0.006
				orbit_elev = clampf(orbit_elev + mm.relative.y * 0.006, -1.2, 1.48)
			elif _pan_drag:
				var pan_b := Basis(Vector3.UP, orbit_azim)
				orbit_target -= pan_b.x * mm.relative.x * orbit_dist * 0.002
				orbit_target += Vector3.UP * mm.relative.y * orbit_dist * 0.002
		elif cam_mode == "fly" and _fly_look_drag:
			_yaw_pitch_camera(-mm.relative.x * 0.004, -mm.relative.y * 0.004)

	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var mm2: InputEventMouseMotion = event
		if cam_mode == "walk":
			player.rotate_y(-mm2.relative.x * 0.0024)
			player.eye.rotation.x = clampf(player.eye.rotation.x - mm2.relative.y * 0.0024, -1.53, 1.53)
		elif cam_mode == "fly":
			_yaw_pitch_camera(-mm2.relative.x * 0.0028, -mm2.relative.y * 0.0028)


func _yaw_pitch_camera(d_yaw: float, d_pitch: float) -> void:
	var cur_basis := camera.global_basis.orthonormalized()
	var b_rot := cur_basis.rotated(cur_basis.y, d_yaw)
	# Rotate pitch around local X with clamp via Euler.
	var e := b_rot.get_euler(YXZ_EULER_ORDER)
	e.x = clampf(e.x + d_pitch, -1.52, 1.52)
	camera.global_basis = Basis.from_euler(e, YXZ_EULER_ORDER).orthonormalized()

const YXZ_EULER_ORDER := 2 # EULER_ORDER_YXZ


func cycle_camera_mode() -> void:
	if cam_mode == "orbit":
		cam_mode = "fly"
		player.visible = false
		fly_speed = 22.0
		if DisplayServer.get_name() != "headless":
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	elif cam_mode == "fly":
		if current_cave.is_empty() or gallery_mode:
			cam_mode = "orbit"
			return
		walk_at_entrance()
	else:
		cam_mode = "orbit"
		player.visible = false
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		if not current_cave.is_empty():
			orbit_target = current_cave.focus_center
	_update_status_labels()


func cycle_bookmark() -> void:
	if gallery_mode:
		_select_type_index(focused_gallery_idx + 1)
		return
	var order := ["overview", "entrance", "hall", "walk", "top"]
	var idx := (order.find(_last_bm) + 1) % order.size()
	_last_bm = order[idx]
	match _last_bm:
		"overview": view_overview(true)
		"entrance": view_entrance(false)
		"hall": view_inside_hall()
		"walk": walk_at_entrance()
		"top": view_top_plan()

var _last_bm := "overview"


func _physics_process(delta: float) -> void:
	if cam_mode == "walk" and player != null and not gallery_mode:
		var input_vec := Vector2.ZERO
		var jump := false
		var sprint := false
		if not _typing_in_text():
			var w := 1.0 if Input.is_physical_key_pressed(KEY_W) else 0.0
			var s := 1.0 if Input.is_physical_key_pressed(KEY_S) else 0.0
			var d := 1.0 if Input.is_physical_key_pressed(KEY_D) else 0.0
			var a := 1.0 if Input.is_physical_key_pressed(KEY_A) else 0.0
			if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
				input_vec = Vector2(d - a, s - w)
			jump = Input.is_physical_key_pressed(KEY_SPACE) and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
			sprint = Input.is_physical_key_pressed(KEY_SHIFT)
		player.walk(input_vec, delta, 9.81, jump, sprint, false)
		camera.global_transform = player.eye.global_transform
		if not current_cave.is_empty() and player.global_position.y < current_cave.bounds.position.y - 120.0:
			walk_at_entrance()
	elif cam_mode == "fly":
		var move := Vector3.ZERO
		if not _typing_in_text():
			if Input.is_physical_key_pressed(KEY_W): move.z -= 1.0
			if Input.is_physical_key_pressed(KEY_S): move.z += 1.0
			if Input.is_physical_key_pressed(KEY_A): move.x -= 1.0
			if Input.is_physical_key_pressed(KEY_D): move.x += 1.0
			if Input.is_physical_key_pressed(KEY_SPACE): move.y += 1.0
			if Input.is_physical_key_pressed(KEY_CTRL): move.y -= 1.0
		var spd := fly_speed * (2.5 if Input.is_physical_key_pressed(KEY_SHIFT) else 1.0)
		if move.length_squared() > 0.0:
			var dir := camera.global_basis * move.limit_length()
			camera.global_position += dir * spd * delta
		orbit_target = camera.global_position - camera.global_basis.z * 15.0


func _process(delta: float) -> void:
	if vol != null:
		vol.poll_jobs()
	_poll_biome_map_build()
	if gallery_mode:
		for plot in gallery_plots:
			plot.vol.poll_jobs()
		_process_gallery_queue(delta)
		# Perspective gallery camera (matches ground.gdshader horizon disc); constant-size labels on screen.
		camera.projection = Camera3D.PROJECTION_PERSPECTIVE
		if cam_mode == "orbit":
			_update_camera_immediate()
		_update_gallery_label_positions()
	elif cam_mode == "orbit":
		_update_camera_immediate()

	# Keep horizon surface disc & sun synced to active camera.
	var m = map
	if gallery_mode and gallery_plots.size() > 0:
		m = gallery_plots[0].vol.map
	if surface_disc.visible:
		surface_disc.update_for_camera(camera.global_position, m, SUN_PLANET_DIR.normalized())
	sky_env.ambient_light_energy = 0.42 if cut_mode != 0 else 0.38
	# Cutaway cards are viewed from hundreds of metres away; low fog keeps rock strata and outlines vivid.
	sky_env.fog_density = 0.00006 if (cut_mode != 0 or gallery_mode) else 0.0003
	if not busy_mesh and int(Time.get_ticks_msec() / 250) % 2 == 0:
		_update_status_labels()
	elif busy_mesh:
		_update_status_labels()


# ---------------------------------------------------------------------------
# Automated verification & tour for evidence (runs inside real scene)
# ---------------------------------------------------------------------------

const BIOME_MAP_W := 960
const BIOME_MAP_H := 480


func _ensure_biome_selector() -> void:
	if biome_selector == null:
		biome_selector = BiomeSelectorScript.new()
		biome_selector.setup(20260726, "earth")
		biome_selector.warm_dem(map)


func _apply_biome_result(res: Dictionary) -> bool:
	if res.is_empty() or not bool(res.get("found", false)) or not res.has("descriptor"):
		return false
	if gallery_mode:
		leave_gallery()
	_ensure_biome_selector()
	close_biome_map()
	var d: Dictionary = res.descriptor
	cave_type = String(d.type)
	length_val = float(d.length)
	size_val = float(d.size)
	branch_val = float(d.branching)
	seed_val = int(d.seed) % 10000000
	site_ox = float(d.origin_x)
	site_oz = float(d.origin_z)
	site_heading = float(d.heading)
	site_idx = 3
	cut_mode = 1
	cut_offset = 0.0
	_last_biome_info = res.duplicate(true)
	_last_biome_info["origin_x"] = site_ox
	_last_biome_info["origin_z"] = site_oz
	_last_biome_info["attempts"] = int(res.get("attempts", 1))
	_has_biome_info = true

	_sync_ui_from_params(false)
	type_option.select(Catalog.index_of(cave_type))
	site_option.select(3)
	request_generate()
	return true


func _generate_biome_preset_cave(preset_idx: int) -> void:
	_ensure_biome_selector()
	preset_idx = clampi(preset_idx, 0, BIOME_PRESETS.size() - 1)
	_biome_active_preset_idx = preset_idx
	var bp: Dictionary = BIOME_PRESETS[preset_idx]
	# User pressing button retries with fresh seed until rules roll a cave for that target biome.
	var res: Dictionary = {}
	var czone_arr: Array = bp.get("czone", [])
	for attempt in range(6):
		var tag := "%d_%d_%d" % [int(seed_val), int(Time.get_ticks_msec() % 100000), attempt]
		res = biome_selector.plan_biome_cave_at_target(float(bp.lat), float(bp.lon), map, bp.types, String(bp.lith), bp.get("landform", ""), true, 350, tag, 6.5, czone_arr)
		if bool(res.get("found", false)):
			break
	if _apply_biome_result(res):
		if biome_preset_opt != null:
			biome_preset_opt.select(preset_idx)
		banner_lbl.text = "%s · Биом: %s · Порода: %s" % [str(bp.name), str(res.get("biome_ru", "")), str(res.get("lithology_ru", ""))]
	else:
		banner_lbl.text = "Для биома «%s» пещер в окрестности не найдено (слабая пригодность пород/климата) — попробуйте другой сид" % str(bp.name)


func toggle_biome_map() -> void:
	if biome_map_overlay == null:
		return
	if biome_map_overlay.visible:
		close_biome_map()
	else:
		open_biome_map()


func open_biome_map() -> void:
	if gallery_mode:
		leave_gallery()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	biome_map_overlay.visible = true
	biome_map_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	# Place overlay above other canvas controls except mouse-blocking root order:
	biome_map_overlay.get_parent().move_child(biome_map_overlay, -1)
	_start_biome_map_build()
	_refresh_biome_map_status()


func close_biome_map() -> void:
	if biome_map_overlay != null:
		biome_map_overlay.visible = false
		biome_map_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE


func _refresh_biome_map_status() -> void:
	if biome_map_view == null or biome_selector == null:
		return
	var lat: float = float(biome_map_view.selected_lat)
	var lon: float = float(biome_map_view.selected_lon)
	var xz: Vector2 = biome_selector.local_xz_for_lat_lon(lat, lon, map)
	# Skip local tangent outside comfortable hemisphere on status read; point build clamps.
	var u_t: Vector3 = ElevScript.direction(lat, lon)
	var ul: Vector3 = map.anchor.transposed() * u_t
	if ul.y < 0.22:
		biome_map_view.status_text = "(для постройки пещеры выберите точку ближе к северному полушарию/к стартовому чарту; карта планеты глобальна)"
		biome_map_view.queue_redraw()
		return
	var info: Dictionary = biome_selector.inspect_point(xz.x, xz.y, map)
	biome_map_view.status_text = "Биом: %s | Порода: %s | P(пещер/ячейка 320м): %.0f%%" % [str(info.biome_ru), str(info.lithology_ru), float(info.p_cave) * 100.0]
	biome_map_view.queue_redraw()


func _generate_biome_at_map_point() -> void:
	_ensure_biome_selector()
	var lat: float = float(biome_map_view.selected_lat)
	var lon: float = float(biome_map_view.selected_lon)
	# Pure unfiltered biome roll at clicked planet point; retry a few nearby planet cells on miss.
	var res: Dictionary = {}
	for attempt in range(12):
		res = biome_selector.plan_biome_cave_at_target(lat + float(attempt) * 0.04, lon + float(attempt % 3) * 0.03, map, [], "", "", true, 16, "mapclick_%d" % attempt)
		if bool(res.get("found", false)):
			break
	if _apply_biome_result(res):
		banner_lbl.text = "Место планеты (%.1f°, %.1f°) · Биом: %s · P=%.0f%%" % [lat, lon, str(res.get("biome_ru", "")), float(res.get("p_cave_local", 0.0)) * 100.0]
	else:
		biome_map_view.status_text = "В этой точке ролл биома не создал пещеру (P=%.0f%% на ячейку; биом %s, порода %s). Кликните рядом или ещё раз." % [float(res.get("p_cave_local", 0.0)) * 100.0, str(res.get("biome_ru", "")), str(res.get("lithology_ru", ""))]
		biome_map_view.queue_redraw()


func _start_biome_map_build() -> void:
	if not _biome_map_job.is_empty() or map == null:
		return
	_ensure_biome_selector()
	var shared_fields: Dictionary = map._dem.fields
	var shared_alpine: Basis = map._dem.alpine
	var relief_key: String = map.relief.key
	var bands := 4
	var band_h := int(BIOME_MAP_H / bands)
	var out_b := []
	out_b.resize(bands)
	var out_r := []
	out_r.resize(bands)
	var dems := []
	var ids := []
	for b in range(bands):
		var dem = ElevScript.new()
		dem.fields = shared_fields
		dem.alpine = shared_alpine
		dem.relief = ReliefScript.new(relief_key)
		dems.append(dem)
		ids.append(WorkerThreadPool.add_task(_biome_map_band_task.bind(b, b * band_h, band_h, dem, out_b, out_r), false, "biome_map_band_%d" % b))
	_biome_map_job = {"ids": ids, "out_b": out_b, "out_r": out_r, "dems": dems, "done": false}
	biome_map_view.status_text = "Строится карта биомов и литологических поясов (фоновые потоки)…"
	biome_map_view.queue_redraw()


static func _biome_map_band_task(band_idx: int, y0: int, h_band: int, dem, out_b: Array, out_r: Array) -> void:
	var sel = BiomeSelectorScript.new()
	sel.setup(20260726, "earth")
	var img_b := Image.create(BIOME_MAP_W, h_band, false, Image.FORMAT_RGB8)
	var img_r := Image.create(BIOME_MAP_W, h_band, false, Image.FORMAT_RGB8)
	for ry in range(h_band):
		var iy := y0 + ry
		var lat := 90.0 - (float(iy) + 0.5) / float(BIOME_MAP_H) * 180.0
		for ix in range(BIOME_MAP_W):
			var lon := (float(ix) + 0.5) / float(BIOME_MAP_W) * 360.0 - 180.0
			var u := ElevScript.direction(lat, lon)
			var info: Dictionary = sel.evaluate_global_fast(u, dem)
			var bc := int(info.biome_code)
			var col_b: Color = BiomeMapViewScript.BIOME_COLORS[clampi(bc, 0, 7)]
			if bc != 0:
				var sh := clampf(0.78 + float(info.elevation_m) / 4500.0, 0.78, 1.18)
				col_b = Color(clampf(col_b.r * sh, 0.0, 1.0), clampf(col_b.g * sh, 0.0, 1.0), clampf(col_b.b * sh, 0.0, 1.0))
			img_b.set_pixel(ix, ry, col_b)
			# Regime map color: dominant cave type weight color, intensity by p_cave.
			var p_c := float(info.p_cave)
			var col_r := Color(0.08, 0.14, 0.26) if str(info.biome) == "ocean" else Color(0.25, 0.24, 0.23)
			if p_c > 0.01 and str(info.landform) != "sea":
				var best_t := "karst_dendritic"
				var best_w := -1.0
				for tid: String in Catalog.IDS:
					var wv := float((info.weights as Dictionary).get(tid, 0.0))
					if wv > best_w:
						best_w = wv
						best_t = tid
				var tc: Color = BiomeMapViewScript.CAVE_COLORS.get(best_t, Color.WHITE)
				var inten := clampf(p_c / 0.34, 0.22, 1.0)
				col_r = Color(0.18, 0.18, 0.17).lerp(tc, inten)
			img_r.set_pixel(ix, ry, col_r)
	out_b[band_idx] = img_b
	out_r[band_idx] = img_r


func _poll_biome_map_build() -> void:
	if _biome_map_job.is_empty() or bool(_biome_map_job.get("done", false)):
		return
	for id: int in _biome_map_job.ids:
		if not WorkerThreadPool.is_task_completed(id):
			return
	for id2: int in _biome_map_job.ids:
		WorkerThreadPool.wait_for_task_completion(id2)
	var full_b := Image.create(BIOME_MAP_W, BIOME_MAP_H, false, Image.FORMAT_RGB8)
	var full_r := Image.create(BIOME_MAP_W, BIOME_MAP_H, false, Image.FORMAT_RGB8)
	var bands: int = (_biome_map_job.out_b as Array).size()
	var band_h := int(BIOME_MAP_H / bands)
	for b in range(bands):
		full_b.blit_rect(_biome_map_job.out_b[b], Rect2i(0, 0, BIOME_MAP_W, band_h), Vector2i(0, b * band_h))
		full_r.blit_rect(_biome_map_job.out_r[b], Rect2i(0, 0, BIOME_MAP_W, band_h), Vector2i(0, b * band_h))
	for d in _biome_map_job.dems:
		d.free()
	_biome_map_job["done"] = true
	biome_map_view.setup_textures(full_b, full_r)
	_refresh_biome_map_status()


func _run_biome_tour(out_dir: String) -> void:
	DirAccess.make_dir_recursive_absolute(out_dir)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	await _wait_studio_mesh()
	_ensure_biome_selector()
	open_biome_map()
	var tw0 := Time.get_ticks_msec()
	while (_biome_map_job.is_empty() or not bool(_biome_map_job.get("done", false))) and Time.get_ticks_msec() - tw0 < 60000:
		await get_tree().process_frame
	for i in range(6):
		await get_tree().process_frame
	biome_map_view.mode_biomes = true
	biome_map_view.queue_redraw()
	var m1: bool = await _save_shot(out_dir.path_join("planet_map_biomes.png"))
	biome_map_view.mode_biomes = false
	biome_map_view.queue_redraw()
	for i2 in range(3):
		await get_tree().process_frame
	var m2: bool = await _save_shot(out_dir.path_join("planet_map_cave_regimes.png"))
	close_biome_map()

	var cases := []
	var all_ok := m1 and m2
	for idx in range(BIOME_PRESETS.size()):
		var bp: Dictionary = BIOME_PRESETS[idx]
		# Fixed tag for reproducible evidence across runs.
		var res: Dictionary = {}
		var czone_arr: Array = bp.get("czone", [])
		for attempt in range(4):
			res = biome_selector.plan_biome_cave_at_target(float(bp.lat), float(bp.lon), map, bp.types, String(bp.lith), bp.get("landform", ""), true, 450, "tour_%d_%d" % [idx, attempt], 6.5, czone_arr)
			if bool(res.get("found", false)):
				break
		_biome_active_preset_idx = idx
		var ok_case := _apply_biome_result(res)
		if biome_preset_opt != null:
			biome_preset_opt.select(idx)
		if ok_case:
			ok_case = await _wait_studio_mesh()
			if ok_case:
				cut_mode = 1
				cut_offset = 0.0
				view_overview(true)
				var slug := String(current_cave.type)
				var shot_ok: bool = await _save_shot(out_dir.path_join("biome_%02d_%s_cutaway.png" % [idx + 1, slug]))
				ok_case = shot_ok and ok_case
		var entry := {"preset": String(bp.name), "ok": ok_case}
		if res.get("found", false):
			entry["descriptor"] = res.get("wire", [])
			entry["biome"] = res.get("biome", "")
			entry["lithology"] = res.get("lithology", "")
			entry["landform"] = res.get("landform", "")
			entry["p_cave_local"] = res.get("p_cave_local", 0.0)
			entry["attempts"] = res.get("attempts", 0)
			entry["lat_deg"] = snappedf(float(res.get("target_lat_deg", res.get("origin_lat_deg", 0.0))), 0.01)
			entry["lon_deg"] = snappedf(float(res.get("target_lon_deg", res.get("origin_lon_deg", 0.0))), 0.01)
			entry["climate_zone"] = res.get("climate_zone", "")
		if ok_case:
			entry["stamps"] = int(current_cave.stamps)
			entry["main_length_m"] = snappedf(float(current_cave.main_length_m), 0.1)
			entry["sha256"] = str(vol.checksum).substr(0, 16)
		cases.append(entry)
		all_ok = all_ok and ok_case
	var report := {"map_biomes_ok": m1, "map_regimes_ok": m2, "all_ok": all_ok, "cases": cases}
	var jf := FileAccess.open(out_dir.path_join("biome_tour_report.json"), FileAccess.WRITE)
	jf.store_string(JSON.stringify(report, "  "))
	jf.close()
	print("CAVE_BIOME_TOUR_PASS" if all_ok else "CAVE_BIOME_TOUR_FAIL")
	_shutdown_quit(0 if all_ok else 1)

func _wait_studio_mesh(timeout_ms := 90000) -> bool:
	var t0 := Time.get_ticks_msec()
	while busy_mesh and Time.get_ticks_msec() - t0 < timeout_ms:
		await get_tree().process_frame
	# Extra settle frames so uploaded meshes draw.
	for i in range(4):
		await get_tree().process_frame
	if DisplayServer.get_name() != "headless":
		RenderingServer.force_draw(false, 0.0)
	return not busy_mesh


func _save_shot(path: String) -> bool:
	if DisplayServer.get_name() == "headless":
		return false
	for i in range(3):
		await get_tree().process_frame
	RenderingServer.force_draw(false, 0.0)
	var img := get_viewport().get_texture().get_image()
	if img == null:
		return false
	var err := img.save_png(path)
	print("SHOT ", path, " err=", err, " size=", img.get_width(), "x", img.get_height(), " cut_mode=", cut_mode, " cam_mode=", cam_mode)
	return err == OK


func _run_auto_tour(out_dir: String) -> void:
	DirAccess.make_dir_recursive_absolute(out_dir)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	var report := {"types": [], "scaling": [], "tests": {}, "errors": []}
	await get_tree().create_timer(0.8).timeout

	for i in range(Catalog.IDS.size()):
		var id: String = Catalog.IDS[i]
		seed_val = 2026
		_select_type_index(i)
		var ok := await _wait_studio_mesh()
		if not ok:
			report.errors.append("mesh timeout " + id)
			continue
		# 1. Cutaway longitudinal overview.
		cut_mode = 1
		cut_offset = 0.0
		view_overview(true)
		var s1 := await _save_shot(out_dir.path_join("%02d_%s_cutaway.png" % [i + 1, id]))
		# 2. Natural surface with entrances.
		view_entrance(false)
		orbit_dist = clampf(float(current_cave.size) * 4.5, 32.0, 120.0)
		orbit_elev = 0.42
		var s2 := await _save_shot(out_dir.path_join("%02d_%s_surface.png" % [i + 1, id]))
		# 3. Inside hall view for showcase types (all 10 gives complete evidence, keep fast).
		view_inside_hall()
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		var s3 := await _save_shot(out_dir.path_join("%02d_%s_inside.png" % [i + 1, id]))

		# Interior & stamp verification on this cave.
		var mp: PackedVector3Array = current_cave.main_path
		var air_cnt := 0
		var scnt := 0
		for k in range(2, maxi(3, mp.size() - 2)):
			scnt += 1
			if vol.distance(mp[k]) > 0.0:
				air_cnt += 1
		report.types.append({
			"id": id, "title": Catalog.get_type(id).title,
			"length_req": current_cave.length, "length_main_m": current_cave.main_length_m,
			"length_total_axes_m": current_cave.axis_total_m, "size_param": current_cave.size,
			"entrances": current_cave.entrance_count, "cavities": current_cave.chamber_count,
			"stamps": current_cave.stamps, "pages": current_cave.pages_count,
			"mesh_tris": vol.last_total_tris, "mesh_tiles": vol.last_meshed_tiles,
			"rebuild_ms": vol.rebuild_ms, "gen_ms": current_cave.get("gen_ms", 0),
			"checksum": vol.checksum, "main_air_samples": air_cnt, "main_samples": scnt,
			"shots_ok": s1 and s2 and s3,
		})

	# Length & size scaling proof on 2 types (cutaway overview images).
	for spec_test in [
		{"type": "karst_dendritic", "length": 60.0, "size": 4.0, "tag": "small_short"},
		{"type": "karst_dendritic", "length": 250.0, "size": 12.0, "tag": "large_long"},
		{"type": "lava_tube", "length": 70.0, "size": 4.0, "tag": "lava_small"},
		{"type": "lava_tube", "length": 320.0, "size": 14.0, "tag": "lava_large"},
	]:
		cave_type = str(spec_test.type)
		_sync_ui_from_params(true)
		length_val = float(spec_test.length)
		size_val = float(spec_test.size)
		branch_ranges()
		request_generate()
		await _wait_studio_mesh()
		cut_mode = 1
		cut_offset = 0.0
		view_overview(true)
		var ok_shot := await _save_shot(out_dir.path_join("scale_%s.png" % str(spec_test.tag)))
		report.scaling.append({
			"type": cave_type, "length": length_val, "size": size_val,
			"main_length_m": current_cave.main_length_m, "axis_total_m": current_cave.axis_total_m,
			"cavities": current_cave.chamber_count, "stamps": current_cave.stamps,
			"bounds": [current_cave.bounds.size.x, current_cave.bounds.size.y, current_cave.bounds.size.z],
			"shot_ok": ok_shot,
		})

	# Physics/voxel compatibility self-checks on current studio cave.
	var tests := {}
	# (a) Production EarthExcavation network snapshot round-trip: host -> client via join_frames/receive.
	var client_vol = VolScript.new()
	client_vol.use_fast_natural = true
	client_vol.field.grid = vol.field.grid
	client_vol.field.grid_w = vol.field.grid_w
	client_vol.field.grid_h = vol.field.grid_h
	client_vol.field.grid_x0 = vol.field.grid_x0
	client_vol.field.grid_z0 = vol.field.grid_z0
	client_vol.field.grid_step = vol.field.grid_step
	client_vol.field.fast_natural = true
	client_vol.field._sync_grid_ref()
	for pkt in vol.join_frames():
		if not client_vol.receive(pkt):
			tests["replica_accept_all_frames"] = false
			break
	# Poll client async rebuilds triggered by receive.
	var tw0 := Time.get_ticks_msec()
	while not client_vol._jobs.is_empty() and Time.get_ticks_msec() - tw0 < 60000:
		client_vol.poll_jobs()
		await get_tree().process_frame
	tests["replica_checksum_equal"] = (client_vol.checksum == vol.checksum)
	tests["replica_cuts_equal"] = (client_vol.active_cuts == vol.active_cuts)

	# (b) Real simulation dig() into cave floor changes checksum and active_cuts.
	vol._last_ms.clear()
	var target_p: Vector3 = current_cave.main_path[current_cave.main_path.size() / 2]
	var above := target_p + Vector3(0, 3.0, 0)
	var floor_hit: Vector3 = vol.trace(above, Vector3.DOWN, 12.0)
	var stand_feet: Vector3 = floor_hit if floor_hit.is_finite() else target_p
	var pos_inv: Vector3 = vol.map.inverse(stand_feet)
	var row := {"position": {"x": pos_inv.x, "y": pos_inv.y, "z": pos_inv.z}, "orientation_yaw": 0.0, "transport_session_id": "selftest"}
	var old_cuts: int = vol.active_cuts
	var old_checksum: String = vol.checksum
	# Pitch straight down triggers dig() branch forward = -basis.y (downward).
	var dig_pkt: Dictionary = vol.dig("selftest", row, -1.3, 999999)
	tests["dig_accepted"] = dig_pkt.get("mode", "") == "cut"
	tests["dig_cuts_changed"] = vol.active_cuts != old_cuts or vol.checksum != old_checksum

	# (c) Walking physics inside a cave passage on voxel collider.
	cam_mode = "walk"
	cut_mode = 0
	apply_cutaway_visuals()
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	# Set Input action not needed: call player.walk directly with movement vector toward forward path.
	var mid_p: Vector3 = current_cave.main_path[current_cave.main_path.size() / 2]
	place_player_walk(mid_p, current_cave.main_path[mini(current_cave.main_path.size() - 1, current_cave.main_path.size() / 2 + 8)])
	# Let player settle on floor.
	for i in range(20):
		await get_tree().physics_frame
	var start_pos: Vector3 = player.global_position
	# Walk forward via simulated physical forward in player basis: feed input Vector2(0, -1) directly.
	for i in range(90):
		player.walk(Vector2(0.0, -1.0), 1.0 / 60.0, 9.81, false, false, false)
		await get_tree().physics_frame
	var end_pos: Vector3 = player.global_position
	tests["walk_moved_m"] = start_pos.distance_to(end_pos)
	tests["walk_grounded_ok"] = is_finite(end_pos.y) and end_pos.y > current_cave.bounds.position.y - 50.0 and float(tests["walk_moved_m"]) > 0.5
	report.tests = tests
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	player.visible = false
	cam_mode = "orbit"

	# (d) Gallery all 10 types together.
	leave_gallery()
	enter_gallery()
	var tg0 := Time.get_ticks_msec()
	while not gallery_all_ready() and Time.get_ticks_msec() - tg0 < 180000:
		await get_tree().process_frame
	_gallery_frame_all()
	cut_mode = 1
	cut_offset = 0.0
	apply_cutaway_visuals()
	for i in range(8):
		await get_tree().process_frame
	var gshot1 := await _save_shot(out_dir.path_join("gallery_all_10_cutaway.png"))
	_gallery_frame_all()
	cut_mode = 2
	cut_offset = 0.0
	apply_cutaway_visuals()
	for i in range(8):
		await get_tree().process_frame
	await _save_shot(out_dir.path_join("gallery_all_10_plan.png"))
	_gallery_frame_all()
	cut_mode = 0
	apply_cutaway_visuals()
	orbit_dist = 1050.0
	orbit_elev = deg_to_rad(36.0)
	_update_camera_immediate()
	for i in range(8):
		await get_tree().process_frame
	var gshot2 := await _save_shot(out_dir.path_join("gallery_all_10_surface.png"))
	report["gallery"] = {"all_ready": gallery_all_ready(), "cutaway_shot_ok": gshot1, "surface_shot_ok": gshot2, "build_ms": Time.get_ticks_msec() - tg0}

	var f := FileAccess.open(out_dir.path_join("report.json"), FileAccess.WRITE)
	f.store_string(JSON.stringify(report, "  "))
	f.close()
	var pass_ok: bool = report.errors.is_empty() and bool(tests.get("replica_checksum_equal", false)) and bool(tests.get("walk_grounded_ok", false)) and bool(tests.get("dig_accepted", false)) and bool(report.gallery.get("all_ready", false))
	print("CAVE_TOUR_PASS" if pass_ok else "CAVE_TOUR_FAIL")
	client_vol.finish_all_jobs()
	_shutdown_quit(0 if pass_ok else 1)


func _run_gallery_shots(dir: String) -> void:
	DirAccess.make_dir_recursive_absolute(dir)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	enter_gallery()
	var t0 := Time.get_ticks_msec()
	while not gallery_all_ready() and Time.get_ticks_msec() - t0 < 180000:
		await get_tree().process_frame
	_gallery_frame_all()
	cut_mode = 1
	cut_offset = 0.0
	apply_cutaway_visuals()
	for i in range(8):
		await get_tree().process_frame
	camera.force_update_transform()
	await _save_shot(dir.path_join("gallery_cutaway.png"))
	_gallery_frame_all()
	cut_mode = 2
	cut_offset = 0.0
	apply_cutaway_visuals()
	for i in range(8):
		await get_tree().process_frame
	await _save_shot(dir.path_join("gallery_plan.png"))
	_gallery_frame_all()
	cut_mode = 0
	apply_cutaway_visuals()
	orbit_elev = deg_to_rad(40.0)
	orbit_dist = 1200.0
	_update_camera_immediate()
	for i in range(8):
		await get_tree().process_frame
	await _save_shot(dir.path_join("gallery_surface.png"))
	print("GALLERY_SHOTS_DONE all_ready=", gallery_all_ready(), " ms=", Time.get_ticks_msec() - t0)
	_shutdown_quit(0 if gallery_all_ready() else 1)


func _run_quick_shots(dir: String) -> void:
	print("QUICK begin dir=", dir)
	DirAccess.make_dir_recursive_absolute(dir)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	for i in range(20):
		await get_tree().process_frame
	print("QUICK waiting studio mesh busy=", busy_mesh)
	var ok := await _wait_studio_mesh()
	print("QUICK mesh ready ok=", ok, " busy=", busy_mesh)
	cut_mode = 1
	cut_offset = 0.0
	view_overview(true)
	await _save_shot(dir.path_join("quick_cutaway.png"))
	cut_mode = 0
	cut_offset = 0.0
	apply_cutaway_visuals()
	view_entrance(false)
	orbit_dist = 38.0
	orbit_elev = 0.34
	await _save_shot(dir.path_join("quick_entrance.png"))
	view_overview(false)
	cut_mode = 0
	orbit_dist = 190.0
	orbit_elev = 0.52
	orbit_azim = 0.85
	apply_cutaway_visuals()
	await _save_shot(dir.path_join("quick_surface_orbit.png"))
	view_inside_hall()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	await _save_shot(dir.path_join("quick_inside.png"))
	print("QUICK_SHOTS_DONE cuts=", vol.active_cuts, " stamps=", current_cave.stamps, " tris=", vol.last_total_tris, " checksum=", vol.checksum)
	_shutdown_quit(0)


func _shutdown_quit(code: int) -> void:
	set_process(false)
	set_physics_process(false)
	if vol != null:
		vol.finish_all_jobs()
	for plot in gallery_plots:
		if plot.vol != null:
			plot.vol.finish_all_jobs()
	await get_tree().process_frame
	await get_tree().process_frame
	vol = null
	map = null
	current_cave = {}
	gallery_plots.clear()
	for c in get_children():
		if c is Node3D or c is CanvasLayer:
			c.queue_free()
	await get_tree().process_frame
	get_tree().quit(code)


func _run_self_test() -> void:
	# Fast headless verification path.
	var r := {}
	r["generated"] = not current_cave.is_empty()
	r["pages_match_stamps"] = int(vol.active_cuts) == int(current_cave.stamps)
	await _wait_studio_mesh()
	r["mesh_ready"] = not busy_mesh and vol.last_total_tris > 1000
	cut_mode = 1
	apply_cutaway_visuals()
	r["cutaway_applied"] = view.patch_node.visible
	# Type switching builds all 10 without errors.
	var built := 0
	for i in range(10):
		_select_type_index(i)
		await _wait_studio_mesh()
		if not current_cave.is_empty() and vol.last_total_tris > 0:
			built += 1
	r["types_built"] = built
	r["pass"] = bool(r.generated) and bool(r.mesh_ready) and built == 10
	last_self_test = r
	print("CAVE_SELF_TEST ", JSON.stringify(r), " PASS" if r.pass else " FAIL")
	_shutdown_quit(0 if r.pass else 1)
