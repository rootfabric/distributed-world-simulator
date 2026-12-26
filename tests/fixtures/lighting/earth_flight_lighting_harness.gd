extends Node3D

## Test harness for real EarthApp + EarthFlightWorld lighting through Godot MCP.
## Offline (no network). Camera is anchored at a fixed position in earth/fixed
## relative to the world's current render origin (kept above local terrain).

const EarthAppScript = preload("res://scripts/app/earth_app.gd")

var app
var cam: Camera3D
var hud: Label
var desired_p_fixed := Vector3.ZERO
var _pos_initialized := false


func _ready() -> void:
	process_priority = -10 # After EarthApp._process (0), before EarthFlightWorld (95).
	OS.set_environment("DWS_EARTH_MVP", "1")
	app = EarthAppScript.new()
	app.name = "EarthAppUnderTest"
	app.runtime_role = "game-client"
	app.presentation_enabled = false
	app.local_input_enabled = false
	add_child(app)

	cam = Camera3D.new()
	cam.name = "HarnessCamera"
	cam.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	cam.fov = 62.0
	cam.near = 0.2
	app.earth_world.add_child(cam)
	cam.current = true

	var up_dir: Vector3 = (app.earth_world.get_canonical_spawn_direction() as Vector3).normalized()
	# Elevated overlook above surrounding Alpine peaks for unobstructed sky view.
	desired_p_fixed = app.earth_world.get_surface_point(up_dir) + up_dir * 1200.0

	var layer := CanvasLayer.new()
	add_child(layer)
	hud = Label.new()
	hud.position = Vector2(24, 18)
	hud.add_theme_font_size_override("font_size", 20)
	hud.add_theme_color_override("font_color", Color(0.92, 0.98, 0.95))
	hud.add_theme_color_override("font_shadow_color", Color.BLACK)
	layer.add_child(hud)


func _process(_dt: float) -> void:
	if app == null or cam == null or not is_instance_valid(cam):
		return
	if not cam.current:
		cam.make_current()
	if app.earth_world != null and app.earth_world.get_render_origin() is Vector3:
		# Keep local_eye = position in earth_world local frame so that
		# absolute_eye = local_eye + render_origin equals desired_p_fixed.
		cam.position = desired_p_fixed - app.earth_world.get_render_origin()
		_pos_initialized = true
	_update_hud()


func _local_up_fixed() -> Vector3:
	var ro: Vector3 = app.earth_world.get_render_origin()
	var p: Vector3 = cam.position + ro
	return p.normalized() if p.length_squared() > 1.0 else Vector3.UP


func _update_hud() -> void:
	if hud == null or app == null:
		return
	var st: Dictionary = app.get_lighting_status()
	hud.text = "EarthApp / EarthFlightWorld   солнце %+.1f°   Луна %.0f%%   %s" % [
		float(st.get("sun_elevation_deg", 0.0)),
		float(st.get("moon_lit_fraction", 0.0)) * 100.0,
		"пауза" if bool(st.get("paused", false)) else "идёт время",
	]


func is_harness_ready() -> bool:
	return (
		_pos_initialized
		and app != null
		and bool(app.get("initialized"))
		and cam != null
		and is_instance_valid(cam)
		and app.earth_world.get("_sky_environment") != null
	)


func set_sun_preset(preset: String) -> Dictionary:
	return app.apply_lighting_sun_preset(preset)


func set_moon_phase(phase: String) -> Dictionary:
	return app.apply_lighting_moon_phase(phase)


func set_paused(value: bool) -> void:
	app.simulation_clock.set_paused(value)


func aim_camera_fixed_dir(dir_fixed: Vector3, fov_deg: float = 62.0) -> void:
	_place_camera_now()
	var basis_fixed_to_world: Basis = app.earth_world.global_basis
	var dir_w: Vector3 = (basis_fixed_to_world * dir_fixed.normalized()).normalized()
	var up_w: Vector3 = (basis_fixed_to_world * _local_up_fixed()).normalized()
	if absf(dir_w.dot(up_w)) > 0.98:
		up_w = Vector3.RIGHT
	cam.look_at(cam.global_position + dir_w * 100.0, up_w)
	cam.fov = clampf(fov_deg, 1.0, 120.0)


func aim_horizon_fixed(azimuth_dir_fixed: Vector3, elevation_rad: float, fov_deg: float = 65.0) -> void:
	_place_camera_now()
	var up_fixed: Vector3 = _local_up_fixed()
	var h_dir: Vector3 = azimuth_dir_fixed.normalized() - up_fixed * azimuth_dir_fixed.normalized().dot(up_fixed)
	if h_dir.length_squared() < 1.0e-8:
		h_dir = Vector3.RIGHT
	h_dir = h_dir.normalized()
	var view_fixed: Vector3 = (h_dir * cos(elevation_rad) + up_fixed * sin(elevation_rad)).normalized()
	aim_camera_fixed_dir(view_fixed, fov_deg)


func _place_camera_now() -> void:
	if app.earth_world != null:
		cam.position = desired_p_fixed - app.earth_world.get_render_origin()


func get_shader_debug() -> Dictionary:
	var sky_mat: ShaderMaterial = app.earth_world.get("_sky_environment").sky.sky_material
	return {
		"eye": sky_mat.get_shader_parameter("eye"),
		"base": sky_mat.get_shader_parameter("base"),
		"sunward": sky_mat.get_shader_parameter("sunward"),
		"pixel_angle": sky_mat.get_shader_parameter("pixel_angle"),
		"cloud_amount": sky_mat.get_shader_parameter("cloud_amount"),
		"cam_pos": cam.position,
		"render_origin": app.earth_world.get_render_origin(),
		"local_up_fixed": _local_up_fixed(),
	}


func set_sky_cloud_amount(v: float) -> void:
	var sky_mat: ShaderMaterial = app.earth_world.get("_sky_environment").sky.sky_material
	sky_mat.set_shader_parameter("cloud_amount", clampf(v, 0.0, 1.0))


func set_star_intensity(v: float) -> void:
	var sky_mat: ShaderMaterial = app.earth_world.get("_sky_environment").sky.sky_material
	sky_mat.set_shader_parameter("star_intensity", v)


func get_lighting_snapshot() -> Dictionary:
	var st: Dictionary = app.get_lighting_status()
	st["ready"] = is_harness_ready()
	if cam == null or not is_instance_valid(cam):
		return st
	var basis_world_to_fixed: Basis = app.earth_world.global_basis.transposed()
	st["cam_forward_fixed"] = (basis_world_to_fixed * (-cam.global_basis.z)).normalized()
	st["cam_right_fixed"] = (basis_world_to_fixed * cam.global_basis.x).normalized()
	st["cam_up_fixed"] = (basis_world_to_fixed * cam.global_basis.y).normalized()
	st["local_up_fixed"] = _local_up_fixed()
	var cs: Dictionary = app.earth_world.get("last_celestial_sample")
	if cs is Dictionary and cs.has("direction_to_star"):
		st["sun_direction_fixed"] = cs["direction_to_star"]
	if cs is Dictionary and cs.get("targets", {}).has("moon"):
		st["moon_direction_fixed"] = cs.targets["moon"]["direction"]
	return st
