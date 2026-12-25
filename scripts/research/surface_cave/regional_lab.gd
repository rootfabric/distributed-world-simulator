extends Node3D
const Lod = preload("res://scripts/research/surface_cave/regional_lod.gd")
const Region = preload("res://scripts/research/surface_cave/regional_field.gd")
const Failure = preload("res://scripts/research/surface_cave/regional_failure.gd")
const Stone = preload("res://scripts/research/surface_cave/rock_body.gd")
const PanelScript = preload("res://scripts/research/surface_cave/regional_panel.gd")
const ROCK_SHADER = preload("res://scripts/research/surface_cave/stone.gdshader")
const GROUND_SHADER = preload("res://scripts/research/surface_cave/regional.gdshader")
const SimulationClockScript = preload("res://scripts/simulation/time/simulation_clock.gd")
const CelestialSystemScript = preload("res://scripts/world/planetary/celestial_system.gd")
const CelestialEnvironmentScript = preload("res://scripts/simulation/celestial/celestial_environment.gd")
const EARTH_SKY_SHADER = preload("res://scripts/research/earth_flight/sky.gdshader")
var camera := Camera3D.new()
var sun := DirectionalLight3D.new()
var panel := PanelScript.new()
var job := Thread.new()
var field := Region.new()
var failure: Failure
var surface := MeshInstance3D.new()
var background := MeshInstance3D.new()
var deposit := MultiMeshInstance3D.new()
var collider := CollisionShape3D.new()
var material := ShaderMaterial.new()
var rock_mat := ShaderMaterial.new()
var globe := MeshInstance3D.new()
var cap := MeshInstance3D.new()
var lod := -1
var flying := false
var flight_time := 0.0
var triangles := 0
var meshes := {}
var bodies := []
var suspended := []
var stage := 9
var busy := false
var status := Label.new()
var views := [
	[Vector3(-307,191,14),Vector3(-18,-11,2),41],
	[Vector3(0,500,.1),Vector3(0,-8,0),46],
	[Vector3(-174,78,193),Vector3(-29,-23,-28),43],
	[Vector3(-156,48,36),Vector3(-46,-11,-6),42]
]
var simulation_clock
var celestial_system_ref
var celestial_env
var dynamic_sun_enabled: bool = true
var _lab_fixed_origin := Vector3.UP * 6371000.0
var _lab_to_fixed_basis: Basis = Basis.IDENTITY
var _site_base_m: float = 0.0
var _fixed_sun_basis: Basis = Basis.IDENTITY
var _fixed_sun_color: Color = Color(1,.906,.77)
var _fixed_sun_energy: float = 1.43
var _fixed_ambient_color: Color = Color(.78,.86,1)
var _fixed_ambient_energy: float = .53
var _fixed_bg_color: Color = Color(.75,.85,.95)
var _fixed_fog_color: Color = Color(.72,.81,.91)
var _fixed_fog_energy: float = .72
var _fixed_reflected_light_source: int = Environment.REFLECTION_SOURCE_BG
var _celestial_sky: Sky
var _celestial_sky_material: ShaderMaterial
var _celestial_clock_start_s: float = 0.0
var _sun_preset_order := ["morning", "noon", "sunset", "night"]
var _sun_preset_index: int = 0
var _moon_phase_order := [
	{"key": "new", "label": "новолуние"},
	{"key": "first_quarter", "label": "1-я четверть"},
	{"key": "full", "label": "полнолуние"},
	{"key": "last_quarter", "label": "3-я четверть"},
]
var _moon_phase_index: int = -1
var _moon_phase_label: String = "орбита"
var _time_scale_ladder := [1.0, 10.0, 60.0, 600.0, 3600.0, 18000.0]
var _last_light_state: Dictionary = {}
var _light_panel_accum: float = 0.0
var _stand_needs_initial_morning: bool = false
var _cloud_amount_ladder := [0.15, 0.35, 0.65, 1.0, 0.0]
var _cloud_amount_index: int = 0


func _ready() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(.75,.85,.95)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(.78,.86,1)
	env.ambient_light_energy = .53
	env.fog_enabled = true
	env.fog_sky_affect = 0.0
	env.fog_light_color = Color(.72,.81,.91)
	camera.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	camera.environment = env
	camera.far = 2300
	camera.near = .18
	add_child(camera)
	add_child(sun)
	sun.light_color = Color(1,.906,.77)
	sun.light_energy = 1.43
	sun.shadow_enabled = true
	sun.shadow_bias = .035
	sun.shadow_normal_bias = 1.4
	sun.look_at(Vector3(.54,-.48,-1))
	get_viewport().msaa_3d = Viewport.MSAA_4X
	material.shader = GROUND_SHADER
	rock_mat.shader = ROCK_SHADER
	rock_mat.set_shader_parameter("landscape",true)
	surface.material_override = material
	background.material_override = ShaderMaterial.new()
	background.material_override.shader = GROUND_SHADER
	deposit.material_override = rock_mat
	var planet := ShaderMaterial.new()
	planet.shader = GROUND_SHADER
	planet.set_shader_parameter("stage",-1)
	globe.material_override = planet
	cap.material_override = planet
	add_child(globe)
	add_child(cap)
	add_child(background)
	add_child(surface)
	add_child(deposit)
	var bedrock := StaticBody3D.new()
	bedrock.add_child(collider)
	add_child(bedrock)
	var canvas := CanvasLayer.new()
	add_child(canvas)
	canvas.add_child(panel)
	panel.setup(self)
	panel.show_stage(stage)
	canvas.add_child(status)
	status.position = Vector2(42,46)
	status.add_theme_font_size_override("font_size",24)
	status.add_theme_color_override("font_shadow_color",Color.BLACK)
	_setup_celestial_stand()
	camera_view(0)
	_start(Region.DEFAULT_SEED,Region.DEFAULTS)
	_apply_lighting(0.0, true)


func _start(number: int, params: Array) -> void:
	busy = true
	panel.set_loading(true)
	panel.footer.text = "Строим рельеф и проверяем опоры…"
	status.text = "Earth   /   расчёт участка 384 × 384 м"
	status.show()
	if job.start(_build.bind(field,number,params,not globe.mesh))!=OK:
		_error()


# Only the worker touches the survey while a rebuild is running. Mesh upload,
# collision creation and adding/removing bodies stay on the scene thread.
static func _build(f: Region, number: int, params: Array, build_globe: bool) -> Dictionary:
	if f.heights.is_empty() and not f.survey():
		return {}
	f.prepare(number,params)
	var result := {1:f.maps()}
	if build_globe:
		result.planet = Lod.globe(f)
		if result.planet.is_empty():
			return {}
		result.cap = Lod.cover(f)
	for step in [4,16]:
		result[step*10+1] = Lod.proxy(f,null,step)
	var fresh := f.volume(false)
	Failure.anchor(fresh)
	result[6] = fresh.extract()
	for step in [4,16]:
		result[step*10+6] = Lod.proxy(f,fresh,step)
	fresh = null
	var worn := f.volume(true)
	var anchors := Failure.anchor(worn)
	result[7] = worn.extract()
	for step in [4,16]:
		result[step*10+7] = Lod.proxy(f,worn,step)
	var fall := Failure.new()
	fall.release(f,worn,anchors)
	result[8] = worn.extract() if fall.removed else result[7]
	for step in [4,16]:
		result[step*10+8] = Lod.proxy(f,worn,step)
	fall.deposits(f,worn,result[8])
	result.failure = fall
	return result


func _mesh(data: Array) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,data)
	return mesh


func _install(result: Dictionary) -> void:
	if result.is_empty():
		_error()
		return
	if not background.mesh:
		background.mesh = _mesh(field.backdrop)
		globe.mesh = _mesh(result.planet)
		cap.mesh = _mesh(result.cap)
	for i in result:
		if not i is int:
			continue
		meshes[i] = _mesh(result[i])
	collider.shape = meshes[8].create_trimesh_shape()
	failure = result.failure
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	Stone._weathered(tool,Vector3.ONE,Stone.M.TYPES[Stone.M.ROCK].tint,field.local_seed)
	tool.generate_normals()
	var stones := MultiMesh.new()
	stones.transform_format = MultiMesh.TRANSFORM_3D
	stones.mesh = tool.commit()
	stones.instance_count = failure.gravel.size()
	for i in stones.instance_count:
		stones.set_instance_transform(i,failure.gravel[i])
	deposit.multimesh = stones
	busy = false
	status.hide()
	panel.set_recipe(field.local_seed,field.settings)
	panel.set_loading(false)
	material.set_shader_parameter("dip",tan(deg_to_rad(field.settings[Region.DIP])))
	material.set_shader_parameter("spacing",float(field.settings[Region.SPACING]))
	_clear_bodies()
	suspended.clear()
	lod = -1
	select(stage)
	print("Regional ready ",field.local_seed," bodies ",failure.pieces.size()," kg ",failure.mass," scree ",stones.instance_count)


func _error() -> void:
	busy = false
	status.text = "Не удалось построить участок Earth"
	panel.footer.text = status.text
	panel.set_loading(false)


func _clear_bodies() -> void:
	for b in bodies:
		remove_child(b)
		b.queue_free()
	bodies.clear()


func _suspend() -> void:
	if bodies.is_empty():
		return
	suspended.clear()
	for body in bodies:
		var state := {}
		body.record(state)
		suspended.append(state)
	_clear_bodies()


func replay(resume := false) -> void:
	if busy or not failure:
		return
	_clear_bodies()
	for i in failure.pieces.size():
		var body := Stone.new()
		body.setup("talus/regional/%d/%d" % [field.local_seed,i],failure.pieces[i],field.gravity,rock_mat)
		if resume and i<suspended.size():
			body.transform = suspended[i].pose
			body.linear_velocity = suspended[i].v
			body.angular_velocity = suspended[i].spin
		add_child(body)
		bodies.append(body)
	suspended.clear()


func select(next: int) -> void:
	if busy or not failure:
		return
	stage = next
	if stage<=8:
		suspended.clear()
	panel.show_stage(stage)
	material.set_shader_parameter("stage",stage)
	_update_lod(true)
	if stage<8 or lod>0:
		_clear_bodies()
	elif stage==8 or bodies.is_empty():
		replay()
	panel.footer.text = "%d глыб   ·   %.1f т   ·   %d камней осыпи\nB  обвал     V  склон     M  панель" % [
		failure.pieces.size(),failure.mass*.001,failure.gravel.size()]
	if _stand_needs_initial_morning and simulation_clock != null and celestial_env != null:
		_stand_needs_initial_morning = false
		# Seek morning on the clock even when starting in fixed A/B mode so the
		# first K into live light lands on morning rather than night.
		var obs: Dictionary = _stand_observer_fixed()
		var morning_t: float = celestial_env.seek_sun_preset_time(
			"earth", obs["position_fixed"], obs["local_up_fixed"], "morning",
			simulation_clock.get_time_seconds()
		)
		simulation_clock.set_time(morning_t)
		_celestial_clock_start_s = simulation_clock.get_time_seconds()
		_sun_preset_index = 0
		_apply_lighting(0.0, true)


func apply_settings() -> void:
	if busy or panel.apply.disabled:
		return
	panel.number.release_focus()
	_start(int(panel.number.text),panel.values())


func camera_view(i: int) -> void:
	flying = false
	var v: Array = views[i]
	_look(v[0],v[1],v[2])


func _look(eye: Vector3, target: Vector3, angle: float) -> void:
	camera.position = eye
	camera.look_at(target)
	camera.fov = angle
	var d := eye.distance_to(target)
	sun.directional_shadow_max_distance = maxf(d*1.9,70)
	camera.environment.fog_density = .125/(d+155)


func focus_fall() -> void:
	if busy or not failure:
		return
	if failure.pieces.is_empty():
		panel.footer.text = "Нет сколов при этих настройках"
		return
	flying = false
	var piece: Dictionary = failure.pieces[0]
	var pt: Vector3 = piece.pose.origin
	_look(pt+piece.v.normalized()*12+Vector3.UP*5,pt+Vector3.DOWN*1.5,47)


func _unhandled_input(e: InputEvent) -> void:
	if e is InputEventKey and e.pressed and not e.echo:
		if e.keycode>=KEY_1 and e.keycode<=KEY_9:
			select(e.keycode-KEY_0)
		match e.keycode:
			KEY_O: orbit()
			KEY_P: descend()
			KEY_C: camera_view(0)
			KEY_T: camera_view(1)
			KEY_V: camera_view(2)
			KEY_G: camera_view(3)
			KEY_M: panel.visible = not panel.visible
			KEY_B: select(8)
			KEY_F: focus_fall()
			KEY_ESCAPE: get_tree().quit()
			KEY_K:
				if not panel.number.has_focus(): toggle_sun_mode()
			KEY_SPACE:
				if not panel.number.has_focus(): toggle_pause()
			KEY_N:
				if not panel.number.has_focus(): cycle_sun_preset()
			KEY_J:
				if not panel.number.has_focus(): cycle_moon_phase()
			KEY_MINUS, KEY_BRACKETLEFT:
				if not panel.number.has_focus(): scale_time_slower()
			KEY_EQUAL, KEY_BRACKETRIGHT:
				if not panel.number.has_focus(): scale_time_faster()
			KEY_U:
				if not panel.number.has_focus(): cycle_cloud_amount()
	if e is InputEventMouseMotion and Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT):
		camera.rotation.y -= e.relative.x*.002
		camera.rotation.x = clampf(camera.rotation.x-e.relative.y*.002,-1.57,1.57)
	if e is InputEventMouseButton and e.pressed:
		if e.button_index in [MOUSE_BUTTON_WHEEL_DOWN,MOUSE_BUTTON_WHEEL_UP]:
			flying = false
			var stride := maxf(4.0,camera.position.length()*.12)
			camera.position += camera.basis.z*(stride if e.button_index==MOUSE_BUTTON_WHEEL_DOWN else -stride)


func _process(dt: float) -> void:
	if job.is_started() and not job.is_alive():
		_install(job.wait_to_finish())
	if simulation_clock != null:
		simulation_clock.advance(dt)
	if flying:
		flight_time = minf(1,flight_time+dt/19)
		_flight(flight_time)
		flying = flight_time<1
	if not busy and failure:
		_update_lod(false)
	if _perf_trace_enabled:
		var _pt0: int = Time.get_ticks_usec()
		_apply_lighting(dt)
		if _perf_trace_us.size() < 10000:
			_perf_trace_us.append(float(Time.get_ticks_usec() - _pt0) / 1000.0)
	else:
		_apply_lighting(dt)
	if flying or panel.number.has_focus():
		return
	var dir := Vector3(int(Input.is_key_pressed(KEY_D))-int(Input.is_key_pressed(KEY_A)),0,
		int(Input.is_key_pressed(KEY_S))-int(Input.is_key_pressed(KEY_W)))
	var vertical := int(Input.is_key_pressed(KEY_E))-int(Input.is_key_pressed(KEY_Q))
	camera.position += (camera.basis*dir+Vector3.UP*vertical)*dt*(56 if Input.is_key_pressed(KEY_SHIFT) else 12)


func orbit() -> void:
	if busy: return
	flying = false
	_flight(0)


func descend() -> void:
	if busy: return
	flight_time = 0
	flying = true
	_flight(0)


func _flight(t: float) -> void:
	var target: Vector3 = views[0][1]
	var delta: Vector3 = views[0][0]-target
	var distance := exp(lerpf(log(Lod.ORBIT),log(delta.length()),t))
	var tilt := smoothstep(.47,1,t)
	var direction := Vector3(-.002,1,.00011).normalized().slerp(delta.normalized(),tilt)
	_look(target+direction*distance,target,41)


func _update_lod(force: bool) -> void:
	var distance := camera.position.length()
	var next := Lod.level(distance,lod)
	var air := smoothstep(15000,270000,distance)
	camera.near = maxf(.18,(distance-500)*.035)
	camera.far = maxf(3000,distance*3.5)
	camera.environment.background_color = Color(.75,.85,.95).lerp(Color(.009,.018,.04),air)
	camera.environment.fog_density = .125/(distance+155)*(1-air)
	sun.shadow_enabled = distance<2600
	sun.directional_shadow_max_distance = clampf(distance*1.8,110,2300)
	if next!=lod or force:
		lod = next
		var key := clampi(stage,6,8) if stage>5 else 1
		cap.visible = lod==3
		background.visible = lod!=3
		surface.visible = lod!=3
		deposit.visible = lod==0 and stage==9
		collider.disabled = lod!=0 or stage<8
		if lod!=3:
			surface.mesh = meshes[key+(Lod.STEPS[lod]*10 if lod else 0)]
		if lod>0:
			if force:
				_clear_bodies()
			else:
				_suspend()
		elif not force and stage>=8:
			replay(true)
		triangles = 0
		for node in [globe,cap,background,surface]:
			if node.visible:
				triangles += node.mesh.surface_get_array_index_len(0)/3
	var scale_text := "%.1f км" % (distance*.001) if distance>=1000 else "%d м" % distance
	panel.lod_info.text = "%s    /    LOD %d    /    %s" % [scale_text,lod,Lod.LABELS[lod]]


func get_sky_debug_params() -> Dictionary:
	return {
		"sunward": _celestial_sky_material.get_shader_parameter("sunward"),
		"cloud_amount": _celestial_sky_material.get_shader_parameter("cloud_amount"),
		"moon_sun_dir": _celestial_sky_material.get_shader_parameter("moon_sun_dir"),
		"moon_disc": _celestial_sky_material.get_shader_parameter("moon_disc"),
		"moon_frame": _celestial_sky_material.get_shader_parameter("moon_frame"),
		"pixel_angle": _celestial_sky_material.get_shader_parameter("pixel_angle"),
		"base": _celestial_sky_material.get_shader_parameter("base"),
		"eye": _celestial_sky_material.get_shader_parameter("eye"),
		"frame": _celestial_sky_material.get_shader_parameter("frame"),
		"render_to_tangent": _celestial_sky_material.get_shader_parameter("render_to_tangent"),
		"camera_forward": -camera.global_basis.z,
		"camera_basis": camera.global_basis,
		"camera_pos": camera.global_position,
		"cam_right_vec": camera.global_basis.x,
		"cam_up_vec": camera.global_basis.y,
		"camera_env_bg": camera.environment.background_mode,
		"camera_env_is_sky": camera.environment.sky == _celestial_sky,
		"sky_mat_is_ours": _celestial_sky.sky_material == _celestial_sky_material,
	}


func aim_camera_direction(direction_local: Vector3, fov_deg: float = -1.0) -> void:
	flying = false
	if direction_local.length_squared() < 1.0e-8:
		return
	var dir_n: Vector3 = direction_local.normalized()
	var up_hint := Vector3.UP if absf(dir_n.dot(Vector3.UP)) < 0.98 else Vector3.FORWARD
	camera.look_at(camera.global_position + dir_n * 100.0, up_hint)
	if fov_deg > 0.0:
		camera.fov = clampf(fov_deg, 0.5, 120.0)


func _setup_celestial_stand() -> void:
	var env := camera.environment
	if env != null:
		_fixed_ambient_color = env.ambient_light_color
		_fixed_ambient_energy = env.ambient_light_energy
		_fixed_bg_color = env.background_color
		_fixed_fog_color = env.fog_light_color
		_fixed_fog_energy = float(env.fog_light_energy)
		_fixed_reflected_light_source = int(env.reflected_light_source)
	_fixed_sun_basis = sun.basis
	_fixed_sun_color = sun.light_color
	_fixed_sun_energy = sun.light_energy

	var clock_cfg: Dictionary = {}
	if FileAccess.file_exists(CelestialSystemScript.CONFIG_PATH):
		var parsed = JSON.parse_string(FileAccess.get_file_as_string(CelestialSystemScript.CONFIG_PATH))
		if parsed is Dictionary and parsed.get("clock") is Dictionary:
			clock_cfg = parsed.get("clock", {})
	simulation_clock = SimulationClockScript.new()
	# Regional stand site is at 55.133°S (Region.SITE): start stand clock in
	# southern summer declination so morning preset (~20° altitude) exists.
	clock_cfg["initial_time_s"] = 8640000.0
	simulation_clock.setup(clock_cfg)
	celestial_system_ref = CelestialSystemScript.new()
	# Pure mathematical graph over an external SimulationClock; no child scene
	# nodes or Terrain worlds are created for this stand.
	var only_earth: Array[String] = ["earth"]
	celestial_system_ref.setup(only_earth, simulation_clock, "regional-lighting-stand")
	celestial_env = CelestialEnvironmentScript.new()
	celestial_env.setup(celestial_system_ref)

	var site_frame = Region.Earth.new()
	site_frame.location = Region.SITE
	if site_frame._setup(0):
		_lab_fixed_origin = site_frame.origin_world
		_lab_to_fixed_basis = Basis(
			site_frame.east, site_frame.up, -site_frame.north
		).orthonormalized()
		_site_base_m = maxf(0.0, _lab_fixed_origin.length() - 6371000.0)

	_celestial_sky = Sky.new()
	_celestial_sky.radiance_size = Sky.RADIANCE_SIZE_32
	_celestial_sky_material = ShaderMaterial.new()
	_celestial_sky_material.shader = EARTH_SKY_SHADER
	_celestial_sky_material.set_shader_parameter("weather", load("res://assets/earth_flight/8k_earth_clouds.jpg"))
	_celestial_sky_material.set_shader_parameter("detail_map", _make_stand_detail_texture())
	_celestial_sky_material.set_shader_parameter("moon_map", load("res://assets/lunar_flight/moon.jpg"))
	_celestial_sky_material.set_shader_parameter("frame", _lab_to_fixed_basis)
	_celestial_sky_material.set_shader_parameter("base", _site_base_m)
	_celestial_sky_material.set_shader_parameter("render_to_tangent", Basis.IDENTITY)
	_celestial_sky_material.set_shader_parameter("cloud_amount", float(_cloud_amount_ladder[_cloud_amount_index]))
	_celestial_sky.sky_material = _celestial_sky_material

	var dynamic_default: bool = true
	var env_flag: String = OS.get_environment("DWS_REGIONAL_DYNAMIC_SUN")
	if env_flag == "0" or env_flag.to_lower() == "false":
		dynamic_default = false
	elif env_flag == "1" or env_flag.to_lower() == "true":
		dynamic_default = true
	var args: Array = OS.get_cmdline_user_args()
	for arg in args:
		if arg == "--fixed-sun":
			dynamic_default = false
		elif arg == "--dynamic-sun":
			dynamic_default = true

	dynamic_sun_enabled = true
	simulation_clock.set_time_scale(60.0)
	_stand_needs_initial_morning = true
	set_dynamic_sun_enabled(dynamic_default, true)


func _make_stand_detail_texture() -> ImageTexture:
	var size := 64
	var img := Image.create(size, size, false, Image.FORMAT_L8)
	var noise := FastNoiseLite.new()
	noise.seed = 20260726
	noise.frequency = 0.08
	for y in range(size):
		for x in range(size):
			var v: float = clampf(noise.get_noise_2d(float(x), float(y)) * 0.5 + 0.5, 0.0, 1.0)
			img.set_pixel(x, y, Color(v, v, v, 1.0))
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


func _stand_observer_fixed() -> Dictionary:
	var obs_fixed: Vector3 = _lab_fixed_origin + _lab_to_fixed_basis * camera.position
	var up_fixed: Vector3 = obs_fixed.normalized() if obs_fixed.length_squared() > 1.0 else Vector3.UP
	return {"position_fixed": obs_fixed, "local_up_fixed": up_fixed}


func set_dynamic_sun_enabled(enabled: bool, initial: bool = false) -> void:
	dynamic_sun_enabled = enabled
	var env := camera.environment
	if env != null:
		if not enabled:
			# Exact baseline fixed-light environment for A/B relief comparison.
			env.background_mode = Environment.BG_COLOR
			env.background_color = _fixed_bg_color
			env.ambient_light_color = _fixed_ambient_color
			env.ambient_light_energy = _fixed_ambient_energy
			env.fog_light_color = _fixed_fog_color
			env.fog_light_energy = _fixed_fog_energy
			env.fog_sky_affect = 0.0
			env.reflected_light_source = _fixed_reflected_light_source as Environment.ReflectionSource
			sun.basis = _fixed_sun_basis
			sun.light_color = _fixed_sun_color
			sun.light_energy = _fixed_sun_energy
		else:
			env.background_mode = Environment.BG_SKY
			env.sky = _celestial_sky
			env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
			env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
			env.fog_sky_affect = 0.0
	if initial and simulation_clock != null and celestial_env != null:
		# Initial morning placement is applied on first _install (after terrain
		# build) so load duration cannot shift the opening sun angle. Done for
		# both initial modes so switching to live light lands on morning.
		_stand_needs_initial_morning = true
	elif simulation_clock != null and not initial:
		_celestial_clock_start_s = simulation_clock.get_time_seconds() - float(_last_light_state.get("elapsed_s", 0.0))
	_apply_lighting(0.0, true)


func toggle_sun_mode() -> void:
	set_dynamic_sun_enabled(not dynamic_sun_enabled)


func toggle_pause() -> void:
	set_paused(not bool(simulation_clock.paused) if simulation_clock != null else false)


func set_paused(value: bool) -> void:
	if simulation_clock == null:
		return
	simulation_clock.set_paused(value)
	_apply_lighting(0.0, true)


func set_time_scale(value: float) -> void:
	if simulation_clock == null:
		return
	simulation_clock.set_time_scale(maxf(0.0, value))
	_apply_lighting(0.0, true)


func scale_time_faster() -> void:
	if simulation_clock == null:
		return
	var cur: float = float(simulation_clock.time_scale)
	var next_s: float = _time_scale_ladder[_time_scale_ladder.size() - 1]
	for s_value in _time_scale_ladder:
		if float(s_value) > cur * 1.01:
			next_s = float(s_value)
			break
	simulation_clock.set_time_scale(next_s)
	if bool(simulation_clock.paused):
		simulation_clock.set_paused(false)
	_apply_lighting(0.0, true)


func scale_time_slower() -> void:
	if simulation_clock == null:
		return
	var cur: float = float(simulation_clock.time_scale)
	var next_s: float = float(_time_scale_ladder[0])
	for i in range(_time_scale_ladder.size() - 1, -1, -1):
		if float(_time_scale_ladder[i]) < cur * 0.99:
			next_s = float(_time_scale_ladder[i])
			break
	simulation_clock.set_time_scale(next_s)
	_apply_lighting(0.0, true)


func set_time_preset(preset_name: String) -> void:
	if simulation_clock == null or celestial_env == null:
		return
	var obs: Dictionary = _stand_observer_fixed()
	var target_t: float = celestial_env.seek_sun_preset_time(
		"earth",
		obs["position_fixed"],
		obs["local_up_fixed"],
		preset_name,
		simulation_clock.get_time_seconds()
	)
	simulation_clock.set_time(target_t)
	var idx: int = _sun_preset_order.find(preset_name.to_lower())
	if idx >= 0:
		_sun_preset_index = idx
	_apply_lighting(0.0, true)


func cycle_sun_preset() -> void:
	_sun_preset_index = (_sun_preset_index + 1) % _sun_preset_order.size()
	set_time_preset(_sun_preset_order[_sun_preset_index])


func set_moon_phase(phase_key: String) -> void:
	if simulation_clock == null or celestial_env == null:
		return
	var key: String = phase_key.strip_edges().to_lower()
	var target_f: float = -1.0
	var waxing: bool = true
	var label: String = phase_key
	match key:
		"new", "новолуние":
			target_f = 0.0
			waxing = false
			label = "новолуние"
		"first_quarter", "q1", "1-я четверть":
			target_f = 0.5
			waxing = true
			label = "1-я четверть"
		"full", "полнолуние":
			target_f = 1.0
			waxing = false
			label = "полнолуние"
		"last_quarter", "q3", "3-я четверть":
			target_f = 0.5
			waxing = false
			label = "3-я четверть"
		_:
			return
	var obs: Dictionary = _stand_observer_fixed()
	var target_t: float = celestial_env.seek_visible_moon_phase_time(
		"earth",
		obs["position_fixed"],
		obs["local_up_fixed"],
		"moon",
		target_f,
		waxing,
		simulation_clock.get_time_seconds(),
		0.3,
		0.12
	)
	simulation_clock.set_time(target_t)
	_moon_phase_label = label
	_apply_lighting(0.0, true)


func set_cloud_amount(value: float) -> void:
	var clamped: float = clampf(value, 0.0, 1.0)
	if _celestial_sky_material != null:
		_celestial_sky_material.set_shader_parameter("cloud_amount", clamped)
	for i in range(_cloud_amount_ladder.size()):
		if is_equal_approx(float(_cloud_amount_ladder[i]), clamped):
			_cloud_amount_index = i
			break
	_apply_lighting(0.0, true)


func cycle_cloud_amount() -> void:
	_cloud_amount_index = (_cloud_amount_index + 1) % _cloud_amount_ladder.size()
	set_cloud_amount(float(_cloud_amount_ladder[_cloud_amount_index]))


func cycle_moon_phase() -> void:
	_moon_phase_index = (_moon_phase_index + 1) % _moon_phase_order.size()
	set_moon_phase(String(_moon_phase_order[_moon_phase_index].key))


func step_sim_time(seconds: float) -> void:
	if simulation_clock == null:
		return
	simulation_clock.step(seconds)
	_apply_lighting(0.0, true)


func _apply_lighting(dt: float, force_panel: bool = false) -> void:
	if simulation_clock == null or celestial_env == null or camera.environment == null:
		return
	var env := camera.environment
	if not dynamic_sun_enabled:
		var fixed_sin: float = (_fixed_sun_basis.z.normalized()).dot(Vector3.UP)
		_last_light_state = {
			"mode": "fixed",
			"dynamic_sun": false,
			"time_s": simulation_clock.get_time_seconds(),
			"elapsed_s": simulation_clock.get_time_seconds() - _celestial_clock_start_s,
			"time_scale": simulation_clock.time_scale,
			"paused": simulation_clock.paused,
			"sun_elevation_sine": fixed_sin,
			"sun_elevation_deg": rad_to_deg(asin(clampf(fixed_sin, -1.0, 1.0))),
			"sun_energy": sun.light_energy,
			"sun_above_horizon": fixed_sin > 0.0,
			"moon_lit_fraction": 0.0,
			"moon_above_horizon": false,
			"moonlight_brightness": 0.0,
			"provider_calls": 0,
			"moon_phase_label": _moon_phase_label,
		}
	else:
		var obs: Dictionary = _stand_observer_fixed()
		var pos_fixed: Vector3 = obs["position_fixed"]
		var up_fixed: Vector3 = obs["local_up_fixed"]
		var s: Dictionary = celestial_env.sample_for_body("earth", pos_fixed, up_fixed, ["moon"])
		if bool(s.get("valid", false)):
			var sun_dir_fixed: Vector3 = s.get("direction_to_star", Vector3.UP)
			var basis_fixed_to_lab: Basis = _lab_to_fixed_basis.transposed()
			var sun_dir_lab: Vector3 = (basis_fixed_to_lab * sun_dir_fixed).normalized()
			var sun_elev_sin: float = float(s.get("star_elevation_sine", sun_dir_lab.y))
			sun.basis = CelestialEnvironmentScript.sun_light_basis(sun_dir_lab)
			var sun_st: Dictionary = celestial_env.sun_light_state(sun_elev_sin, _fixed_sun_energy)
			sun.light_energy = float(sun_st.get("energy", 0.0))
			sun.light_color = (sun_st.get("color", Color.WHITE) as Color).lerp(
				_fixed_sun_color, float(sun_st.get("day_factor", 1.0)) * 0.7
			)

			_celestial_sky_material.set_shader_parameter("sunward", sun_dir_lab)
			_celestial_sky_material.set_shader_parameter(
				"eye", maxf(0.0, pos_fixed.length() - _lab_fixed_origin.length())
			)
			var viewport_h: float = maxf(1.0, get_viewport().get_visible_rect().size.y)
			var pixel_angle: float = 2.0 * tan(deg_to_rad(camera.fov) * 0.5) / viewport_h
			_celestial_sky_material.set_shader_parameter("pixel_angle", maxf(pixel_angle, 0.00002))

			var moon_lit: float = 0.0
			var moon_elev_sin: float = 0.0
			if s.targets.has("moon"):
				var mt: Dictionary = s.targets["moon"]
				var moon_dir_lab: Vector3 = (basis_fixed_to_lab * Vector3(mt.get("direction", Vector3.UP))).normalized()
				var moon_sun_lab: Vector3 = (basis_fixed_to_lab * Vector3(mt.get("to_star_direction", Vector3.UP))).normalized()
				var basis_moon_to_lab: Basis = (basis_fixed_to_lab * (mt.get("basis_in_frame", Basis.IDENTITY) as Basis)).orthonormalized()
				_celestial_sky_material.set_shader_parameter(
					"moon_disc",
					Vector4(moon_dir_lab.x, moon_dir_lab.y, moon_dir_lab.z, float(mt.get("angular_radius_rad", 0.0045)))
				)
				_celestial_sky_material.set_shader_parameter("moon_frame", basis_moon_to_lab.transposed())
				_celestial_sky_material.set_shader_parameter("moon_sun_dir", moon_sun_lab)
				moon_lit = float(mt.get("lit_fraction", 0.0))
				var up_lab: Vector3 = (basis_fixed_to_lab * up_fixed).normalized()
				moon_elev_sin = up_lab.dot(moon_dir_lab)

			var ml: Dictionary = celestial_env.compute_moonlight(s, "moon")
			var ml_b: float = float(ml.get("brightness", 0.0))
			var amb: Dictionary = celestial_env.ambient_light_state(sun_elev_sin, ml_b)
			env.ambient_light_color = (amb.get("color", _fixed_ambient_color) as Color).lerp(
				_fixed_ambient_color, float(amb.get("day_t", 0.0)) * 0.6
			)
			env.ambient_light_energy = float(amb.get("energy", 0.53))
			env.fog_light_color = (sun_st.get("color", Color.WHITE) as Color).lerp(
				env.ambient_light_color, float(amb.get("night_t", 0.0))
			)
			env.fog_light_energy = clampf(env.ambient_light_energy / 0.54, 0.08, 1.1)

			var time_label: String = (
				"день" if sun_elev_sin >= 0.35
				else ("низкое солнце" if sun_elev_sin >= 0.0
					else ("сумерки" if sun_elev_sin >= -0.18 else "ночь"))
			)
			_last_light_state = {
				"mode": "dynamic",
				"dynamic_sun": true,
				"time_label": time_label,
				"cloud_amount": float(_celestial_sky_material.get_shader_parameter("cloud_amount")),
				"time_s": float(s.get("time_s", simulation_clock.get_time_seconds())),
				"elapsed_s": simulation_clock.get_time_seconds() - _celestial_clock_start_s,
				"time_scale": simulation_clock.time_scale,
				"paused": simulation_clock.paused,
				"sun_elevation_sine": sun_elev_sin,
				"sun_elevation_deg": rad_to_deg(asin(clampf(sun_elev_sin, -1.0, 1.0))),
				"sun_energy": sun.light_energy,
				"sun_above_horizon": sun_elev_sin > 0.0,
				"moon_lit_fraction": moon_lit,
				"moon_elevation_sine": moon_elev_sin,
				"moon_above_horizon": moon_elev_sin > 0.0,
				"moonlight_brightness": ml_b,
				"moon_phase_label": _moon_phase_label,
				"moon_direction_lab": (basis_fixed_to_lab * Vector3(s.targets["moon"].get("direction", Vector3.UP))).normalized() if s.targets.has("moon") else Vector3.UP,
				"provider_calls": int(s.get("provider_calls", 0)),
				"sun_basis_z": sun.basis.z,
				"sun_direction_lab": sun_dir_lab,
			}
	_light_panel_accum += dt
	if force_panel or _light_panel_accum >= 0.2:
		_light_panel_accum = 0.0
		if panel != null and panel.has_method("update_lighting_display"):
			panel.update_lighting_display(_last_light_state, String(_last_light_state.get("time_label", "")))


var _perf_trace_enabled: bool = false
var _perf_trace_us: Array = []


func set_perf_trace_enabled(value: bool) -> void:
	_perf_trace_enabled = value
	if value:
		_perf_trace_us.clear()


func reset_perf_trace() -> void:
	_perf_trace_us.clear()


func get_perf_trace_summary() -> Dictionary:
	var sorted: Array = _perf_trace_us.duplicate()
	sorted.sort()
	var n: int = sorted.size()
	if n == 0:
		return {"count": 0}
	var sum_ms: float = 0.0
	for v in sorted:
		sum_ms += float(v)
	return {
		"count": n,
		"mean_ms": sum_ms / float(n),
		"median_ms": float(sorted[int(n * 0.5)]),
		"p95_ms": float(sorted[mini(int(n * 0.95), n - 1)]),
		"max_ms": float(sorted[n - 1]),
		"fps_engine": Engine.get_frames_per_second(),
	}


func get_performance_snapshot() -> Dictionary:
	var process_ms: float = float(Performance.get_monitor(Performance.TIME_PROCESS)) * 1000.0
	return {
		"fps": Engine.get_frames_per_second(),
		"process_ms": process_ms,
		"draw_calls": int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)),
		"objects": int(Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME)),
		"primitives": int(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)),
		"dynamic_sun": dynamic_sun_enabled,
		"time_scale": float(simulation_clock.time_scale) if simulation_clock != null else -1.0,
		"paused": simulation_clock.paused if simulation_clock != null else false,
	}


func get_lighting_snapshot() -> Dictionary:
	_apply_lighting(0.0, false)
	var out: Dictionary = _last_light_state.duplicate(true)
	out["dynamic_sun"] = dynamic_sun_enabled
	out["sun_basis_z"] = sun.basis.z
	out["ambient_energy"] = camera.environment.ambient_light_energy if camera.environment != null else 0.0
	out["background_mode"] = camera.environment.background_mode if camera.environment != null else -1
	return out


func _exit_tree() -> void:
	if job.is_started():
		job.wait_to_finish()
	if celestial_system_ref != null and is_instance_valid(celestial_system_ref):
		celestial_system_ref.free()
	celestial_system_ref = null
