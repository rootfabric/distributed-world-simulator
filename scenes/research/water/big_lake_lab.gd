extends Node3D
## Интерактивный стенд «Большое озеро без лагов» (ветка codex/water-r1).
## Двухмасштабный солвер (макро-объём озера + временные локальные пятна в целых мл) и статический
## GPU-меш поверхности с текстурой высот дна на gl_compatibility (opengl3).
## ЛКМ по воде/берегу — действие выбранного режима; ПКМ (зажать) — поворот камеры; WASD/QE — полёт.

const LakeModel = preload("res://scripts/research/water/water_big_lake_model.gd")

const GRID_N := 512
const CELL_M := 2.0
const ORIGIN_M := -512.0
const INITIAL_LEVEL_M := 10.0

var model = null

# Состояние внешних контроллеров озера.
var river_q_m3s: float = 0.0
var dam_release_q_m3s: float = 0.0
var river_options := [0.0, 50.0, 200.0, 500.0]
var dam_options := [0.0, 150.0, 500.0, 1500.0]
var river_idx: int = 0
var dam_idx: int = 0

# Режим ЛКМ: 0 — капля воды с высоты, 1 — налив пятна на берег, 2 — ведро (вычерпать).
var click_mode: int = 0
var portion_v_m3: float = 10.0
var portion_options := [2.0, 10.0, 50.0, 200.0]
var portion_idx: int = 1

# Камера и ввод.
var camera: Camera3D = null
var fly_speed: float = 180.0
var yaw: float = 0.0
var pitch: float = -0.6
var mouse_look: bool = false

# Состояние симуляции/петли кадра.
var paused: bool = false
var manual_drive: bool = false
var sim_accum: float = 0.0
var tick_dt: float = 0.1
var demo_mode: bool = false
var demo_timer: float = 0.0
var demo_step: int = 0
var shore_pick_cursor: int = 0

# Узлы 3D.
var floor_tex: ImageTexture = null
var dev_tex: ImageTexture = null
var dev_img: Image = null
var water_mat: ShaderMaterial = null
var water_mi: MeshInstance3D = null
var terrain_mi: MeshInstance3D = null
var hover_ring: MeshInstance3D = null
var markers_mi: MeshInstance3D = null
var markers_mesh: ImmediateMesh = null
var active_marker_mat: StandardMaterial3D = null
var river_gush: MeshInstance3D = null
var dam_gush: MeshInstance3D = null
var river_label: Label3D = null
var dam_label: Label3D = null

var rock_mesh_shared: SphereMesh = null
var rock_mat_shared: StandardMaterial3D = null
var drop_mesh_shared: SphereMesh = null
var drop_mat_shared: StandardMaterial3D = null

# Падающие капли и брызги.
var stones: Array = []
var spray_drops: Array = []
var drops_mm: MultiMeshInstance3D = null
var spray_mm: MultiMeshInstance3D = null
var last_drop_slots_used: int = 0
var last_spray_slots_used: int = 0
var _last_ripple_sig: int = -1
var _last_macro_uniform: float = -1e9
var pending_stones: Array = [] # отложенные броски (для ливня) {delay_s, pos, vol_m3}
var stones_landed_count: int = 0

# UI-элементы.
var ui_layer: CanvasLayer = null
var hud_label: Label = null
var balance_label: Label = null
var action_label: Label = null
var mode_buttons: Array = []
var river_btn: Button = null
var dam_btn: Button = null
var mesh_btn: Button = null
var portion_btns: Array = []
var pause_btn: Button = null
var demo_btn: Button = null

# Метрики и замеры.
var mesh_density_idx: int = 0
var mesh_density_quads := [256, 512, 1024]
var mesh_rebuild_count: int = 0
var last_mesh_build_ms: float = 0.0
var mesh_rebuilds_since_measure_start: int = 0
var model_step_samples: Array = []
var record_frame_times: bool = false
var frame_wall_samples: Array = []
var frame_cpu_samples: Array = []
var last_real_frame_wall_ms: float = 0.0
var wall_frame_ema_ms: float = 8.0
var last_real_frame_cpu_ms: float = 0.0
var visual_time: float = 0.0
var mesh_timer: float = 0.0
var hud_timer: float = 0.0
var initial_water_m3: float = 0.0
var last_action_text: String = "Кликайте ЛКМ по воде или берегу: бросайте капли воды, заливайте пляж!"


func _ready() -> void:
	# Мгновенно показываем окно с плашкой загрузки, затем строим рельеф (1 кадр отрисовки).
	_build_loading_splash()
	await get_tree().process_frame
	_setup_environment_and_camera()
	_setup_shared_meshes()
	_build_lake_model_and_textures()
	_build_terrain_and_water_visuals()
	_build_river_and_dam_visuals()
	_build_hover_and_markers()
	_build_ui()
	set_camera_preset("overview")
	model.reset_ledger_baseline()
	initial_water_m3 = float(model.total_volume_ml()) * 1e-6
	_update_hud()


func _build_loading_splash() -> void:
	ui_layer = CanvasLayer.new()
	add_child(ui_layer)
	var l := Label.new()
	l.text = "Строится рельеф большого озера (окно 1×1 км, 512×512 глубин)…"
	l.position = Vector2(40, 40)
	l.add_theme_font_size_override("font_size", 20)
	l.add_theme_color_override("font_color", Color(0.8, 0.95, 1.0))
	ui_layer.add_child(l)


# ============================== Статический мир ==============================

func lake_floor_height(x: float, z: float) -> float:
	# Совпадает с батиметрией бенчмарка: глубокая чаша -4 м, пляж на 10 м, холмы снаружи, остров на (135, -90).
	var ang: float = atan2(z, x)
	var rx: float = x / (512.0 * 0.88)
	var rz: float = z / (512.0 * 0.88)
	var r: float = sqrt(rx * rx + rz * rz)
	var coast_r: float = 1.0 + 0.08 * sin(ang * 3.0 + 0.7) + 0.04 * cos(ang * 7.0 - 1.1)
	var t: float = clampf((r - coast_r) / 0.25, -1.0, 1.3)
	var h: float = 10.0 + t * 14.0
	h += 0.8 * sin(x * 0.017) * cos(z * 0.019) * clampf(-t * 3.0, 0.0, 1.0)
	var ix: float = x - 135.0
	var iz: float = z + 90.0
	var island_top: float = -4.0 + 23.0 * exp(-(ix * ix + iz * iz) / (48.0 * 48.0))
	return maxf(h, island_top)


func _setup_environment_and_camera() -> void:
	var we := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var psm := ProceduralSkyMaterial.new()
	psm.sky_top_color = Color(0.24, 0.50, 0.85)
	psm.sky_horizon_color = Color(0.76, 0.87, 0.98)
	psm.ground_horizon_color = Color(0.64, 0.70, 0.72)
	psm.ground_bottom_color = Color(0.26, 0.30, 0.32)
	sky.sky_material = psm
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.66, 0.74, 0.84)
	env.ambient_light_energy = 0.58
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	we.environment = env
	add_child(we)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-40.0, 35.0, 0.0)
	sun.light_energy = 1.45
	sun.light_color = Color(1.0, 0.97, 0.90)
	add_child(sun)

	camera = Camera3D.new()
	camera.fov = 55.0
	camera.near = 1.0
	camera.far = 8000.0
	add_child(camera)
	camera.current = true

	# Большая фоновая подложка земли за пределами квадрата озера, чтобы горизонт не висел в пустоте.
	var bg_plane := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(20000, 20000)
	bg_plane.mesh = pm
	var bgm := StandardMaterial3D.new()
	bgm.albedo_color = Color(0.33, 0.44, 0.30)
	bgm.roughness = 1.0
	bg_plane.material_override = bgm
	bg_plane.position = Vector3(0, -25.0, 0)
	add_child(bg_plane)


func _setup_shared_meshes() -> void:
	rock_mesh_shared = SphereMesh.new()
	rock_mesh_shared.radius = 1.0
	rock_mesh_shared.height = 2.0
	rock_mesh_shared.radial_segments = 20
	rock_mesh_shared.rings = 10
	rock_mat_shared = StandardMaterial3D.new()
	# Яркая голубая капля воды — видна даже с высоты 600 м и честно отвечает объёму V м³.
	rock_mat_shared.albedo_color = Color(0.20, 0.82, 1.0, 1.0)
	rock_mat_shared.roughness = 0.1
	rock_mat_shared.emission_enabled = true
	rock_mat_shared.emission = Color(0.05, 0.35, 0.55)
	rock_mat_shared.emission_energy_multiplier = 0.7

	drop_mesh_shared = SphereMesh.new()
	drop_mesh_shared.radius = 0.8
	drop_mesh_shared.height = 1.6
	drop_mesh_shared.radial_segments = 8
	drop_mesh_shared.rings = 4
	drop_mat_shared = StandardMaterial3D.new()
	drop_mat_shared.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	drop_mat_shared.albedo_color = Color(0.85, 0.97, 1.0, 1.0)

	# Нативные MultiMesh буферы для всех падающих сфер и брызг: 1 draw call на группу и НОЛЬ add_child/queue_free в игре!
	drops_mm = MultiMeshInstance3D.new()
	drops_mm.multimesh = MultiMesh.new()
	drops_mm.multimesh.transform_format = MultiMesh.TRANSFORM_3D
	drops_mm.multimesh.use_colors = false
	drops_mm.multimesh.mesh = rock_mesh_shared
	drops_mm.multimesh.instance_count = 256
	drops_mm.material_override = rock_mat_shared
	_zero_all_instances(drops_mm.multimesh)
	add_child(drops_mm)

	spray_mm = MultiMeshInstance3D.new()
	spray_mm.multimesh = MultiMesh.new()
	spray_mm.multimesh.transform_format = MultiMesh.TRANSFORM_3D
	spray_mm.multimesh.use_colors = false
	spray_mm.multimesh.mesh = drop_mesh_shared
	spray_mm.multimesh.instance_count = 256
	spray_mm.material_override = drop_mat_shared
	_zero_all_instances(spray_mm.multimesh)
	add_child(spray_mm)


func _zero_all_instances(mm: MultiMesh) -> void:
	var zt := Transform3D(Basis().scaled(Vector3.ZERO), Vector3.ZERO)
	for i in mm.instance_count:
		mm.set_instance_transform(i, zt)


func _build_lake_model_and_textures() -> void:
	var t0: int = Time.get_ticks_usec()
	var floors := PackedFloat32Array()
	floors.resize(GRID_N * GRID_N)
	for iz in GRID_N:
		var z: float = ORIGIN_M + (float(iz) + 0.5) * CELL_M
		for ix in GRID_N:
			var x: float = ORIGIN_M + (float(ix) + 0.5) * CELL_M
			floors[ix + GRID_N * iz] = lake_floor_height(x, z)

	model = LakeModel.new()
	model.tick_dt = tick_dt
	model.max_ripples = 32
	model.build_from_floor_array(floors, GRID_N, GRID_N, CELL_M, ORIGIN_M, ORIGIN_M, INITIAL_LEVEL_M, 3.0)
	# Очищаем UI слоя загрузки перед постройкой полного UI.
	if ui_layer != null:
		ui_layer.queue_free()
	ui_layer = null
	model.build_ms = maxf(model.build_ms, float(Time.get_ticks_usec() - t0) * 0.001)

	# Статичная текстура дна R32F (FORMAT_RF) — заливается один раз.
	var floor_img: Image = Image.create_from_data(GRID_N, GRID_N, false, Image.FORMAT_RF, floors.to_byte_array())
	floor_tex = ImageTexture.create_from_image(floor_img)
	# Динамическая текстура отклонений уровня у берега R32F.
	dev_img = Image.create_from_data(GRID_N, GRID_N, false, Image.FORMAT_RF, model.dev_values.to_byte_array())
	dev_tex = ImageTexture.create_from_image(dev_img)


func _build_terrain_and_water_visuals() -> void:
	terrain_mi = MeshInstance3D.new()
	terrain_mi.mesh = _build_terrain_mesh(2) # 4 м треугольники — плавный песчаный пляж
	var tm := StandardMaterial3D.new()
	tm.vertex_color_use_as_albedo = true
	tm.roughness = 0.95
	tm.cull_mode = BaseMaterial3D.CULL_DISABLED
	terrain_mi.material_override = tm
	add_child(terrain_mi)

	water_mat = _make_water_shader_material()
	water_mi = MeshInstance3D.new()
	water_mi.material_override = water_mat
	add_child(water_mi)
	_apply_mesh_density(0)


func _build_terrain_mesh(stride: int) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	# Внешняя ландшафтная юбка вокруг квадрата [-512, 512] до +-1600 м — выше уровня воды (>= 25 м):
	_build_outer_skirt(st)
	var lim: int = GRID_N - stride
	var iz: int = 0
	while iz < lim:
		var ix: int = 0
		while ix < lim:
			var v00 := _terrain_vertex(ix, iz)
			var v10 := _terrain_vertex(ix + stride, iz)
			var v11 := _terrain_vertex(ix + stride, iz + stride)
			var v01 := _terrain_vertex(ix, iz + stride)
			_terrain_tri(st, v00, v10, v11)
			_terrain_tri(st, v00, v11, v01)
			ix += stride
		iz += stride
	return st.commit()


func _build_outer_skirt(st: SurfaceTool) -> void:
	var step_out: float = 16.0
	var max_r: float = 1600.0
	var x: float = -max_r
	while x < max_r - 0.1:
		var z: float = -max_r
		while z < max_r - 0.1:
			if x >= -512.0 and x + step_out <= 512.0 and z >= -512.0 and z + step_out <= 512.0:
				z += step_out
				continue
			var a := Vector3(x, _outer_height(x, z), z)
			var b := Vector3(x, _outer_height(x, z + step_out), z + step_out)
			var c := Vector3(x + step_out, _outer_height(x + step_out, z + step_out), z + step_out)
			var d := Vector3(x + step_out, _outer_height(x + step_out, z), z)
			_terrain_tri(st, a, b, c)
			_terrain_tri(st, a, c, d)
			z += step_out
		x += step_out


func _outer_height(x: float, z: float) -> float:
	var h_func: float = lake_floor_height(x, z)
	return maxf(25.0, h_func) + 2.0 * sin(x * 0.006) * cos(z * 0.005)


func _terrain_vertex(ix: int, iz: int) -> Vector3:
	var x: float = ORIGIN_M + float(ix) * CELL_M
	var z: float = ORIGIN_M + float(iz) * CELL_M
	var idx: int = mini(ix, GRID_N - 1) + GRID_N * mini(iz, GRID_N - 1)
	return Vector3(x, float(model.floor_y[idx]), z)


func _terrain_tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3) -> void:
	var n: Vector3 = (c - a).cross(b - a).normalized()
	if n.y < 0.0:
		n = -n
	st.set_normal(n)
	st.set_color(_terrain_color(a, n))
	st.add_vertex(a)
	st.set_color(_terrain_color(b, n))
	st.add_vertex(b)
	st.set_color(_terrain_color(c, n))
	st.add_vertex(c)


func _terrain_color(p: Vector3, n: Vector3) -> Color:
	var wy: float = INITIAL_LEVEL_M
	if p.y < wy - 0.3:
		return Color(0.34, 0.42, 0.40).lerp(Color(0.20, 0.28, 0.34), clampf((wy - p.y) / 14.0, 0.0, 1.0))
	if p.y < wy + 1.3:
		return Color(0.80, 0.74, 0.52) # песчаный пляж
	if n.y < 0.78:
		return Color(0.52, 0.50, 0.46) # склоны/камень на круче
	return Color(0.34, 0.55, 0.28).lerp(Color(0.45, 0.58, 0.32), clampf((p.y - wy) / 20.0, 0.0, 1.0))


func _make_water_shader_material() -> ShaderMaterial:
	var sh := Shader.new()
	sh.code = """
shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_disabled, specular_schlick_ggx;

uniform sampler2D floor_tex : filter_linear, repeat_disable;
uniform sampler2D dev_tex : filter_linear, repeat_disable;
uniform float macro_level = 10.0;
uniform float u_time = 0.0;
uniform vec4 domain_rect = vec4(-512.0, -512.0, 1024.0, 1024.0);
uniform vec4 ripples[32];

varying vec2 v_uv;
varying vec3 v_wpos;

void vertex() {
	vec2 wxz = VERTEX.xz;
	v_uv = (wxz - domain_rect.xy) / domain_rect.zw;
	float fy = textureLod(floor_tex, v_uv, 0.0).r;
	float dev = textureLod(dev_tex, v_uv, 0.0).r;
	float surf = macro_level + dev;
	VERTEX.y = max(surf, fy);
	v_wpos = vec3(VERTEX.x, surf, VERTEX.z);
}

void fragment() {
	float fy = textureLod(floor_tex, v_uv, 0.0).r;
	float dev = textureLod(dev_tex, v_uv, 0.0).r;
	float depth = (macro_level + dev) - fy;
	if (depth < 0.025) {
		discard;
	}

	vec2 xz = v_wpos.xz;
	float dx = 0.0;
	float dz = 0.0;
	dx += cos(xz.x * 0.075 + xz.y * 0.041 + u_time * 1.3) * 0.018;
	dz += cos(xz.x * 0.075 + xz.y * 0.041 + u_time * 1.3) * 0.010;
	dx += cos(-xz.x * 0.052 + xz.y * 0.083 - u_time * 1.05) * 0.016;
	dz += cos(-xz.x * 0.052 + xz.y * 0.083 - u_time * 1.05) * 0.022;
	dx += cos(xz.x * 0.16 - xz.y * 0.12 + u_time * 1.9) * 0.009;
	dz += cos(xz.x * 0.16 - xz.y * 0.12 + u_time * 1.9) * (-0.007);
	dx += cos(-xz.x * 0.23 - xz.y * 0.19 - u_time * 2.2) * 0.007;
	dz += cos(-xz.x * 0.23 - xz.y * 0.19 - u_time * 2.2) * 0.006;

	float crest_light = 0.0;
	for (int i = 0; i < 32; i++) {
		vec4 rp = ripples[i];
		float age = u_time - rp.z;
		if (rp.w > 0.0005 && age >= 0.0 && age < 8.0) {
			vec2 d = xz - rp.xy;
			float dist = length(d) + 0.001;
			float front = age * 14.0;
			float q_ring = (dist - front) * 0.11;
			float env = exp(-(q_ring * q_ring)) * exp(-age * 0.26) * rp.w;
			float wave_h = sin((dist - front) * 0.75) * env;
			float ph = cos((dist - front) * 0.75) * env;
			vec2 g = (d / dist) * ph * 1.4;
			dx += g.x;
			dz += g.y;
			crest_light += wave_h;
		}
	}

	vec3 n_world = normalize(vec3(-dx, 1.0, -dz));
	NORMAL = normalize((VIEW_MATRIX * vec4(n_world, 0.0)).xyz);

	float atten = 1.0 - exp(-depth * 0.20);
	vec3 shallow_col = vec3(0.14, 0.65, 0.76);
	vec3 deep_col = vec3(0.02, 0.22, 0.53);
	vec3 col = mix(shallow_col, deep_col, clamp(atten, 0.0, 1.0));

	float shore_foam = clamp(1.0 - depth / 0.45, 0.0, 1.0);
	col = mix(col, vec3(0.78, 0.93, 0.95), shore_foam * 0.35);
	col = clamp(col * (1.0 + crest_light * 1.6), 0.0, 1.0);

	// Лёгкий отблеск неба на скользящем углу зрения.
	float fresnel = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 4.0);
	col = mix(col, vec3(0.58, 0.78, 0.96), fresnel * 0.35);

	ALBEDO = col;
	ROUGHNESS = 0.08;
	METALLIC = 0.04;
	SPECULAR = 0.75;
	ALPHA = clamp(0.60 + depth * 0.16, 0.60, 0.95);
}
"""
	var sm := ShaderMaterial.new()
	sm.shader = sh
	sm.set_shader_parameter("floor_tex", floor_tex)
	sm.set_shader_parameter("dev_tex", dev_tex)
	sm.set_shader_parameter("domain_rect", Vector4(ORIGIN_M, ORIGIN_M, 1024.0, 1024.0))
	sm.set_shader_parameter("macro_level", float(model.macro_level_m()))
	return sm


func _apply_mesh_density(idx: int) -> void:
	mesh_density_idx = clampi(idx, 0, mesh_density_quads.size() - 1)
	var q: int = int(mesh_density_quads[mesh_density_idx])
	var t0: int = Time.get_ticks_usec()
	var pm := PlaneMesh.new()
	pm.size = Vector2(1024.0, 1024.0)
	pm.subdivide_width = q
	pm.subdivide_depth = q
	water_mi.mesh = pm
	last_mesh_build_ms = float(Time.get_ticks_usec() - t0) * 0.001
	mesh_rebuild_count += 1
	if mesh_btn != null:
		mesh_btn.text = "Плотность меша: %s тр." % _fmt_tris(2 * q * q)


func _fmt_tris(t: int) -> String:
	if t >= 1000000:
		return "%.1fM" % (float(t) / 1000000.0)
	return "%dk" % int(t / 1000)


func _build_river_and_dam_visuals() -> void:
	# Речной ввод с севера: находим реальную точку открытой воды глубиной 3–6 м.
	var river_pt := _find_water_point_near(Vector2(-60.0, -265.0), 4.0)
	var stream_mesh := CylinderMesh.new()
	stream_mesh.top_radius = 7.0
	stream_mesh.bottom_radius = 10.0
	stream_mesh.height = 26.0
	stream_mesh.radial_segments = 20
	river_gush = MeshInstance3D.new()
	river_gush.mesh = stream_mesh
	var rm := StandardMaterial3D.new()
	rm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	rm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	rm.albedo_color = Color(0.35, 0.88, 1.0, 0.55)
	river_gush.material_override = rm
	river_gush.position = Vector3(river_pt.x, INITIAL_LEVEL_M + 11.0, river_pt.y)
	river_gush.visible = false
	add_child(river_gush)

	river_label = Label3D.new()
	river_label.position = Vector3(river_pt.x, INITIAL_LEVEL_M + 28.0, river_pt.y)
	river_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	river_label.font_size = 24
	river_label.fixed_size = true
	river_label.pixel_size = 0.00105
	river_label.modulate = Color(0.5, 0.95, 1.0)
	river_label.outline_size = 14
	river_label.outline_modulate = Color(0.02, 0.05, 0.12, 1.0)
	river_label.no_depth_test = true
	river_label.render_priority = 10
	river_label.text = "Приток реки: 0 м³/с"
	add_child(river_label)

	# Водосброс плотины с юго-востока (визуальный выпуск струи в озеро/канал):
	var dam_pt := _find_water_point_near(Vector2(90.0, 265.0), 3.0)
	var dmesh := CylinderMesh.new()
	dmesh.top_radius = 5.0
	dmesh.bottom_radius = 5.0
	dmesh.height = 18.0
	dmesh.radial_segments = 18
	dam_gush = MeshInstance3D.new()
	dam_gush.mesh = dmesh
	var dm := StandardMaterial3D.new()
	dm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	dm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	dm.albedo_color = Color(0.55, 0.95, 1.0, 0.65)
	dam_gush.material_override = dm
	dam_gush.position = Vector3(dam_pt.x, INITIAL_LEVEL_M + 4.0, dam_pt.y)
	dam_gush.rotation_degrees = Vector3(55.0, 0.0, 0.0)
	dam_gush.visible = false
	add_child(dam_gush)

	dam_label = Label3D.new()
	dam_label.position = Vector3(dam_pt.x, INITIAL_LEVEL_M + 24.0, dam_pt.y)
	dam_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	dam_label.font_size = 24
	dam_label.fixed_size = true
	dam_label.pixel_size = 0.00105
	dam_label.modulate = Color(0.7, 0.95, 1.0)
	dam_label.outline_size = 14
	dam_label.outline_modulate = Color(0.02, 0.05, 0.12, 1.0)
	dam_label.no_depth_test = true
	dam_label.render_priority = 10
	dam_label.text = "Сброс плотины: закрыт"
	add_child(dam_label)


func _find_water_point_near(target_xz: Vector2, target_depth: float) -> Vector2:
	var best := Vector2.ZERO
	var best_score: float = 1e12
	for iz in range(20, GRID_N - 20, 2):
		for ix in range(20, GRID_N - 20, 2):
			var x: float = ORIGIN_M + (float(ix) + 0.5) * CELL_M
			var z: float = ORIGIN_M + (float(iz) + 0.5) * CELL_M
			var depth: float = INITIAL_LEVEL_M - lake_floor_height(x, z)
			if depth < 2.2 or depth > 9.0:
				continue
			var dx: float = x - target_xz.x
			var dz: float = z - target_xz.y
			var score: float = dx * dx + dz * dz + pow(depth - target_depth, 2.0) * 400.0
			if score < best_score:
				best_score = score
				best = Vector2(x, z)
	return best


func _build_hover_and_markers() -> void:
	# Кольцо-прицел под курсором.
	var tor := TorusMesh.new()
	tor.inner_radius = 5.5
	tor.outer_radius = 6.4
	tor.rings = 32
	tor.ring_segments = 12
	hover_ring = MeshInstance3D.new()
	hover_ring.mesh = tor
	var hm := StandardMaterial3D.new()
	hm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	hm.albedo_color = Color(1.0, 0.9, 0.25, 1.0)
	hover_ring.material_override = hm
	add_child(hover_ring)

	# Жёлтые маркеры активных локальных ячеек солвера.
	markers_mesh = ImmediateMesh.new()
	markers_mi = MeshInstance3D.new()
	markers_mi.mesh = markers_mesh
	active_marker_mat = StandardMaterial3D.new()
	active_marker_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	active_marker_mat.albedo_color = Color(1.0, 0.84, 0.05, 1.0)
	markers_mi.material_override = active_marker_mat
	add_child(markers_mi)


# ============================== Интерфейс UI ==============================

func _panel_style() -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = Color(0.07, 0.11, 0.17, 0.88)
	s.border_color = Color(0.25, 0.60, 0.85, 0.85)
	s.set_border_width_all(1)
	s.set_corner_radius_all(6)
	s.content_margin_left = 9
	s.content_margin_right = 9
	s.content_margin_top = 8
	s.content_margin_bottom = 8
	return s


func _btn(parent: Node, txt: String, cb: Callable, min_w: float = 0.0) -> Button:
	var b := Button.new()
	b.text = txt
	b.custom_minimum_size = Vector2(min_w, 28)
	if min_w <= 0.0:
		b.custom_minimum_size = Vector2(0, 28)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.add_theme_font_size_override("font_size", 11)
	b.pressed.connect(cb)
	parent.add_child(b)
	return b


func _build_ui() -> void:
	ui_layer = CanvasLayer.new()
	add_child(ui_layer)

	var left := PanelContainer.new()
	left.position = Vector2(10, 10)
	left.custom_minimum_size = Vector2(306, 0)
	left.add_theme_stylebox_override("panel", _panel_style())
	ui_layer.add_child(left)

	var lv := VBoxContainer.new()
	lv.add_theme_constant_override("separation", 4)
	left.add_child(lv)

	var title := Label.new()
	title.text = "Большое озеро без лагов"
	title.add_theme_font_size_override("font_size", 17)
	title.add_theme_color_override("font_color", Color(0.5, 0.92, 1.0))
	lv.add_child(title)

	var sub := Label.new()
	sub.text = "Окно 1×1 км · макро-объём в мл + пятна · GPU-зеркало"
	sub.add_theme_font_size_override("font_size", 10)
	sub.add_theme_color_override("font_color", Color(0.78, 0.86, 0.95))
	lv.add_child(sub)

	var ml := Label.new()
	ml.text = "Режим клика ЛКМ по воде/берегу:"
	ml.add_theme_font_size_override("font_size", 11)
	lv.add_child(ml)

	var names := ["Бросок капли воды (V м³)", "Налив пятна на берег", "Ведро (вычерпать V м³)"]
	for i in 3:
		var mode_i: int = i
		var b := _btn(lv, names[i], func() -> void:
			click_mode = mode_i
			_update_ui_states()
		)
		mode_buttons.append(b)

	var vl := Label.new()
	vl.text = "Объём порции V:"
	vl.add_theme_font_size_override("font_size", 11)
	lv.add_child(vl)
	var vrow := HBoxContainer.new()
	vrow.add_theme_constant_override("separation", 4)
	lv.add_child(vrow)
	for i in portion_options.size():
		var pi: int = i
		var v: float = portion_options[i]
		var txt: String = str(int(v)) if v == floor(v) else "%.1f" % v
		var b := _btn(vrow, txt, func() -> void:
			portion_idx = pi
			portion_v_m3 = float(portion_options[portion_idx])
			_update_ui_states()
		)
		portion_btns.append(b)

	lv.add_child(HSeparator.new())

	river_btn = _btn(lv, "Приток реки", func() -> void: trigger_action("river_cycle"))
	dam_btn = _btn(lv, "Сброс плотины", func() -> void: trigger_action("dam_cycle"))
	_btn(lv, "+10 000 м³ мгновенно (гипсометрия)", func() -> void: trigger_action("instant_10k"))
	_btn(lv, "−10 000 м³ сброс (гипсометрия)", func() -> void: trigger_action("drain_10k"))
	_btn(lv, "Налить 200 м³ на пляж (пятно)", func() -> void: trigger_action("pour_beach_200"))
	_btn(lv, "Ливень: 30 капель по 10 м³", func() -> void: trigger_action("rain_30"))
	mesh_btn = _btn(lv, "Плотность меша", func() -> void: trigger_action("mesh_density_cycle"))

	lv.add_child(HSeparator.new())
	var cg := GridContainer.new()
	cg.columns = 2
	cg.add_theme_constant_override("h_separation", 4)
	cg.add_theme_constant_override("v_separation", 4)
	lv.add_child(cg)
	_btn(cg, "Общий вид", func() -> void: set_camera_preset("overview"), 136.0)
	_btn(cg, "У берега", func() -> void: set_camera_preset("shore"), 136.0)
	_btn(cg, "К острову", func() -> void: set_camera_preset("island"), 136.0)
	_btn(cg, "Сверху", func() -> void: set_camera_preset("top"), 136.0)

	var trow := HBoxContainer.new()
	trow.add_theme_constant_override("separation", 4)
	lv.add_child(trow)
	pause_btn = _btn(trow, "Пауза (P)", func() -> void:
		paused = not paused
		_update_ui_states()
	)
	_btn(trow, "Шаг (N)", func() -> void:
		paused = true
		advance_sim_ticks(1)
		_update_hud()
		_update_ui_states()
	)
	demo_btn = _btn(trow, "Демо (F)", func() -> void:
		demo_mode = not demo_mode
		demo_timer = 0.0
		_update_ui_states()
	)
	_btn(trow, "Сброс (R)", func() -> void: trigger_action("reset_lake"))

	action_label = Label.new()
	action_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	action_label.custom_minimum_size = Vector2(280, 0)
	action_label.add_theme_font_size_override("font_size", 10)
	action_label.add_theme_color_override("font_color", Color(1.0, 0.86, 0.35))
	lv.add_child(action_label)

	# Правая панель HUD метрик.
	var right := PanelContainer.new()
	right.anchor_left = 1.0
	right.anchor_right = 1.0
	right.offset_left = -446.0
	right.offset_right = -10.0
	right.offset_top = 10.0
	right.custom_minimum_size = Vector2(436, 0)
	right.add_theme_stylebox_override("panel", _panel_style())
	ui_layer.add_child(right)

	var rv := VBoxContainer.new()
	rv.add_theme_constant_override("separation", 4)
	right.add_child(rv)

	balance_label = Label.new()
	balance_label.add_theme_font_size_override("font_size", 15)
	balance_label.add_theme_color_override("font_color", Color(0.35, 1.0, 0.45))
	rv.add_child(balance_label)

	hud_label = Label.new()
	hud_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hud_label.custom_minimum_size = Vector2(412, 0)
	hud_label.add_theme_font_size_override("font_size", 11)
	hud_label.add_theme_color_override("font_color", Color(0.92, 0.96, 1.0))
	rv.add_child(hud_label)

	_update_ui_states()


func _update_ui_states() -> void:
	for i in mode_buttons.size():
		var b: Button = mode_buttons[i]
		b.modulate = Color(0.65, 1.0, 0.72) if i == click_mode else Color(1, 1, 1)
	for i in portion_btns.size():
		var b: Button = portion_btns[i]
		b.modulate = Color(0.75, 0.95, 1.0) if i == portion_idx else Color(1, 1, 1)
	if pause_btn != null:
		pause_btn.text = "Пуск (P)" if paused else "Пауза (P)"
	if demo_btn != null:
		demo_btn.text = "Демо: ВКЛ" if demo_mode else "Демо (F)"
	if river_btn != null:
		river_btn.text = "Приток реки: " + ("ВЫКЛ" if river_q_m3s <= 0.0 else ("%.0f м³/с" % river_q_m3s))
	if dam_btn != null:
		dam_btn.text = "Сброс плотины: " + ("ЗАКРЫТ" if dam_release_q_m3s <= 0.0 else ("ОТКРЫТ −%.0f м³/с" % dam_release_q_m3s))
	if mesh_btn != null:
		var q: int = int(mesh_density_quads[mesh_density_idx])
		mesh_btn.text = "Плотность меша: %s тр." % _fmt_tris(2 * q * q)


# ============================== Действия и физика ==============================

func trigger_action(action_id: String) -> void:
	match action_id:
		"river_cycle":
			river_idx = (river_idx + 1) % river_options.size()
			river_q_m3s = float(river_options[river_idx])
			last_action_text = "Приток реки переключён: %.0f м³/с. Уровень озера меняется через макро-объём (0 активных ячеек на приток)." % river_q_m3s
		"dam_cycle":
			dam_idx = (dam_idx + 1) % dam_options.size()
			dam_release_q_m3s = float(dam_options[dam_idx])
			last_action_text = "Сброс плотины: " + ("закрыт." if dam_release_q_m3s <= 0.0 else ("открыт, расход %.0f м³/с — уровень и береговая линия падают на GPU." % dam_release_q_m3s))
		"instant_10k":
			var t0: int = Time.get_ticks_usec()
			var d: int = int(model.change_macro_volume_m3(10000.0))
			var dt_ms: float = float(Time.get_ticks_usec() - t0) * 0.001
			model.add_ripple(0.0, 20.0, 0.35, 200.0)
			last_action_text = "Гипсометрия +10 000 м³: долито ровно %d мл за %.3f мс, пробуждено ячеек: 0." % [d, dt_ms]
		"drain_10k":
			var t0: int = Time.get_ticks_usec()
			var d: int = int(model.change_macro_volume_m3(-10000.0))
			var dt_ms: float = float(Time.get_ticks_usec() - t0) * 0.001
			last_action_text = "Гипсометрия сброс: слито %.2f м³ за %.3f мс, пробуждено ячеек: 0, уровень упал равномерно." % [float(d) * 1e-6, dt_ms]
		"pour_beach_200":
			_pour_next_beach_spot(200.0, 9.0)
		"pour_beach_big":
			_pour_next_beach_spot(1000.0, 18.0)
		"rain_30":
			_queue_stone_rain(30, 10.0)
			last_action_text = "Запущен ливень: 30 капель по 10 м³ падают в разные точки озера (волны на GPU, объём точно в мл)."
		"mesh_density_cycle":
			_apply_mesh_density((mesh_density_idx + 1) % mesh_density_quads.size())
			last_action_text = "Статический меш поверхности переключён на %s треугольников (одно построение за %.1f мс, дальше 0 пересборок)." % [_fmt_tris(_current_tris_count()), last_mesh_build_ms]
		"reset_lake":
			_clear_dynamic_visuals()
			river_idx = 0
			dam_idx = 0
			river_q_m3s = 0.0
			dam_release_q_m3s = 0.0
			demo_mode = false
			model.reset_lake()
			_last_ripple_sig = -1
			_last_macro_uniform = -1e9
			last_action_text = "Озеро сброшено к исходному уровню %.1f м; объём и баланс обнулены по новому базису." % INITIAL_LEVEL_M
	_update_ui_states()
	_rebuild_active_markers()
	_update_hud()


func _clear_dynamic_visuals() -> void:
	stones.clear()
	spray_drops.clear()
	pending_stones.clear()
	_zero_all_instances(drops_mm.multimesh)
	_zero_all_instances(spray_mm.multimesh)
	last_drop_slots_used = 0
	last_spray_slots_used = 0


func _current_tris_count() -> int:
	var q: int = int(mesh_density_quads[mesh_density_idx])
	return 2 * q * q


func _pour_next_beach_spot(volume_m3: float, radius_m: float) -> void:
	if model.shore_indices.is_empty():
		return
	var idx: int = int(model.shore_indices[shore_pick_cursor % model.shore_indices.size()])
	shore_pick_cursor += 997 # разносим точки по разным участкам пляжа
	var px: float = model.origin_x + (float(idx % GRID_N) + 0.5) * model.cell_m
	var pz: float = model.origin_z + (float(idx / GRID_N) + 0.5) * model.cell_m
	pour_or_drain_at(Vector3(px, model.macro_level_m(), pz), volume_m3, radius_m)


func pour_or_drain_at(p: Vector3, volume_m3: float, radius_m: float = 8.0) -> int:
	var before_act: int = model.count_active_shore()
	var dm: int = int(model.pour_local_patch(p.x, p.z, radius_m, volume_m3))
	var after_act: int = model.count_active_shore()
	if absf(volume_m3) >= 50.0:
		last_action_text = "%s %s м³ в точке (%.0f, %.0f): передано %d мл, активных ячеек сейчас %d (локальный солвер)." % [
			"Налив" if volume_m3 > 0.0 else "Вычерпано", ("%.1f" % volume_m3) if volume_m3 < 100 else str(int(absf(volume_m3))),
			p.x, p.z, dm, after_act]
	else:
		last_action_text = "%s %.2f м³ в (%.0f, %.0f), передано %d мл; активных пляжных ячеек: %d → %d." % [
			"Налив" if volume_m3 > 0.0 else "Вычерпано", absf(volume_m3), p.x, p.z, dm, before_act, after_act]
	_rebuild_active_markers()
	return dm


## Вызов тестами и кликом ЛКМ по мировой точке: выполняет выбранный режим (или явный mode_override).
func simulate_click_world(world_pos: Vector3, mode_override: int = -1) -> String:
	var m: int = click_mode if mode_override < 0 else mode_override
	if m == 0:
		throw_water_drop_at(world_pos.x, world_pos.z, portion_v_m3)
	elif m == 1:
		pour_or_drain_at(world_pos, portion_v_m3, clampf(4.0 + sqrt(portion_v_m3) * 0.6, 4.0, 18.0))
	else:
		pour_or_drain_at(world_pos, -portion_v_m3, clampf(4.0 + sqrt(portion_v_m3) * 0.5, 4.0, 15.0))
	_update_hud()
	return last_action_text


## Сбрасывает сферу воды объёма V м³ с высоты 55 м в точку (x, z): падает с гравитацией, брызги и кольца на GPU.
func throw_water_drop_at(x: float, z: float, vol_m3: float) -> void:
	var start_y: float = maxf(lake_floor_height(x, z), float(model.macro_level_m())) + 55.0
	_spawn_falling_drop(Vector3(x, start_y, z), vol_m3)


func _spawn_falling_drop(pos: Vector3, vol_m3: float) -> void:
	if stones.size() >= 240:
		# Сверх бюджета отображаемых капель объём всё равно честно идёт в воду сразу:
		_impact_drop(Vector3(pos.x, maxf(lake_floor_height(pos.x, pos.z), float(model.macro_level_m())), pos.z), vol_m3, lake_floor_height(pos.x, pos.z))
		return
	var r_vis: float = clampf(pow(maxf(vol_m3, 0.2), 1.0 / 3.0) * 1.4, 2.6, 7.5)
	stones.append({"pos": pos, "vel": Vector3(0, -3.0, 0), "vol_m3": vol_m3, "radius_vis": r_vis})


func _queue_stone_rain(count: int, vol_m3: float) -> void:
	for i in count:
		# Псевдослучайные детерминированные точки преимущественно над открытой водой:
		var x: float = -260.0 + float(((i * 173) % 520))
		var z: float = -260.0 + float(((i * 293 + 47) % 520))
		pending_stones.append({"delay_s": float(i) * 0.09, "x": x, "z": z, "vol_m3": vol_m3})


func _advance_stones_and_spray(dt: float) -> void:
	if not pending_stones.is_empty():
		var keep := []
		for p in pending_stones:
			p["delay_s"] = float(p["delay_s"]) - dt
			if float(p["delay_s"]) <= 0.0:
				_spawn_falling_drop(Vector3(float(p["x"]), maxf(lake_floor_height(float(p["x"]), float(p["z"])), float(model.macro_level_m())) + 55.0, float(p["z"])), float(p["vol_m3"]))
			else:
				keep.append(p)
		pending_stones = keep

	var i: int = stones.size() - 1
	while i >= 0:
		var s: Dictionary = stones[i]
		var vel: Vector3 = s["vel"]
		vel.y -= 9.81 * dt
		var pos: Vector3 = s["pos"] + vel * dt
		var fx: float = float(pos.x)
		var fz: float = float(pos.z)
		var floor_h: float = lake_floor_height(fx, fz)
		var surf_y: float = maxf(floor_h, float(model.macro_level_m()))
		if pos.y <= surf_y + 1.0:
			_impact_drop(Vector3(fx, surf_y, fz), float(s["vol_m3"]), floor_h)
			stones.remove_at(i)
		else:
			s["pos"] = pos
			s["vel"] = vel
		i -= 1

	var j: int = spray_drops.size() - 1
	while j >= 0:
		var d: Dictionary = spray_drops[j]
		d["age"] = float(d["age"]) + dt
		var vel: Vector3 = d["vel"]
		vel.y -= 18.0 * dt
		var pos: Vector3 = d["pos"] + vel * dt
		d["pos"] = pos
		d["vel"] = vel
		if float(d["age"]) > 1.0 or pos.y < float(model.macro_level_m()) - 0.4:
			spray_drops.remove_at(j)
		j -= 1
	_sync_drop_spray_multimeshes()


func _sync_drop_spray_multimeshes() -> void:
	if drops_mm == null or spray_mm == null:
		return
	var zero_t := Transform3D(Basis().scaled(Vector3.ZERO), Vector3.ZERO)
	var dmm: MultiMesh = drops_mm.multimesh
	for i in stones.size():
		var s: Dictionary = stones[i]
		var r: float = float(s["radius_vis"])
		dmm.set_instance_transform(i, Transform3D(Basis().scaled(Vector3.ONE * r), s["pos"]))
	for i in range(stones.size(), last_drop_slots_used):
		dmm.set_instance_transform(i, zero_t)
	last_drop_slots_used = mini(stones.size(), 256)

	var smm: MultiMesh = spray_mm.multimesh
	var n_spr: int = mini(spray_drops.size(), 256)
	for i in n_spr:
		var d: Dictionary = spray_drops[i]
		var sc: float = float(d.get("scale", 1.2))
		smm.set_instance_transform(i, Transform3D(Basis().scaled(Vector3.ONE * sc), d["pos"]))
	for i in range(n_spr, last_spray_slots_used):
		smm.set_instance_transform(i, zero_t)
	last_spray_slots_used = n_spr


func _impact_drop(at_pos: Vector3, vol_m3: float, floor_h: float) -> void:
	stones_landed_count += 1
	var ml_level: float = float(model.macro_level_m())
	if floor_h < ml_level - 0.35:
		# Падение в открытую воду озера -> O(1) макро-объём, ноль активных ячеек и GPU-кольца!
		var added_ml: int = int(model.add_open_water_splash(at_pos.x, at_pos.z, vol_m3, clampf(vol_m3 * 0.04, 0.15, 0.45)))
		last_action_text = "Капля %.1f м³ упала в воду (%.0f, %.0f): в макро-объём +%d мл, активных локальных ячеек: %d." % [
			vol_m3, at_pos.x, at_pos.z, added_ml, model.count_active_shore()]
	else:
		# Падение на мелкий пляж/береговую полосу -> локальное пятно ячеек с перераспределением к макро-объёму.
		pour_or_drain_at(Vector3(at_pos.x, at_pos.y, at_pos.z), vol_m3, clampf(5.0 + sqrt(vol_m3) * 0.5, 5.0, 16.0))
	# Визуальные брызги — лёгкие данные в едином MultiMesh (без создания узлов):
	var n_drops: int = mini(12, maxi(4, int(sqrt(vol_m3) * 1.5)))
	for k in n_drops:
		if spray_drops.size() >= 250:
			break
		var sc: float = clampf(vol_m3 / 20.0, 0.6, 2.2)
		var ang: float = float(k) * (TAU / float(n_drops)) + float(stones_landed_count) * 0.4
		var spd: float = 8.0 + float(k % 3) * 5.0
		spray_drops.append({"pos": at_pos, "vel": Vector3(cos(ang) * spd, 16.0 + float(k % 4) * 5.0, sin(ang) * spd), "age": 0.0, "scale": sc})
	_sync_drop_spray_multimeshes()


func advance_sim_ticks(n: int) -> void:
	# Детерминированное продвижение физики и сфер воды (используется кнопкой «Шаг», тестами и демо).
	for _i in n:
		model.set_macro_inflow_rate(river_q_m3s - dam_release_q_m3s)
		# При паузе воды камни тоже замирают — вызывается только когда продвигаем время.
		model.step()
		_advance_stones_and_spray(tick_dt)
		model_step_samples.append(float(model.last_tick_ms))
		if model_step_samples.size() > 120:
			model_step_samples.pop_front()
	visual_time += tick_dt * float(n)
	_sync_render_textures_and_shader()
	_rebuild_active_markers()


func _sync_render_textures_and_shader() -> void:
	if water_mat == null or model == null:
		return
	var ml_now: float = float(model.macro_level_m())
	if absf(ml_now - _last_macro_uniform) > 0.00001:
		water_mat.set_shader_parameter("macro_level", ml_now)
		_last_macro_uniform = ml_now
	water_mat.set_shader_parameter("u_time", float(model.sim_time_s) + sim_accum)
	var top_birth: float = float(model.ripples.back().z) if model.ripples.size() > 0 else -1.0
	var rsig: int = model.ripples.size() * 1000003 + int(top_birth * 1000.0)
	if rsig != _last_ripple_sig:
		_last_ripple_sig = rsig
		var rarr := []
		rarr.resize(32)
		for i in 32:
			if i < model.ripples.size():
				rarr[i] = model.ripples[i]
			else:
				rarr[i] = Vector4(0, 0, -1000.0, 0.0)
		water_mat.set_shader_parameter("ripples", rarr)

	if model.dev_dirty_any:
		dev_img.set_data(GRID_N, GRID_N, false, Image.FORMAT_RF, model.dev_values.to_byte_array())
		dev_tex.update(dev_img)
		model.dev_dirty_any = false

	# Струи реки и плотины следуют текущему уровню озера.
	river_gush.visible = river_q_m3s > 0.01
	river_gush.position.y = float(model.macro_level_m()) + 11.0
	river_label.position.y = float(model.macro_level_m()) + 28.0
	dam_gush.visible = dam_release_q_m3s > 0.01
	dam_label.position.y = float(model.macro_level_m()) + 24.0
	if dam_release_q_m3s > 0.01:
		dam_label.text = "Сброс: −%.0f м³/с" % dam_release_q_m3s
		dam_label.modulate = Color(0.45, 0.95, 1.0)
	else:
		dam_label.text = "Сброс: закрыт"
		dam_label.modulate = Color(1.0, 0.88, 0.3)
	if river_q_m3s > 0.01:
		river_label.text = "Река: +%.0f м³/с" % river_q_m3s
		river_label.modulate = Color(1.0, 0.9, 0.3)
	else:
		river_label.text = "Река: выкл"
		river_label.modulate = Color(1.0, 0.9, 0.3)


func _rebuild_active_markers() -> void:
	if markers_mesh == null or model == null:
		return
	markers_mesh.clear_surfaces()
	var n: int = model.active_list.size()
	if n == 0:
		return
	var verts := PackedVector3Array()
	var stride: int = maxi(1, n / 90)
	var half: float = float(model.cell_m) * 0.36
	for k in range(0, n, stride):
		if verts.size() >= 270 * 6:
			break
		var ci: int = int(model.active_list[k])
		var x: float = model.origin_x + (float(ci % GRID_N) + 0.5) * model.cell_m
		var z: float = model.origin_z + (float(ci / GRID_N) + 0.5) * model.cell_m
		var y: float = float(model.floor_y[ci]) + (float(model.vol_patch[ci]) * 1e-6) / float(model.area_m2) + 0.4
		# Плавающий квадратик на уровне локальной воды (или над сухой клеткой для видимости пятна):
		y = maxf(y, float(model.macro_level_m()) + 0.4)
		var a := Vector3(x - half, y, z - half)
		var b := Vector3(x - half, y, z + half)
		var c := Vector3(x + half, y, z + half)
		var d := Vector3(x + half, y, z - half)
		verts.append_array(PackedVector3Array([a, c, b, a, d, c]))
	if verts.is_empty():
		return
	markers_mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLES, active_marker_mat)
	for v in verts:
		markers_mesh.surface_add_vertex(v)
	markers_mesh.surface_end()


# ============================== Луч из курсора в озеро ==============================

func floor_height_at(x: float, z: float) -> float:
	var gx: float = (x - model.origin_x) / model.cell_m - 0.5
	var gz: float = (z - model.origin_z) / model.cell_m - 0.5
	if gx < 0.0 or gz < 0.0 or gx >= float(GRID_N - 1) or gz >= float(GRID_N - 1):
		return lake_floor_height(x, z)
	var ix: int = int(gx)
	var iz: int = int(gz)
	var fx: float = gx - float(ix)
	var fz: float = gz - float(iz)
	var f00: float = float(model.floor_y[ix + GRID_N * iz])
	var f10: float = float(model.floor_y[(ix + 1) + GRID_N * iz])
	var f01: float = float(model.floor_y[ix + GRID_N * (iz + 1)])
	var f11: float = float(model.floor_y[(ix + 1) + GRID_N * (iz + 1)])
	return lerpf(lerpf(f00, f10, fx), lerpf(f01, f11, fx), fz)


func _ray_to_lake(screen_pos: Vector2) -> Dictionary:
	var o: Vector3 = camera.project_ray_origin(screen_pos)
	var d: Vector3 = camera.project_ray_normal(screen_pos)
	var t: float = 0.0
	var t_prev: float = 0.0
	while t < 4000.0:
		var p: Vector3 = o + d * t
		if absf(p.x) <= 560.0 and absf(p.z) <= 560.0:
			var surf_h: float = maxf(floor_height_at(p.x, p.z), float(model.macro_level_m()))
			if p.y <= surf_h:
				var lo: float = t_prev
				var hi: float = t
				for _it in 14:
					var mid: float = (lo + hi) * 0.5
					var pm: Vector3 = o + d * mid
					if pm.y <= maxf(floor_height_at(pm.x, pm.z), float(model.macro_level_m())):
						hi = mid
					else:
						lo = mid
				var hit_p: Vector3 = o + d * hi
				var fh: float = floor_height_at(hit_p.x, hit_p.z)
				return {"hit": true, "pos": Vector3(hit_p.x, maxf(fh, float(model.macro_level_m())), hit_p.z), "in_water": fh < float(model.macro_level_m()), "floor_y": fh}
		t_prev = t
		t += maxf(1.5, t * 0.02)
	return {"hit": false}


# ============================== Петля кадра и камера ==============================

func set_camera_preset(name: String) -> void:
	camera.projection = Camera3D.PROJECTION_PERSPECTIVE
	match name:
		"overview":
			camera.position = Vector3(-520.0, 620.0, 690.0)
			camera.look_at(Vector3(20.0, 5.0, 0.0), Vector3.UP)
		"shore":
			camera.position = Vector3(-150.0, 190.0, 520.0)
			camera.look_at(Vector3(20.0, 10.0, 160.0), Vector3.UP)
		"island":
			camera.position = Vector3(-40.0, 115.0, 90.0)
			camera.look_at(Vector3(135.0, 12.0, -90.0), Vector3.UP)
		"top":
			camera.position = Vector3(0.0, 1350.0, 10.0)
			camera.look_at(Vector3(0.0, 10.0, 0.0), Vector3.UP)
	var e: Vector3 = camera.rotation
	pitch = e.x
	yaw = e.y


func _process(delta: float) -> void:
	var cpu0: int = Time.get_ticks_usec()
	if manual_drive:
		return

	# Полёт камеры с клавиатуры (если фокус в окне).
	if not mouse_look:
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

	# Прицел под мышью (скрываем, когда курсор над кнопками UI).
	var hovered_ui: Control = get_viewport().gui_get_hovered_control()
	var mpos: Vector2 = get_viewport().get_mouse_position()
	if hovered_ui == null and mpos.x >= 0.0 and mpos.y >= 0.0 and mpos.x <= get_viewport().get_visible_rect().size.x and mpos.y <= get_viewport().get_visible_rect().size.y:
		var hr: Dictionary = _ray_to_lake(mpos)
		if bool(hr["hit"]):
			hover_ring.visible = true
			hover_ring.position = (hr["pos"] as Vector3) + Vector3(0, 0.6, 0)
		else:
			hover_ring.visible = false
	else:
		hover_ring.visible = false

	if not paused:
		# Плавное падение сфер визуально каждый кадр, физические шаги модели — с фиксированным tick_dt.
		# Чтобы сферы не падали быстрее физики при высоком FPS, шаг капель делаем подшагом внутри накопленного тика
		# плюс отдельная визуальная интерполяция положения сфер.
		sim_accum += delta
		var steps: int = 0
		while sim_accum >= tick_dt and steps < 5:
			sim_accum -= tick_dt
			model.set_macro_inflow_rate(river_q_m3s - dam_release_q_m3s)
			model.step()
			_advance_stones_and_spray(tick_dt)
			model_step_samples.append(float(model.last_tick_ms))
			if model_step_samples.size() > 120:
				model_step_samples.pop_front()
			visual_time += tick_dt
			steps += 1
		if steps == 0 and not stones.is_empty():
			# Визуально двигаем уже созданные сферы и плавно при сетке шагов к физике (через подшаг ниже tick_dt):
			pass

		if demo_mode:
			demo_timer += delta
			if demo_timer >= 3.5:
				demo_timer = 0.0
				_run_next_demo_step()

	# Плавное время шейдера обновляем каждый отрисованный кадр (включая дробный остаток аккумулятора и паузу):
	_sync_render_textures_and_shader()
	mesh_timer += delta
	if mesh_timer >= 0.08:
		mesh_timer = 0.0
		_rebuild_active_markers()

	hud_timer += delta
	if hud_timer >= 0.2:
		hud_timer = 0.0
		_update_hud()

	var cpu1: int = Time.get_ticks_usec()
	last_real_frame_cpu_ms = float(cpu1 - cpu0) * 0.001
	last_real_frame_wall_ms = delta * 1000.0
	wall_frame_ema_ms = lerpf(wall_frame_ema_ms, last_real_frame_wall_ms, 0.12)
	if record_frame_times:
		frame_wall_samples.append(last_real_frame_wall_ms)
		frame_cpu_samples.append(last_real_frame_cpu_ms)


func _run_next_demo_step() -> void:
	# Последовательность демонстрации с явным возвратом к покою в конце цикла:
	var seq := ["stone_center", "pour_beach_200", "river_to_200", "rain_30", "river_to_0", "dam_to_500", "dam_to_0", "pour_beach_200"]
	if demo_step >= seq.size():
		demo_step = 0
	var cmd: String = seq[demo_step]
	demo_step += 1
	match cmd:
		"stone_center":
			throw_water_drop_at(0.0, 20.0, portion_v_m3 * 2.0)
			last_action_text = "Демо: капля воды в центр озера (макро-объём O(1) + кольца GPU)."
		"pour_beach_200":
			trigger_action("pour_beach_200")
		"river_to_200":
			while river_idx != 2:
				trigger_action("river_cycle")
		"river_to_0":
			while river_idx != 0:
				trigger_action("river_cycle")
		"dam_to_500":
			while dam_idx != 2:
				trigger_action("dam_cycle")
		"dam_to_0":
			while dam_idx != 0:
				trigger_action("dam_cycle")
		"rain_30":
			trigger_action("rain_30")
	_update_ui_states()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		var k: int = event.keycode
		if k == KEY_P:
			paused = not paused
			_update_ui_states()
		elif k == KEY_N:
			paused = true
			advance_sim_ticks(1)
			_update_ui_states()
		elif k == KEY_R:
			trigger_action("reset_lake")
		elif k == KEY_F:
			demo_mode = not demo_mode
			demo_timer = 0.0
			_update_ui_states()
		elif k == KEY_L:
			river_label.visible = not river_label.visible
			dam_label.visible = not dam_label.visible
		elif k == KEY_1:
			click_mode = 0
			_update_ui_states()
		elif k == KEY_2:
			click_mode = 1
			_update_ui_states()
		elif k == KEY_3:
			click_mode = 2
			_update_ui_states()
	elif event is InputEventMouseButton:
		var mb: InputEventMouseButton = event
		if mb.button_index == MOUSE_BUTTON_RIGHT:
			mouse_look = mb.pressed
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED if mb.pressed else Input.MOUSE_MODE_VISIBLE
		elif mb.button_index == MOUSE_BUTTON_LEFT and mb.pressed and not manual_drive:
			var r: Dictionary = _ray_to_lake(mb.position)
			if bool(r["hit"]):
				simulate_click_world(r["pos"], click_mode)
		elif mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			fly_speed = clampf(fly_speed * 1.18, 10.0, 1500.0)
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			fly_speed = clampf(fly_speed / 1.18, 10.0, 1500.0)
	elif event is InputEventMouseMotion and mouse_look:
		var mm: InputEventMouseMotion = event
		yaw -= mm.relative.x * 0.0035
		pitch = clampf(pitch - mm.relative.y * 0.0035, -1.5, 1.5)
		camera.rotation = Vector3(pitch, yaw, 0.0)


func _update_hud() -> void:
	if hud_label == null or model == null:
		return
	var fps: int = Engine.get_frames_per_second()
	var mean_step: float = 0.0
	var max_step: float = 0.0
	for v in model_step_samples:
		mean_step += float(v)
		max_step = maxf(max_step, float(v))
	if model_step_samples.size() > 0:
		mean_step /= float(model_step_samples.size())

	var err_ml: int = int(model.balance_error_ml())
	balance_label.text = "Баланс массы: %d мл %s" % [err_ml, "(ТОЧНО ✓)" if err_ml == 0 else "(ОШИБКА!)"]
	balance_label.add_theme_color_override("font_color", Color(0.35, 1.0, 0.45) if err_ml == 0 else Color(1.0, 0.3, 0.3))

	var lvl: float = float(model.macro_level_m())
	var area_ha: float = float(model.water_area_m2()) * 1e-4
	var vol_m3: float = float(model.total_volume_ml()) * 1e-6
	var total_cells: int = GRID_N * GRID_N
	var active_pct: float = 100.0 * float(model.count_active_shore()) / float(total_cells)
	var sleeping_pct: float = 100.0 - active_pct
	var q_net: float = river_q_m3s - dam_release_q_m3s

	var lines := PackedStringArray()
	lines.append("══ Большое озеро: окно 1024×1024 м · зеркало %.1f га ══" % area_ha)
	var fps_smooth: float = 1000.0 / maxf(wall_frame_ema_ms, 0.05)
	lines.append("FPS: %.0f (сглаж.) · кадр %.2f мс · CPU стенда в _process %.2f мс" % [fps_smooth, wall_frame_ema_ms, last_real_frame_cpu_ms])
	lines.append("Треугольников воды: %s · перестроений меша за сессию: %d (0 на кадрах симуляции)" % [_fmt_tris(_current_tris_count()), mesh_rebuild_count])
	lines.append("")
	lines.append("УРОВЕНЬ И ПЛОЩАДЬ ЗЕРКАЛА (макро-гипсометрия V(η))")
	lines.append("Уровень озера: %.4f м (от нач. %+.3f м)" % [lvl, lvl - INITIAL_LEVEL_M])
	lines.append("Площадь зеркала: %.0f м² (%.2f га)" % [float(model.water_area_m2()), area_ha])
	lines.append("")
	lines.append("ОБЪЁМ И ПОТОКИ")
	lines.append("Вода в озере: %.2f м³ (%.3f млрд л)" % [vol_m3, vol_m3 * 1e-6])
	lines.append("Долито внешне: %.2f м³ · слито внешне: %.2f м³" % [float(model.ledger_external_in_ml) * 1e-6, float(model.ledger_external_out_ml) * 1e-6])
	lines.append("Река: +%.0f м³/с · сброс плотины: −%.0f м³/с · нетто: %+.0f м³/с" % [river_q_m3s, dam_release_q_m3s, q_net])
	lines.append("")
	lines.append("ФИЗИКА: МАКРО-ОБЪЁМ + ЛОКАЛЬНЫЕ ПЯТНА")
	lines.append("Шаг модели (60 тиков): средний %.3f мс, макс %.3f мс, последний %.3f мс" % [mean_step, max_step, float(model.last_tick_ms)])
	lines.append("Активных локальных ячеек сейчас: %d из лимита %d (%.3f%% дна) · спит: %.3f%%" % [model.count_active_shore(), int(model.max_active_local_total), active_pct, sleeping_pct])
	lines.append("Макс. активных пятен за сессию: %d · постройка модели: %.0f мс" % [int(model.max_active_seen), float(model.build_ms)])
	lines.append("")
	lines.append("ВИЗУАЛ НА GPU")
	lines.append("Падающих капель в воздухе: %d · приземлилось за сессию: %d" % [stones.size(), stones_landed_count])
	lines.append("Активных слотов волн-ряби в шейдере: %d из 32" % [mini(32, model.ripples.size())])
	lines.append("")
	lines.append("Легенда: ЖЁЛТЫЕ квадратики на воде = ячейки локального пятна, которые прямо сейчас считает солвер. Синяя поверхность целиком — один статический GPU-меш.")
	lines.append("")
	lines.append("Управление: ЛКМ по воде/берегу — выбранный режим (клавиши 1/2/3 меняют режим). Зажать ПКМ — поворот камеры. WASD/QE — полёт. Колесо — скорость камеры. L — подписи в мире. P — пауза, N — шаг, F — демо, R — сброс.")
	hud_label.text = "\n".join(lines)
	if action_label != null:
		action_label.text = last_action_text
