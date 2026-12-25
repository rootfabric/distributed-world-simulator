extends Node3D

## Test harness for Moon-surface sky (lunar_flight/sky.gd update_celestial)
## driven by CelestialEnvironment over a moon-only CelestialSystem filter.

const SimulationClockScript = preload("res://scripts/simulation/time/simulation_clock.gd")
const CelestialSystemScript = preload("res://scripts/world/planetary/celestial_system.gd")
const CelestialEnvironmentScript = preload("res://scripts/simulation/celestial/celestial_environment.gd")
const LunarSkyScript = preload("res://scripts/research/lunar_flight/sky.gd")

var simulation_clock
var csys
var cenv
var sky_helper
var env: Environment
var cam: Camera3D
var sun_light: DirectionalLight3D
var hud: Label
var obs_base := Vector3(1737400.0, 0.0, 0.0)
var obs_fixed := Vector3(1737404.0, 0.0, 0.0)
var local_up := Vector3.RIGHT


func _ready() -> void:
	simulation_clock = SimulationClockScript.new()
	simulation_clock.setup({"initial_time_s": 23667042.900366, "time_scale": 1.0, "paused": false})
	csys = CelestialSystemScript.new()
	var only_moon: Array[String] = ["moon"]
	csys.setup(only_moon, simulation_clock, "moon-sky-harness")
	cenv = CelestialEnvironmentScript.new()
	cenv.setup(csys)

	env = Environment.new()
	sky_helper = LunarSkyScript.new()
	sky_helper.setup(env)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.45, 0.52, 0.68)
	env.ambient_light_energy = 0.04
	env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	env.fog_enabled = false

	# Tangent ground disc at sub-Earth point (+X is local up here).
	var up := local_up
	var east_t := Vector3(0, 1, 0)
	var z_t: Vector3 = east_t.cross(up).normalized()
	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(4000.0, 4000.0)
	ground.mesh = plane
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.46, 0.45, 0.44)
	mat.roughness = 0.95
	ground.material_override = mat
	add_child(ground)
	ground.basis = Basis(east_t, up, z_t).orthonormalized()
	ground.position = obs_base

	sun_light = DirectionalLight3D.new()
	sun_light.shadow_enabled = false
	add_child(sun_light)

	cam = Camera3D.new()
	cam.fov = 65.0
	cam.near = 0.1
	cam.far = 50000000.0
	cam.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	add_child(cam)
	cam.position = obs_fixed
	cam.current = true
	cam.environment = env

	var layer := CanvasLayer.new()
	add_child(layer)
	hud = Label.new()
	hud.position = Vector2(24, 18)
	hud.add_theme_font_size_override("font_size", 20)
	hud.add_theme_color_override("font_color", Color(0.92, 0.98, 0.95))
	hud.add_theme_color_override("font_shadow_color", Color.BLACK)
	layer.add_child(hud)
	_update_sky()


func _process(dt: float) -> void:
	if simulation_clock != null:
		simulation_clock.advance(dt)
	if cam != null and is_instance_valid(cam) and not cam.current:
		cam.make_current()
	_update_sky()


func _exit_tree() -> void:
	if csys != null and is_instance_valid(csys):
		csys.free()
	csys = null


func _update_sky() -> void:
	if cenv == null or cam == null:
		return
	var s: Dictionary = cenv.sample_for_body("moon", obs_fixed, local_up, ["earth"])
	if not bool(s.get("valid", false)) or not s.targets.has("earth"):
		return
	var et: Dictionary = s.targets["earth"]
	var t_now: float = float(s.get("time_s", 0.0))
	var moon_fixed_id: String = csys.get_body_fixed_frame_id("moon")
	var earth_fixed_id: String = csys.get_body_fixed_frame_id("earth")
	var root_id: String = csys.get_root_frame_id()
	var earth_pole: Vector3 = csys.transform_direction(Vector3.UP, earth_fixed_id, moon_fixed_id, t_now).normalized()
	var obs_root: Vector3 = csys.transform_point(obs_fixed, moon_fixed_id, root_id, t_now)
	var e_center: Vector3 = csys.get_body_center("earth", t_now)
	var sub_root: Vector3 = (obs_root - e_center).normalized()
	var sub_earth: Vector3 = csys.transform_direction(sub_root, root_id, earth_fixed_id, t_now).normalized()
	var sub_u: float = fposmod(0.5 + atan2(-sub_earth.z, sub_earth.x) / TAU, 1.0)

	var vp_h: float = maxf(1.0, get_viewport().get_visible_rect().size.y)
	var pixel_angle: float = 2.0 * tan(deg_to_rad(cam.fov) * 0.5) / vp_h
	# Harness world axes ARE moon/fixed coordinates; ray space is world space.
	sky_helper.update_celestial(
		Basis.IDENTITY,
		s.direction_to_star,
		et.get("direction", Vector3.RIGHT),
		float(et.get("angular_radius_rad", 0.019)),
		earth_pole,
		et.get("to_star_direction", Vector3.UP),
		sub_u,
		pixel_angle
	)
	var sun_dir: Vector3 = s.direction_to_star
	sun_light.basis = CelestialEnvironmentScript.sun_light_basis(sun_dir)
	var sin_sun: float = float(s.get("star_elevation_sine", 0.0))
	var amb: Dictionary = cenv.ambient_light_state(sin_sun, 0.0)
	env.ambient_light_energy = float(amb.get("energy", 0.2)) * 0.12 + 0.015
	if hud != null:
		hud.text = "Луна (moon-only filter)   солнце %+.1f°   Земля фаза %.0f%%   t=%.0f" % [
			rad_to_deg(asin(clampf(sin_sun, -1.0, 1.0))),
			float(et.get("lit_fraction", 0.0)) * 100.0,
			t_now,
		]


func is_harness_ready() -> bool:
	return cenv != null and cam != null and cam.current


func set_star_intensity(v: float) -> void:
	sky_helper.shader.set_shader_parameter("star_intensity", v)


func set_paused(value: bool) -> void:
	simulation_clock.set_paused(value)


func advance_time(seconds: float) -> void:
	simulation_clock.set_time(simulation_clock.get_time_seconds() + seconds)
	_update_sky()


func set_time_seconds(t: float) -> void:
	simulation_clock.set_time(t)
	_update_sky()


func aim_camera_moon_dir(dir_moon_fixed: Vector3, fov_deg: float = 65.0) -> void:
	var d: Vector3 = dir_moon_fixed.normalized()
	var up_hint: Vector3 = local_up if absf(d.dot(local_up)) < 0.98 else Vector3.FORWARD
	cam.look_at(cam.global_position + d * 100.0, up_hint)
	cam.fov = clampf(fov_deg, 1.0, 120.0)
	_update_sky()


func aim_at_earth(fov_deg: float = 25.0) -> void:
	var s: Dictionary = cenv.sample_for_body("moon", obs_fixed, local_up, ["earth"])
	aim_camera_moon_dir(s.targets["earth"]["direction"], fov_deg)


func aim_at_sun(fov_deg: float = 40.0) -> void:
	var s: Dictionary = cenv.sample_for_body("moon", obs_fixed, local_up, ["earth"])
	aim_camera_moon_dir(s.direction_to_star, fov_deg)


func get_lighting_snapshot() -> Dictionary:
	var s: Dictionary = cenv.sample_for_body("moon", obs_fixed, local_up, ["earth"])
	var out: Dictionary = {
		"ready": is_harness_ready(),
		"time_s": simulation_clock.get_time_seconds(),
		"paused": simulation_clock.paused,
		"sun_elevation_sine": float(s.get("star_elevation_sine", 0.0)),
		"sun_direction_moon_fixed": s.get("direction_to_star", Vector3.UP),
		"cam_forward": -cam.global_basis.z,
		"cam_right": cam.global_basis.x,
		"cam_up": cam.global_basis.y,
	}
	if s.get("targets", {}).has("earth"):
		out["earth_lit_fraction"] = float(s.targets["earth"]["lit_fraction"])
		out["earth_direction_moon_fixed"] = s.targets["earth"]["direction"]
		out["earth_angular_radius_rad"] = float(s.targets["earth"]["angular_radius_rad"])
	return out
