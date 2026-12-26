extends Node3D

## Test harness for Moon-surface sky driven by the REAL moon_range/view.gd
## (_apply_celestial_sky — the exact method called by MoonView.render) so
## production SITE / global_transform / render_to_tangent conversions are
## covered by graphical MCP screenshots, not bypassed.

const SimulationClockScript = preload("res://scripts/simulation/time/simulation_clock.gd")
const CelestialSystemScript = preload("res://scripts/world/planetary/celestial_system.gd")
const CelestialEnvironmentScript = preload("res://scripts/simulation/celestial/celestial_environment.gd")
const MoonViewScript = preload("res://scripts/world/moon_range/view.gd")
const SurfaceConst = preload("res://scripts/research/lunar_flight/surface.gd")

var simulation_clock
var csys
var cenv
var mv
var mv_holder: Node3D
var ground: MeshInstance3D
var sun_light: DirectionalLight3D
var cam: Camera3D
var hud: Label
var obs_base := Vector3(1737400.0, 0.0, 0.0)
var obs_fixed := Vector3(1737404.0, 0.0, 0.0)
var local_up := Vector3.RIGHT
var last_frame := Basis.IDENTITY


func _ready() -> void:
	simulation_clock = SimulationClockScript.new()
	simulation_clock.setup({"initial_time_s": 23667042.900366, "time_scale": 1.0, "paused": false})
	csys = CelestialSystemScript.new()
	var only_moon: Array[String] = ["moon"]
	csys.setup(only_moon, simulation_clock, "moon-sky-harness")
	cenv = CelestialEnvironmentScript.new()
	cenv.setup(csys)

	# Holder with a non-trivial rotation simulates _moon_view placement in render
	# world. MoonView's SITE basis maps local eye -> moon/fixed radial.
	mv_holder = Node3D.new()
	mv_holder.basis = Basis(Vector3(0.25, 0.85, 0.45).normalized(), 0.65).orthonormalized()
	add_child(mv_holder)

	mv = MoonViewScript.new()
	mv.name = "RealMoonViewSky"
	mv_holder.add_child(mv)
	mv.add_child(mv.surface)
	# Surface field-initialized nodes are normally attached by Surface.setup();
	# attach them here so SceneTree owns and frees them in normal tree order.
	for s_node in [mv.surface.terrain, mv.surface.stones, mv.surface.sun]:
		if s_node != null and is_instance_valid(s_node) and s_node.get_parent() == null:
			mv.surface.add_child(s_node)
	# Attach remaining field-initialized helper nodes so the SceneTree owns and
	# destroys them in normal tree order (no orphan leaks on exit).
	if mv.mesh != null and is_instance_valid(mv.mesh) and mv.mesh.get_parent() == null:
		mv.add_child(mv.mesh)
	if mv.stream != null and mv.stream is Node and mv.stream.get_parent() == null:
		mv.add_child(mv.stream)
	mv.surface.transform = Transform3D.IDENTITY
	mv.origin = SurfaceConst.Chart.SITE.y * (SurfaceConst.MOON_RADIUS + 50.0)
	mv.sky.setup(mv.env)
	mv.env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	mv.env.ambient_light_color = Color(0.45, 0.52, 0.68)
	mv.env.ambient_light_energy = 0.04
	mv.env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	mv.celestial_lighting_env = cenv
	mv.celestial_system = csys

	ground = MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(4000.0, 4000.0)
	ground.mesh = plane
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.46, 0.45, 0.44)
	mat.roughness = 0.95
	ground.material_override = mat
	add_child(ground)

	sun_light = DirectionalLight3D.new()
	sun_light.shadow_enabled = false
	add_child(sun_light)

	cam = Camera3D.new()
	cam.fov = 65.0
	cam.near = 0.1
	cam.far = 50000000.0
	cam.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	add_child(cam)
	cam.current = true
	cam.environment = mv.env

	var layer := CanvasLayer.new()
	add_child(layer)
	hud = Label.new()
	hud.position = Vector2(24, 18)
	hud.add_theme_font_size_override("font_size", 20)
	hud.add_theme_color_override("font_color", Color(0.92, 0.98, 0.95))
	hud.add_theme_color_override("font_shadow_color", Color.BLACK)
	layer.add_child(hud)
	_place_observer()
	_update_sky()


func _exit_tree() -> void:
	if csys != null and is_instance_valid(csys):
		csys.free()
	csys = null


func _fixed_to_world_dir(v_moon_fixed: Vector3) -> Vector3:
	var SITE: Basis = SurfaceConst.Chart.SITE
	return (mv.global_transform.basis * (SITE.transposed() * v_moon_fixed)).normalized()


func _place_observer() -> void:
	# Place ground tangent under camera in world coordinates.
	var up_world: Vector3 = _fixed_to_world_dir(local_up)
	ground.global_position = cam.global_position - up_world * 4.0
	var east_w: Vector3 = Vector3.FORWARD.cross(up_world).normalized()
	if east_w.length_squared() < 0.01:
		east_w = Vector3.RIGHT
	ground.global_basis = Basis(east_w, up_world, east_w.cross(up_world)).orthonormalized()


func _process(dt: float) -> void:
	if simulation_clock != null:
		simulation_clock.advance(dt)
	if cam != null and is_instance_valid(cam) and not cam.current:
		cam.make_current()
	_update_sky()


func _update_sky() -> void:
	if cenv == null or cam == null or mv == null:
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

	# Mirror MoonView.render's frame and surface.transform computation so
	# surface.global_basis is realistic, then call the production sky helper.
	var SITE: Basis = SurfaceConst.Chart.SITE
	var eye_local: Vector3 = SITE.transposed() * (obs_fixed - mv.origin)
	var radial: Vector3 = mv.origin + SITE * eye_local
	var up_f: Vector3 = radial.normalized()
	var east_f: Vector3 = Vector3.UP.cross(up_f)
	if east_f.length_squared() < 1.0e-8:
		east_f = Vector3.FORWARD.cross(up_f)
	east_f = east_f.normalized()
	var frame: Basis = Basis(east_f, up_f, east_f.cross(up_f)).orthonormalized()
	last_frame = frame
	mv.surface.transform = Transform3D(SITE.transposed() * frame, eye_local)

	var vp_h: float = maxf(1.0, get_viewport().get_visible_rect().size.y)
	mv._apply_celestial_sky(
		frame,
		cam.fov,
		vp_h,
		s.direction_to_star,
		et.get("direction", Vector3.RIGHT),
		float(et.get("angular_radius_rad", 0.019)),
		earth_pole,
		et.get("to_star_direction", Vector3.UP),
		sub_u
	)

	var sun_world: Vector3 = _fixed_to_world_dir(s.direction_to_star)
	sun_light.basis = CelestialEnvironmentScript.sun_light_basis(sun_world)
	var sin_sun: float = float(s.get("star_elevation_sine", 0.0))
	var amb: Dictionary = cenv.ambient_light_state(sin_sun, 0.0)
	mv.env.ambient_light_energy = float(amb.get("energy", 0.2)) * 0.12 + 0.015
	if hud != null:
		hud.text = "Луна view.gd (moon-only filter)   солнце %+.1f°   Земля фаза %.0f%%   t=%.0f" % [
			rad_to_deg(asin(clampf(sin_sun, -1.0, 1.0))),
			float(et.get("lit_fraction", 0.0)) * 100.0,
			t_now,
		]


func is_harness_ready() -> bool:
	return cenv != null and cam != null and cam.current and mv != null


func set_star_intensity(v: float) -> void:
	mv.sky.shader.set_shader_parameter("star_intensity", v)


func set_paused(value: bool) -> void:
	simulation_clock.set_paused(value)


func advance_time(seconds: float) -> void:
	simulation_clock.set_time(simulation_clock.get_time_seconds() + seconds)
	_update_sky()


func set_time_seconds(t: float) -> void:
	simulation_clock.set_time(t)
	_update_sky()


func aim_camera_moon_dir(dir_moon_fixed: Vector3, fov_deg: float = 65.0) -> void:
	_place_observer()
	_update_sky()
	var d: Vector3 = _fixed_to_world_dir(dir_moon_fixed.normalized())
	var up_w: Vector3 = _fixed_to_world_dir(local_up)
	var up_hint: Vector3 = up_w if absf(d.dot(up_w)) < 0.98 else Vector3.FORWARD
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
	var rt: Basis = mv.sky.shader.get_shader_parameter("render_to_tangent")
	# Convert camera basis vectors into shader ray space via render_to_tangent.
	var ray_fwd: Vector3 = (rt * (-cam.global_basis.z)).normalized()
	var ray_right: Vector3 = (rt * cam.global_basis.x).normalized()
	var out: Dictionary = {
		"ready": is_harness_ready(),
		"time_s": simulation_clock.get_time_seconds(),
		"paused": simulation_clock.paused,
		"sun_elevation_sine": float(s.get("star_elevation_sine", 0.0)),
		"sun_direction_moon_fixed": s.get("direction_to_star", Vector3.UP),
		"ray_forward": ray_fwd,
		"ray_right": ray_right,
		"sun_dir_uniform": mv.sky.shader.get_shader_parameter("sun_dir"),
		"earth_dir_uniform": mv.sky.shader.get_shader_parameter("earth_dir"),
		"rt_col_x": rt.x,
		"rt_col_y": rt.y,
		"rt_col_z": rt.z,
		"surface_in_tree": mv.surface.is_inside_tree(),
	}
	if s.get("targets", {}).has("earth"):
		out["earth_lit_fraction"] = float(s.targets["earth"]["lit_fraction"])
		out["earth_direction_moon_fixed"] = s.targets["earth"]["direction"]
		out["earth_angular_radius_rad"] = float(s.targets["earth"]["angular_radius_rad"])
	return out
