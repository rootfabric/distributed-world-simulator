extends SceneTree

## Regression test for Moon surface sky transform through real moon_range/view.gd.
## Verifies that MoonView._apply_celestial_sky (the exact helper called by render())
## puts sun_dir, earth_dir, earth_sun_dir and north into the shader ray space
## ray = render_to_tangent * EYEDIR, matching both EYEDIR of a camera ray aimed at
## the target in world space and terrain tangent light frame.transposed() * v.

const SimulationClockScript = preload("res://scripts/simulation/time/simulation_clock.gd")
const CelestialSystemScript = preload("res://scripts/world/planetary/celestial_system.gd")
const CelestialEnvironmentScript = preload("res://scripts/simulation/celestial/celestial_environment.gd")
const MoonViewScript = preload("res://scripts/world/moon_range/view.gd")
const SurfaceConst = preload("res://scripts/research/lunar_flight/surface.gd")

var checks := 0
var failures: Array[String] = []


func _initialize() -> void:
	_run.call_deferred()


func check(cond: bool, label: String) -> void:
	checks += 1
	if not cond:
		failures.append(label)
		print("FAIL ", label)


func _angle_deg(a: Vector3, b: Vector3) -> float:
	if a.length_squared() < 1.0e-20 or b.length_squared() < 1.0e-20:
		return 999.0
	return rad_to_deg(acos(clampf(a.normalized().dot(b.normalized()), -1.0, 1.0)))


func _run() -> void:
	var clock = SimulationClockScript.new()
	clock.setup({"initial_time_s": 23667042.900366, "time_scale": 1.0, "paused": false})
	var sys = CelestialSystemScript.new()
	var only_moon: Array[String] = ["moon"]
	sys.setup(only_moon, clock, "moon-view-transform-test")
	var env = CelestialEnvironmentScript.new()
	env.setup(sys)

	var holder := Node3D.new()
	root.add_child(holder)
	var mv = MoonViewScript.new()
	mv.name = "MoonViewUnderTest"
	holder.add_child(mv)
	mv.add_child(mv.surface)
	for s_node in [mv.surface.terrain, mv.surface.stones, mv.surface.sun]:
		if s_node != null and is_instance_valid(s_node) and s_node.get_parent() == null:
			mv.surface.add_child(s_node)
	mv.origin = SurfaceConst.Chart.SITE.y * (SurfaceConst.MOON_RADIUS + 80.0)
	mv.sky.setup(mv.env)
	mv.celestial_lighting_env = env
	mv.celestial_system = sys

	var SITE: Basis = SurfaceConst.Chart.SITE
	var earth_fixed_id: String = sys.get_body_fixed_frame_id("earth")
	var moon_fixed_id: String = sys.get_body_fixed_frame_id("moon")
	var base_t: float = clock.get_time_seconds()

	var eye_variants := [Vector3(1.5, 2.3, -0.7), Vector3(-4.2, 0.9, 3.1), Vector3(0.4, -1.1, -2.5)]
	var basis_variants := [
		Basis.IDENTITY,
		Basis(Vector3(0.3, 0.8, 0.5).normalized(), 1.1),
		Basis(Vector3(-0.4, 0.2, 0.9).normalized(), -0.8),
		Basis(Vector3(0.7, -0.5, 0.2).normalized(), 2.3),
	]

	for idx in range(4):
		var eye_local: Vector3 = eye_variants[idx % eye_variants.size()]
		holder.transform = Transform3D(basis_variants[idx], Vector3(120.0 * idx, -45.0 * idx, 77.0))
		mv.position = Vector3(3.0, -2.0, 5.0 * idx) if idx > 0 else Vector3.ZERO
		var radial: Vector3 = mv.origin + SITE * eye_local
		var up: Vector3 = radial.normalized()
		var east: Vector3 = Vector3.UP.cross(up).normalized()
		var frame := Basis(east, up, east.cross(up)).orthonormalized()
		mv.surface.transform = Transform3D(SITE.transposed() * frame, eye_local)

		var t_now: float = base_t + float(idx) * 54321.0
		var sample: Dictionary = env.sample_for_body("moon", radial, up, ["earth"])
		check(bool(sample.get("valid", false)) and sample.targets.has("earth"), "sample valid #%d" % idx)
		if not bool(sample.get("valid", false)) or not sample.targets.has("earth"):
			continue
		var sun: Vector3 = sample.direction_to_star
		var et: Dictionary = sample.targets["earth"]
		var e_dir: Vector3 = et["direction"]
		var e_rad: float = float(et["angular_radius_rad"])
		var e_sun: Vector3 = et["to_star_direction"]
		var e_pole: Vector3 = sys.transform_direction(Vector3.UP, earth_fixed_id, moon_fixed_id, t_now).normalized()
		var sub_u: float = mv._earth_sub_observer_u(sys, radial, t_now)

		mv._apply_celestial_sky(frame, 65.0, 720.0, sun, e_dir, e_rad, e_pole, e_sun, sub_u)
		var mat: ShaderMaterial = mv.sky.shader
		var rt: Basis = mat.get_shader_parameter("render_to_tangent")

		var pairs := [
			["sun_dir", sun],
			["earth_dir", e_dir],
			["earth_sun_dir", e_sun],
			["north", e_pole],
		]
		for entry in pairs:
			var uniform_name: String = entry[0]
			var v_fixed: Vector3 = entry[1]
			var uniform_val: Vector3 = mat.get_shader_parameter(uniform_name)
			# EYEDIR of a render-world ray pointing at the target from the observer:
			var eye_dir_world: Vector3 = (mv.global_transform.basis * (SITE.transposed() * v_fixed)).normalized()
			var ray_at_target: Vector3 = rt * eye_dir_world
			var ang_ray: float = _angle_deg(uniform_val, ray_at_target)
			# Terrain tangent light convention (frame.transposed() * moon_fixed_vec):
			var terrain_tangent: Vector3 = frame.transposed() * v_fixed
			var ang_terrain: float = _angle_deg(uniform_val, terrain_tangent)
			check(ang_ray < 0.001, "#%d %s matches shader ray at target (err=%.6f deg)" % [idx, uniform_name, ang_ray])
			check(ang_terrain < 0.001, "#%d %s matches terrain tangent direction (err=%.6f deg)" % [idx, uniform_name, ang_terrain])

		# sun_dir must also agree with terrain directional light direction.
		var sun_dir_uniform: Vector3 = mat.get_shader_parameter("sun_dir")
		check(_angle_deg(sun_dir_uniform, frame.transposed() * sun) < 0.001, "#%d sky sun_dir agrees with terrain light sunward" % idx)
		check(is_equal_approx(float(mat.get_shader_parameter("earth_radius")), e_rad), "#%d earth angular radius uniform" % idx)

	if mv.mesh != null and is_instance_valid(mv.mesh) and mv.mesh.get_parent() == null:
		mv.add_child(mv.mesh)
	holder.queue_free()
	await process_frame
	sys.free()

	if failures.is_empty():
		print("MOON_VIEW_TRANSFORM checks=%d PASS" % checks)
		quit(0)
	else:
		print("MOON_VIEW_TRANSFORM checks=%d failed=%d FAIL" % [checks, failures.size()])
		quit(1)
