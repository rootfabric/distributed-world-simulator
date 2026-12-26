extends "res://scripts/world/earth/procedural_earth_world.gd"

# The fixed frame of the voxel lattice is tangent at the initial spawn.
# Camera-relative rendering keeps local offsets precise anywhere on the planet.
# Only the render mesh and its sky follow the active camera (including free flight).
const Elevation = preload("res://scripts/research/earth_flight/elevation.gd")
const Precipitation = preload("precipitation.gd")
const LATITUDE := 46.61796054129612
const LONGITUDE := 8.038282105516958
const SITE_Z_M := -60.0
const SITE_ELEVATION_M := 969.0
const SITE_RADII_M := Vector2(132.0, 265.0)

var render_enabled := true
# Shared by local and remote avatar projection when PLANET is active.
var planet_chart
var _surface
var _sky_environment: Environment
var _solar_direction: Vector3
# A non-null inherited pipeline would activate procedural terrain on teleport.
var _environment_pipeline := EarthRulePipelineScript.new()
var conditions := {}
var _precipitation: Precipitation
var _dig_anchor: Transform3D
var _dig_material: ShaderMaterial


func setup(
	logger_reference = null, _r3c3_staged_geometry: bool = false,
	_r3c21_frame_paced_presentation: bool = false
) -> bool:
	if initialized:
		return true
	logger = logger_reference
	body_config = _load_json(BODY_CONFIG_PATH)
	lod_config = _load_json(LOD_CONFIG_PATH)
	if body_config.is_empty() or lod_config.is_empty():
		return false
	_apply_config()
	if not is_equal_approx(planet_radius_m, Elevation.RADIUS):
		return false
	surface_center_direction = get_canonical_spawn_direction()
	surface_east = _make_east(surface_center_direction)
	surface_north = surface_center_direction.cross(surface_east)
	var site := surface_center_direction * (planet_radius_m + SITE_ELEVATION_M) - surface_north * SITE_Z_M
	if not _environment_pipeline.setup():
		return false
	_solar_direction = (surface_east * 0.67 + surface_center_direction * 0.92 - surface_north * 0.32).normalized()
	_surface = load("res://scripts/research/earth_flight/surface.gd").new() if render_enabled else Elevation.new()
	# Terrain transform and shader phase must use the very same render eye.
	# Physics interpolation would move the mesh back to a previous camera.
	_surface.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_surface.name = "EarthFlight"
	add_child(_surface)
	if render_enabled:
		_setup_renderer()
	else:
		_surface.setup_fields()
	_surface.grade_site(site, SITE_ELEVATION_M, SITE_RADII_M)
	if render_enabled:
		# The terrain lattice shares the spawn tangent frame with the voxel chart.
		_surface.set_lattice_chart(surface_center_direction, surface_east)
	surface_anchor_world = get_surface_point(surface_center_direction)
	current_lod_tier = "continuous"
	_r3c3_global_ready = true
	_r3c3_local_ready = true
	initialized = true
	# Resolve the actual camera after input, interpolation and camera toggles.
	process_priority = 95
	set_process(render_enabled)
	_log_info("earth_flight_ready", get_canonical_spawn_snapshot())
	return true


func _setup_renderer() -> void:
	_sky_environment = Environment.new()
	_sky_environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	_sky_environment.ambient_light_color = Color(0.68, 0.75, 0.86)
	_sky_environment.ambient_light_energy = 0.54
	_sky_environment.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	_surface.setup(_sky_environment, false)
	_precipitation = Precipitation.new()
	_surface.add_child(_precipitation)
	if OS.get_environment("DWS_EARTH_MVP") == "1":
		_sky_environment.sky.sky_material.set_shader_parameter("moon_map",load("res://assets/lunar_flight/moon.jpg"))
	earth_light = _surface.sun
	earth_light.light_energy = 1.35


func update_for_view(
	_view_world_position: Vector3, new_render_origin_world: Vector3,
	_spectator_mode: bool, _delta: float = 0.0
) -> void:
	set_render_origin(new_render_origin_world)


func bind_dig_surface(anchor: Transform3D, mask: ImageTexture) -> ShaderMaterial:
	if not render_enabled:
		return null
	var ground: ShaderMaterial = _surface.terrain.material_override
	ground.set_shader_parameter("dig_mask", mask)
	# Clip both passes to the same patch, inside the half-cell mesh rim.
	var patch: AABB = preload("hill/hill_field.gd").PATCH.grow(-0.25)
	ground.set_shader_parameter("hill_min",patch.position)
	ground.set_shader_parameter("hill_max",patch.end)
	_dig_anchor = anchor
	_dig_material = ground.duplicate() as ShaderMaterial
	_dig_material.set_shader_parameter("dig_tile", true)
	_dig_material.set_shader_parameter("dig_mask", mask)
	return _dig_material


func _project_dig_surface(absolute_eye: Vector3, frame: Basis) -> void:
	var ground: ShaderMaterial = _surface.terrain.material_override
	# Subtract Earth-sized positions in double precision before sending floats.
	var inverse := _dig_anchor.basis.transposed()
	var chart_eye := inverse * (absolute_eye - _dig_anchor.origin)
	# Split into an exactly representable cube address and sub-cube offset.
	var tile := (chart_eye * 0.5).floor()
	var residual := chart_eye - tile * 2.0
	for material: ShaderMaterial in [ground, _dig_material]:
		material.set_shader_parameter("dig_active", true)
		material.set_shader_parameter("chart_tile", Vector3i(tile))
		material.set_shader_parameter("chart_eye", residual)
		material.set_shader_parameter("chart_frame", inverse * frame)
	for key in [&"climate_snow", &"frame", &"eye", &"base", &"sunward", &"phase", &"pad_delta",
			&"relief_mode", &"relief_center", &"joint_center", &"center_uv", &"cell", &"fraction", &"patch_origin", &"center0", &"center1", &"center2",
			&"lattice_cb", &"lattice_eb", &"lattice_nb"]:
		_dig_material.set_shader_parameter(key, ground.get_shader_parameter(key))


var surface_info := {}


func set_relief(profile: Elevation.Relief) -> void:
	_surface.relief = profile


func _process(_delta: float) -> void:
	if not initialized or not render_enabled:
		return
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return
	var local_eye := to_local(camera.global_position)
	var absolute_eye := render_to_world(local_eye)
	if absolute_eye.length_squared() < 1.0:
		return
	var up := absolute_eye.normalized()
	var east := _make_east(up)
	var frame := Basis(east, up, east.cross(up))
	var ground := get_surface_height(up)
	var pad: bool = (up - _surface.pad_center).length() * planet_radius_m <= SITE_RADII_M.x
	surface_info = _surface.relief.describe(up, ground, pad)
	var eye := absolute_eye.length() - planet_radius_m - ground
	var delta := (up - surface_center_direction) * planet_radius_m
	var phase := Vector2(delta.dot(surface_east), -delta.dot(surface_north))
	if camera.environment != _sky_environment:
		camera.environment = _sky_environment
	camera.far = maxf(eye, 0.0) + planet_radius_m * 2.6
	_surface.transform = Transform3D(frame, local_eye)
	_sky_environment.sky.sky_material.set_shader_parameter(
		"render_to_tangent", _surface.global_basis.transposed()
	)
	if OS.get_environment("DWS_EARTH_MVP") == "1":
		const Site = preload("res://scripts/world/moon_range/site.gd")
		var offset: Vector3 = surface_center_direction * Site.SEPARATION - absolute_eye
		var disc := frame.transposed()*offset.normalized()
		var sky := _sky_environment.sky.sky_material as ShaderMaterial
		var anchor := Basis(surface_east,surface_center_direction,-surface_north)
		var to_site := Site.TURN * anchor.transposed() * frame
		sky.set_shader_parameter("moon_disc",Vector4(disc.x,disc.y,disc.z,Site.MOON_RADIUS/offset.length()))
		sky.set_shader_parameter("moon_frame",Site.Chart.SITE * to_site)
		sky.set_shader_parameter("moon_light",to_site.transposed() * (Site.Chart.SITE.transposed() * Site.Chart.sunlight(environment_seconds)))
		sky.set_shader_parameter("pixel_angle",2.*tan(deg_to_rad(camera.fov)*.5)/get_viewport().get_visible_rect().size.y)
	var sun := Climate.sunlight(_solar_direction, environment_seconds, Climate.EARTH_DAY_S)
	conditions = Climate.weather(_environment_pipeline.sample_dem(up, ground), sun, environment_seconds)
	_surface.update_surface(frame, eye, ground, sun, phase, conditions)
	_precipitation.show_weather(conditions.weather if eye >= 0.0 and eye < 500.0 else "none")
	if _dig_material != null:
		_project_dig_surface(absolute_eye, frame)


func get_surface_height(direction_value: Vector3) -> float:
	var direction := direction_value.normalized()
	if planet_chart != null:
		return planet_chart.surface(planet_chart.anchor.transposed() * direction)
	return _surface.get_surface_height(direction)


func get_canonical_spawn_direction() -> Vector3:
	return Elevation.direction(LATITUDE, LONGITUDE)


func get_canonical_spawn_snapshot() -> Dictionary:
	var snapshot := super.get_canonical_spawn_snapshot()
	snapshot.merge({
		"id": "earth-alpine-polygon",
		"latitude_deg": LATITUDE,
		"longitude_deg": LONGITUDE,
		"elevation_m": SITE_ELEVATION_M,
	}, true)
	return snapshot


func find_biome_direction(_biome_name: String) -> Vector3:
	# The network world uses one origin for all peers regardless of local input.
	return get_canonical_spawn_direction()


func get_biome_name_at(direction: Vector3) -> String:
	return _environment_pipeline.biome_name(get_surface_state(direction).biome_code)


func get_surface_state(direction: Vector3, _lod_level: int = 0) -> Dictionary:
	var up := direction.normalized()
	var sun := Climate.sunlight(_solar_direction, environment_seconds, Climate.EARTH_DAY_S)
	return Climate.weather(_environment_pipeline.sample_dem(up, get_surface_height(up)), sun, environment_seconds)


func reload_rules() -> bool:
	# The DEM and grading parameters are fixed for the life of this world.
	return false
