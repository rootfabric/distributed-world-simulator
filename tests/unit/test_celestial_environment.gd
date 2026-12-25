extends SceneTree

const CelestialSystemScript = preload(
	"res://scripts/world/planetary/celestial_system.gd"
)
const CelestialEnvironmentScript = preload(
	"res://scripts/simulation/celestial/celestial_environment.gd"
)
const SimulationClockScript = preload(
	"res://scripts/simulation/time/simulation_clock.gd"
)
const OrbitProviderScript = preload(
	"res://scripts/simulation/frames/providers/orbit_provider.gd"
)
const RotationProviderScript = preload(
	"res://scripts/simulation/frames/providers/rotation_provider.gd"
)
const Elevation = preload("res://scripts/research/earth_flight/elevation.gd")

var failures: Array[String] = []


func _init() -> void:
	_run()


func _run() -> void:
	_test_earth_filter_and_frame_graph_parity()
	_test_initial_light_preserved_and_full_day_cycle()
	_test_polar_day_night_synthetic()
	_test_moon_orientation_phases_and_sky_motion()
	_test_multi_satellite_retrograde_and_inactive_system()
	_test_cpu_budget_and_time_jump_cache_safety()
	_test_preset_seekers()
	if failures.is_empty():
		print("CELESTIAL_ENVIRONMENT PASS")
		quit(0)
		return
	for failure in failures:
		push_error(failure)
	print("CELESTIAL_ENVIRONMENT FAIL count=", failures.size())
	quit(1)


func _assert(condition: bool, message: String) -> void:
	if not condition:
		failures.append(message)


func _make_system(
	body_filter: Array[String],
	clock_config: Dictionary = {},
	config_override: Dictionary = {}
) -> Array:
	var clock = SimulationClockScript.new()
	var clock_cfg: Dictionary = clock_config.duplicate(true)
	if clock_cfg.is_empty():
		clock_cfg = {"initial_time_s": 23667042.900366, "paused": true}
	clock.setup(clock_cfg)
	var system = CelestialSystemScript.new()
	var ok: bool = system.setup(body_filter, clock, "persistent", config_override)
	_assert(ok, "CelestialSystem setup failed")
	var env = CelestialEnvironmentScript.new()
	var env_ok: bool = env.setup(system)
	_assert(env_ok, "CelestialEnvironment setup failed")
	return [system, clock, env]


func _test_earth_filter_and_frame_graph_parity() -> void:
	var parts: Array = _make_system(["earth"])
	var system = parts[0]
	var clock = parts[1]
	var env = parts[2]
	var ids: Array[String] = system.get_body_ids()
	_assert(ids == ["earth"], "Filter must keep only Earth in bodies, got %s" % str(ids))
	_assert(system.earth_proxy == null, "Earth-only filter must not create legacy Earth proxy")
	_assert(system.get_child_count() == 0, "CelestialSystem must not create Sun/Moon scene nodes")

	var earth_fixed: String = system.get_body_fixed_frame_id("earth")
	var moon_fixed: String = system.get_body_fixed_frame_id("moon")
	var moon_inertial: String = system.get_body_inertial_frame_id("moon")
	var sun_inertial: String = system.get_body_inertial_frame_id("sun")
	var t0: float = clock.get_time_seconds()
	var result: Dictionary = {}
	for t in [t0, t0 + 43210.5, 0.0, 987654.0]:
		var up_site := Vector3(0.4, 0.7, -0.58).normalized()
		var pos := up_site * 6372000.0
		result = env.sample(
			{
				"frame_id": earth_fixed,
				"position_m": pos,
				"local_up": up_site,
				"reference_body_id": "earth",
			},
			["moon"],
			t
		)
		_assert(result.get("valid", false), "Sample must be valid for Earth-only filter")
		_assert(ids == system.get_body_ids() and system.bodies.size() == 1, "Sampling must not mutate world filter")
		var expected_moon_root: Vector3 = system.transform_point(
			Vector3.ZERO, moon_inertial, earth_fixed, t
		)
		var expected_moon_delta: Vector3 = expected_moon_root - pos
		var moon_target: Dictionary = result.targets["moon"]
		_assert(
			(moon_target.direction as Vector3).distance_to(expected_moon_delta.normalized()) < 1.0e-6,
			"Moon direction must match FrameGraph transform within 1e-6 at t=%s" % str(t)
		)
		_assert(
			absf(float(moon_target.distance_m) - expected_moon_delta.length()) < 0.5,
			"Moon distance must match FrameGraph within 0.5 m, got diff %s" % str(absf(float(moon_target.distance_m) - expected_moon_delta.length()))
		)
		var expected_basis: Basis = system.get_relative_basis(moon_fixed, earth_fixed, t)
		_assert(
			(moon_target.basis_in_frame as Basis).is_equal_approx(expected_basis),
			"Moon basis_in_frame must equal FrameGraph relative basis"
		)
		var sun_origin: Vector3 = system.transform_point(Vector3.ZERO, sun_inertial, earth_fixed, t)
		var expected_star_dir: Vector3 = (sun_origin - pos).normalized()
		_assert(
			(result.direction_to_star as Vector3).distance_to(expected_star_dir) < 1.0e-7,
			"Sun direction must match FrameGraph within 1e-7 rad"
		)
		_assert(
			float(moon_target.angular_radius_rad) > 0.003 and float(moon_target.angular_radius_rad) < 0.006,
			"Moon angular radius from Earth must be near 0.0045 rad"
		)
	# Expected provider calls: earth/inertial (Kepler) + earth/fixed rotation +
	# sun/inertial (static) + moon/inertial (Kepler); moon/fixed tidal reuses orbit.
	_assert(
		int(result.provider_calls) == 4,
		"Memoized sample must call exactly 4 frame providers, got %s" % str(result.provider_calls)
	)

	# Antipodal points on Earth at the same instant see opposite solar elevation signs.
	var p1 := Vector3(1, 0, 0) * 6371000.0
	var p2 := Vector3(-1, 0, 0) * 6371000.0
	var a: Dictionary = env.sample({"frame_id": earth_fixed, "position_m": p1, "local_up": Vector3.RIGHT}, [], t0)
	var b: Dictionary = env.sample({"frame_id": earth_fixed, "position_m": p2, "local_up": Vector3.LEFT}, [], t0)
	var sin_a: float = float(a.star_elevation_sine)
	var sin_b: float = float(b.star_elevation_sine)
	_assert(sin_a * sin_b < 0.0, "Antipodal points must have opposite sun elevation signs")
	_assert(absf(sin_a + sin_b) < 0.002, "Antipodal sin(elevation) must be near opposites: %s / %s" % [str(sin_a), str(sin_b)])
	system.free()


func _test_initial_light_preserved_and_full_day_cycle() -> void:
	var parts: Array = _make_system(["earth"])
	var system = parts[0]
	var clock = parts[1]
	var env = parts[2]
	var earth_fixed: String = system.get_body_fixed_frame_id("earth")
	var up_site: Vector3 = Elevation.direction(46.61796054129612, 8.038282105516958).normalized()
	var east: Vector3 = Vector3.UP.cross(up_site).normalized()
	var north: Vector3 = up_site.cross(east).normalized()
	var legacy_solar_target: Vector3 = (
		east * 0.67 + up_site * 0.92 - north * 0.32
	).normalized()
	var pos: Vector3 = up_site * 6371969.0
	var start_sample: Dictionary = env.sample(
		{"frame_id": earth_fixed, "position_m": pos, "local_up": up_site, "reference_body_id": "earth"},
		["moon"],
		clock.get_time_seconds()
	)
	var start_dir: Vector3 = start_sample.direction_to_star
	_assert(
		start_dir.dot(legacy_solar_target) > 0.9999,
		"At start time the canonical MVP site must keep its original sun direction; dot=%s" % str(start_dir.dot(legacy_solar_target))
	)
	_assert(
		absf(float(start_sample.star_elevation_sine) - float(legacy_solar_target.dot(up_site))) < 0.01,
		"Initial sun elevation sine at spawn must stay near 0.778, got %s" % str(start_sample.star_elevation_sine)
	)

	# One full sidereal rotation around the tilted axis produces day and night.
	var sidereal_s := 86164.0905
	var min_sin := 1.0
	var max_sin := -1.0
	for i in range(96):
		var t: float = clock.get_time_seconds() + float(i) * sidereal_s / 96.0
		var s: Dictionary = env.sample(
			{"frame_id": earth_fixed, "position_m": pos, "local_up": up_site, "reference_body_id": "earth"},
			[],
			t
		)
		min_sin = minf(min_sin, float(s.star_elevation_sine))
		max_sin = maxf(max_sin, float(s.star_elevation_sine))
	_assert(max_sin > 0.8 and min_sin < -0.3, "Full cycle must contain bright day and night: min=%s max=%s" % [str(min_sin), str(max_sin)])

	# Pause on SimulationClock stops light motion when advancing through clock.
	clock.set_paused(true)
	var before_t: float = clock.get_time_seconds()
	clock.advance(50.0)
	_assert(is_equal_approx(before_t, clock.get_time_seconds()), "Paused clock must not advance")
	var paused_sample: Dictionary = env.sample(
		{"frame_id": earth_fixed, "position_m": pos, "local_up": up_site, "reference_body_id": "earth"},
		[],
		clock.get_time_seconds()
	)
	_assert(
		(paused_sample.direction_to_star as Vector3).is_equal_approx(start_dir),
		"Sun direction at paused clock must equal start direction"
	)
	system.free()


func _test_polar_day_night_synthetic() -> void:
	# Static star above +Y/XZ direction so polar caps have persistent day/night
	# for a full rotation period regardless of epoch.
	var cfg: Dictionary = _base_synthetic_config("sol.test", "star_a")
	cfg.bodies[0]["orbit"] = {
		"type": "static",
		"position_m": [0.0, 129903810567.6658, 75000000000.0],
		"velocity_mps": [0.0, 0.0, 0.0],
	}
	cfg.bodies[0]["is_light_source"] = true
	cfg.bodies[1]["orbit"] = {
		"type": "static",
		"position_m": [0.0, 0.0, 0.0],
		"velocity_mps": [0.0, 0.0, 0.0],
	}
	cfg.bodies[1]["rotation"] = {
		"type": "uniform",
		"period_s": 80000.0,
		"axial_tilt_deg": 0.0,
		"phase_deg": 0.0,
	}
	var parts: Array = _make_system(["planet_a"], {"initial_time_s": 0.0, "paused": true}, cfg)
	var system = parts[0]
	var env = parts[2]
	var fixed: String = system.get_body_fixed_frame_id("planet_a")
	var pole_pos := Vector3(0, 1, 0) * 6000000.0
	var south_pole_pos := Vector3(0, -1, 0) * 6000000.0
	for i in range(8):
		var t := float(i) * 80000.0 / 8.0
		var north_s: Dictionary = env.sample({"frame_id": fixed, "position_m": pole_pos, "local_up": Vector3.UP, "reference_body_id": "planet_a"}, [], t)
		var south_s: Dictionary = env.sample({"frame_id": fixed, "position_m": south_pole_pos, "local_up": Vector3.DOWN, "reference_body_id": "planet_a"}, [], t)
		_assert(float(north_s.star_elevation_sine) > 0.7, "North pole must have continuous polar day")
		_assert(float(south_s.star_elevation_sine) < -0.7, "South pole must have continuous polar night")
	# Orbit-plane ray occlusion: observer directly behind planet relative to star.
	# At t=0 with phase_deg=0 and axial_tilt_deg=0, planet fixed basis is identity.
	var star_dir_root: Vector3 = Vector3(0.0, 129903810567.6658, 75000000000.0).normalized()
	var behind_pos: Vector3 = -star_dir_root * 7000000.0
	var behind_s: Dictionary = env.sample(
		{"frame_id": fixed, "position_m": behind_pos, "reference_body_id": "planet_a"},
		[],
		0.0
	)
	_assert(bool(behind_s.star_occluded), "Ray to star through planet centre must be occluded by planet sphere")
	var front_pos: Vector3 = star_dir_root * 7000000.0
	var front_s: Dictionary = env.sample(
		{"frame_id": fixed, "position_m": front_pos, "reference_body_id": "planet_a"},
		[],
		0.0
	)
	_assert(not bool(front_s.star_occluded), "Ray to star from facing side must not be occluded")
	system.free()


func _test_moon_orientation_phases_and_sky_motion() -> void:
	var parts: Array = _make_system(["earth"])
	var system = parts[0]
	var clock = parts[1]
	var env = parts[2]
	var earth_fixed: String = system.get_body_fixed_frame_id("earth")
	var moon_sidereal_s := 2360591.5
	var base_t: float = clock.get_time_seconds()
	var observer_pos := Vector3(0, 6371000.0, 0)

	# Tidally locked: Moon local +X in earth/fixed points toward Earth centre.
	for i in range(16):
		var t: float = base_t + float(i) * moon_sidereal_s / 16.0
		var s: Dictionary = env.sample(
			{"frame_id": earth_fixed, "position_m": observer_pos, "local_up": Vector3.UP},
			["moon"], t
		)
		var mt: Dictionary = s.targets["moon"]
		var moon_basis: Basis = mt.basis_in_frame
		# Moon's +X axis in earth/fixed, and vector from Moon to Earth in earth/fixed.
		var plus_x_in_earth: Vector3 = (moon_basis * Vector3.RIGHT).normalized()
		var moon_to_earth_in_earth: Vector3 = (-(mt.direction as Vector3)).normalized()
		# Parallax from observer on surface is <= R_earth / d_moon ~ 0.0166 rad.
		_assert(
			plus_x_in_earth.dot(moon_to_earth_in_earth) > 0.999,
			"Tidally locked Moon +X must point to Earth (i=%d, dot=%s)" % [i, str(plus_x_in_earth.dot(moon_to_earth_in_earth))]
		)

	# Moon apparent direction in earth/fixed changes across hours (rises/sets).
	var m_a: Dictionary = env.sample({"frame_id": earth_fixed, "position_m": observer_pos, "local_up": Vector3.UP}, ["moon"], base_t)
	var m_b: Dictionary = env.sample({"frame_id": earth_fixed, "position_m": observer_pos, "local_up": Vector3.UP}, ["moon"], base_t + 6.0 * 3600.0)
	var sky_angle: float = (m_a.targets["moon"].direction as Vector3).angle_to(m_b.targets["moon"].direction)
	_assert(sky_angle > 0.4, "Moon must move across Earth-fixed sky over 6 hours, angle rad=%s" % str(sky_angle))

	# Synodic phase cycle between full moons is longer than sidereal orbit (27.32 d).
	var day_s := 86400.0
	var full_times: Array[float] = []
	var steps := 120 # 30 days in 0.25-day steps
	var prev_f: float = -1.0
	var prev_prev_f: float = -1.0
	var prev_idx := -1
	for i in range(steps + 1):
		var f: float = float(env.sample({"frame_id": earth_fixed, "position_m": observer_pos}, ["moon"], base_t + float(i) * 0.25 * day_s).targets["moon"].lit_fraction)
		if i >= 2 and prev_f >= prev_prev_f and prev_f >= f and prev_f > 0.96:
			# Refine local maximum by parabola on three points.
			var denom: float = prev_prev_f - 2.0 * prev_f + f
			var shift: float = 0.5 * (prev_prev_f - f) / denom if absf(denom) > 1.0e-9 else 0.0
			var t_full: float = base_t + (float(prev_idx) + shift) * 0.25 * day_s
			full_times.append(t_full)
		prev_prev_f = prev_f
		prev_f = f
		prev_idx = i
	_assert(full_times.size() >= 1, "Expected at least one full moon within 30 days, found %d" % full_times.size())
	if full_times.size() >= 2:
		var synodic_days: float = (full_times[1] - full_times[0]) / day_s
		_assert(
			synodic_days > (moon_sidereal_s / day_s) + 1.0 and synodic_days < 30.6,
			"Synodic phase period must exceed sidereal 27.32 d and be near 29.5 d, got %s d" % str(synodic_days)
		)

	# Controlled new / quarter / full geometry using a simple synthetic system.
	var cfg: Dictionary = _base_synthetic_config("sol.phase", "star_s")
	# Star at +X far away; Moon orbit radius R_m, phase at angle a on XZ plane.
	# Put Moon on a circle in XZ plane (circular orbit) with period 1000000 s, and
	# observer at Earth centre so lit_fraction is pure geometry.
	cfg.bodies[0]["orbit"] = {"type": "static", "position_m": [1000000000000.0, 0.0, 0.0], "velocity_mps": [0.0, 0.0, 0.0]}
	cfg.bodies[0]["is_light_source"] = true
	cfg.bodies[1]["orbit"] = {"type": "static", "position_m": [0.0, 0.0, 0.0], "velocity_mps": [0.0, 0.0, 0.0]}
	cfg.bodies[2]["orbit"] = {
		"type": "circular",
		"radius_m": 400000000.0,
		"period_s": 1000000.0,
		"phase_deg": 0.0,
	}
	# Remove rotation complications for pure phase geometry.
	cfg.bodies[2]["rotation"] = {"type": "static"}
	cfg.bodies[1]["rotation"] = {"type": "static"}
	var parts2: Array = _make_system(["planet_a"], {"initial_time_s": 0.0, "paused": true}, cfg)
	var env2 = parts2[2]
	var observer_fixed: String = (parts2[0] as Object).get_body_fixed_frame_id("planet_a")
	var origin_obs: Dictionary = {"frame_id": observer_fixed, "position_m": Vector3.ZERO, "local_up": Vector3.UP, "reference_body_id": "planet_a"}
	# Orbit circular formula: pos = (cos(a)*r, 0, sin(a)*r) rotated by orbital plane basis.
	# At angle a: dot of S-B (toward +X star) with O-B gives lit_fraction.
	# Find times where Moon x-position is ~0 (quarter), +r (new, between Earth & Sun), -r (full).
	var t_quarter: float = 250000.0 # a = pi/2 -> B = (0,0,r)
	var new_s: Dictionary = env2.sample(origin_obs, ["moon"], 0.0) # B = (r,0,0) between Earth (0) and Sun (+X)!
	var full_s: Dictionary = env2.sample(origin_obs, ["moon"], 500000.0) # B = (-r,0,0) opposite Sun
	var quarter_s: Dictionary = env2.sample(origin_obs, ["moon"], t_quarter)
	_assert(float(new_s.targets["moon"].lit_fraction) < 0.01, "New moon lit_fraction must be ~0, got %s" % str(new_s.targets["moon"].lit_fraction))
	_assert(float(full_s.targets["moon"].lit_fraction) > 0.99, "Full moon lit_fraction must be ~1, got %s" % str(full_s.targets["moon"].lit_fraction))
	_assert(absf(float(quarter_s.targets["moon"].lit_fraction) - 0.5) < 0.02, "Quarter moon lit_fraction must be ~0.5, got %s" % str(quarter_s.targets["moon"].lit_fraction))
	# At new moon (Moon between Earth and Sun) the star direction from Moon points
	# away from Earth; moonlight phase brightness on Earth must be near zero.
	var ml_new: Dictionary = env2.compute_moonlight(new_s, "moon")
	_assert(float(ml_new.brightness) < 0.001, "New moon gives ~zero moonlight on Earth")
	(parts2[0] as Object).free()
	system.free()


func _test_multi_satellite_retrograde_and_inactive_system() -> void:
	var cfg: Dictionary = _base_synthetic_config("sol.multi", "alpha")
	cfg.bodies[0]["id"] = "alpha"
	cfg.bodies[0]["inertial_frame_id"] = "body/alpha/inertial"
	cfg.bodies[0]["body_fixed_frame_id"] = "body/alpha/fixed"
	cfg.bodies[0]["is_light_source"] = true
	cfg.bodies[0]["orbit"] = {"type": "static", "position_m": [0.0, 0.0, 0.0], "velocity_mps": [0.0, 0.0, 0.0]}
	cfg.bodies[1]["id"] = "p_x"
	cfg.bodies[1]["inertial_frame_id"] = "body/p_x/inertial"
	cfg.bodies[1]["body_fixed_frame_id"] = "body/p_x/fixed"
	cfg.bodies[1]["rotation"] = {"type": "uniform", "period_s": 90000.0, "axial_tilt_deg": 41.0, "phase_deg": 12.0, "retrograde": true}
	cfg.bodies[2]["id"] = "moonlet_one"
	cfg.bodies[2]["inertial_frame_id"] = "body/moonlet_one/inertial"
	cfg.bodies[2]["body_fixed_frame_id"] = "body/moonlet_one/fixed"
	cfg.bodies[2]["parent_frame_id"] = "body/p_x/inertial"
	cfg.bodies[2]["orbit"] = {"type": "kepler", "semi_major_axis_m": 180000000.0, "eccentricity": 0.1, "period_s": 500000.0, "inclination_deg": 8.0, "longitude_ascending_node_deg": 20.0, "argument_periapsis_deg": 30.0, "mean_anomaly_at_epoch_deg": 10.0, "epoch_s": 0.0}
	cfg.bodies[2]["rotation"] = {"type": "tidally_locked"}
	var m2: Dictionary = {
		"id": "moonlet_two",
		"radius_m": 900000.0,
		"gravity_mps2": 1.0,
		"gravitational_parameter_m3_s2": 800000000000.0,
		"parent_frame_id": "body/p_x/inertial",
		"inertial_frame_id": "body/moonlet_two/inertial",
		"body_fixed_frame_id": "body/moonlet_two/fixed",
		"orbit": {"type": "kepler", "semi_major_axis_m": 420000000.0, "eccentricity": 0.05, "period_s": 1300000.0, "inclination_deg": -14.0, "longitude_ascending_node_deg": 70.0, "argument_periapsis_deg": 15.0, "mean_anomaly_at_epoch_deg": 200.0, "epoch_s": 0.0, "retrograde": true},
		"rotation": {"type": "tidally_locked"},
	}
	cfg.bodies.append(m2)
	# Add a large inactive second star system with 60 bodies: it must never be sampled.
	var inactive_ids: Array[String] = []
	for i in range(60):
		var bid := "inactive_body_%d" % i
		inactive_ids.append(bid)
		cfg.bodies.append({
			"id": bid,
			"radius_m": 500000.0,
			"gravity_mps2": 1.0,
			"gravitational_parameter_m3_s2": 250000000000.0,
			"parent_frame_id": "sol.multi.barycentric",
			"inertial_frame_id": "body/%s/inertial" % bid,
			"body_fixed_frame_id": "body/%s/fixed" % bid,
			"orbit": {"type": "kepler", "semi_major_axis_m": 900000000000.0 + float(i) * 1000000000.0, "eccentricity": 0.2, "period_s": 90000000.0 + float(i) * 10000.0, "mean_anomaly_at_epoch_deg": float(i * 7 % 360)},
			"rotation": {"type": "uniform", "period_s": 70000.0 + float(i) * 100.0},
		})
	# Note: inactive parent uses root frame id of synthetic config.
	cfg.root_frame_id = "sol.multi.barycentric"
	for i in range(60):
		cfg.bodies[cfg.bodies.size() - 60 + i]["parent_frame_id"] = cfg.root_frame_id

	var clock = SimulationClockScript.new()
	clock.setup({"initial_time_s": 10000.0, "paused": true})
	var system = CelestialSystemScript.new()
	_assert(system.setup(["p_x"], clock, "multi", cfg), "Multi-body CelestialSystem setup failed")
	var env = CelestialEnvironmentScript.new()
	var optics: Dictionary = env._load_json("res://config/planets/celestial_optics.json")
	_assert(env.setup(system, optics), "Multi-body env setup")
	_assert(env.resolve_light_source_id() == "alpha", "Light source must resolve from is_light_source flag ('alpha'), got %s" % env.resolve_light_source_id())

	var fixed_id: String = system.get_body_fixed_frame_id("p_x")
	var local_up: Vector3 = Vector3(0.3, 0.9, 0.2).normalized()
	var base_obs: Dictionary = {"frame_id": fixed_id, "position_m": local_up * 6000000.0, "local_up": local_up, "reference_body_id": "p_x"}
	var r1: Dictionary = env.sample(base_obs, ["moonlet_one", "moonlet_two"], 10000.0)
	var r2: Dictionary = env.sample(base_obs, ["moonlet_one", "moonlet_two"], 18000.0)
	_assert(r1.valid and r2.valid, "Multi-satellite samples valid")
	_assert(r1.targets.has("moonlet_one") and r1.targets.has("moonlet_two"), "Both custom satellite IDs resolved")
	var dir1: Vector3 = r1.targets["moonlet_two"].direction
	var dir2: Vector3 = r2.targets["moonlet_two"].direction
	_assert(dir1.distance_to(dir2) > 0.01, "Retrograde satellite moves along its own orbit")

	# Verify both orbit angular momenta (one prograde, one retrograde) have opposite signs.
	var orb1 = OrbitProviderScript.new()
	orb1.setup(cfg.bodies[2].orbit)
	var orb2 = OrbitProviderScript.new()
	orb2.setup(cfg.bodies[3].orbit)
	var s1a: Dictionary = orb1.sample_state(1000.0)
	var s1b: Dictionary = orb1.sample_state(1010.0)
	var s2a: Dictionary = orb2.sample_state(1000.0)
	var s2b: Dictionary = orb2.sample_state(1010.0)
	var h1: Vector3 = (s1a.position_m as Vector3).cross((s1b.position_m as Vector3) - (s1a.position_m as Vector3))
	var h2: Vector3 = (s2a.position_m as Vector3).cross((s2b.position_m as Vector3) - (s2a.position_m as Vector3))
	_assert(h1.normalized().dot(h2.normalized()) < -0.9, "Prograde and retrograde satellite angular momenta point oppositely, dot=%s" % str(h1.normalized().dot(h2.normalized())))

	# Uniform rotation angular velocity sign with retrograde.
	var rot_pro = RotationProviderScript.new()
	rot_pro.setup({"type": "uniform", "period_s": 80000.0, "axial_tilt_deg": 20.0, "retrograde": false})
	var rot_retro = RotationProviderScript.new()
	rot_retro.setup({"type": "uniform", "period_s": 80000.0, "axial_tilt_deg": 20.0, "retrograde": true})
	var w_pro: Vector3 = rot_pro.sample_state(0.0).angular_velocity_parent_rps
	var w_retro: Vector3 = rot_retro.sample_state(0.0).angular_velocity_parent_rps
	_assert(w_pro.dot(w_retro) < -0.99 * w_pro.length_squared(), "Retrograde uniform spin flips angular velocity sign")

	# Exact provider-call count: union of ancestor chains of needed frames only,
	# never touching the 60 inactive bodies.
	var needed_frames: Dictionary = {}
	_collect_chain(system.frame_graph, fixed_id, needed_frames)
	_collect_chain(system.frame_graph, system.get_body_inertial_frame_id("alpha"), needed_frames)
	_collect_chain(system.frame_graph, system.get_body_inertial_frame_id("p_x"), needed_frames)
	for tid in ["moonlet_one", "moonlet_two"]:
		_collect_chain(system.frame_graph, system.get_body_inertial_frame_id(tid), needed_frames)
		_collect_chain(system.frame_graph, system.get_body_fixed_frame_id(tid), needed_frames)
	var expected_calls := 0
	for fid_value in needed_frames.keys():
		var fid: String = String(fid_value)
		var fp = system.frame_graph.frames[fid].get("provider")
		if fp == null:
			continue
		var rp = fp.get("rotation_provider")
		if rp != null and fp.get("origin_provider") == null:
			if String(rp.get("provider_type")) == "tidally_locked":
				continue # Served from cached parent inertial orbit state.
		expected_calls += 1
	_assert(int(r1.provider_calls) == expected_calls, "Sample must call each needed frame provider once and only needed frames: calls=%s expected=%s" % [str(r1.provider_calls), str(expected_calls)])
	_assert(int(r1.provider_calls) < 12, "Inactive 60-body system must contribute zero provider calls")
	system.free()


func _test_cpu_budget_and_time_jump_cache_safety() -> void:
	var parts: Array = _make_system(["earth"])
	var system = parts[0]
	var env = parts[2]
	var earth_fixed: String = system.get_body_fixed_frame_id("earth")
	var obs: Dictionary = {
		"frame_id": earth_fixed,
		"position_m": Vector3(0.3, 0.8, 0.5).normalized() * 6372000.0,
		"local_up": Vector3(0.3, 0.8, 0.5).normalized(),
		"reference_body_id": "earth",
	}
	# Time-jump cache safety: t -> t + 500000 -> t must return exact first result.
	var a1: Dictionary = env.sample(obs, ["moon"], 123456.0)
	var _jump: Dictionary = env.sample(obs, ["moon"], 623456.0)
	var a2: Dictionary = env.sample(obs, ["moon"], 123456.0)
	_assert(
		(a1.direction_to_star as Vector3).is_equal_approx(a2.direction_to_star)
		and ((a1.targets["moon"].direction as Vector3).is_equal_approx(a2.targets["moon"].direction)),
		"Time jumps must not leak stale cached states"
	)

	# Benchmark math only (Earth-Moon-Sun, surface observer).
	var base_t := 23667042.9
	for i in range(300):
		env.sample(obs, ["moon"], base_t + float(i) * 0.016)
	var batch_size := 100
	var batches := 30
	var durations_us: PackedFloat64Array = PackedFloat64Array()
	durations_us.resize(batches)
	for b in range(batches):
		var t_batch_start: int = Time.get_ticks_usec()
		for j in range(batch_size):
			var i: int = b * batch_size + j
			var t: float = base_t + float(i) * 0.0167
			var s: Dictionary = env.sample(obs, ["moon"], t)
			env.compute_moonlight(s, "moon")
		var elapsed_us: float = float(Time.get_ticks_usec() - t_batch_start)
		durations_us[b] = (elapsed_us / float(batch_size)) / 1000.0
	durations_us.sort()
	var count: int = batches * batch_size
	var p50: float = durations_us[int(batches * 0.50)]
	var p95: float = durations_us[mini(int(batches * 0.95), batches - 1)]
	var p99: float = durations_us[batches - 1]
	var max_ms: float = durations_us[batches - 1]
	var sum_ms: float = 0.0
	for v in durations_us:
		sum_ms += v
	var mean_ms: float = sum_ms / float(batches)
	print("CELESTIAL_ENV_BENCH count=", count, " p50_ms=", snappedf(p50, 0.0001), " p95_ms=", snappedf(p95, 0.0001), " p99_ms=", snappedf(p99, 0.0001))
	var bench_doc := {
		"metric": "earth_moon_sun_sample_plus_moonlight_cpu_ms (avg per sample inside 100-call batches)",
		"os": OS.get_name(),
		"cpu": OS.get_processor_name(),
		"cpu_threads": OS.get_processor_count(),
		"godot": Engine.get_version_info().get("string", ""),
		"warmup_samples": 300,
		"batch_size": batch_size,
		"batches": batches,
		"sample_count": count,
		"p50_ms": p50,
		"p95_ms": p95,
		"p99_ms": p99,
		"max_ms": max_ms,
		"mean_ms": mean_ms,
		"plan_p95_budget_ms": 0.1,
		"meets_plan_p95_budget": p95 <= 0.1,
	}
	var bench_dir: String = ProjectSettings.globalize_path("res://artifacts/celestial-lighting/perf")
	DirAccess.make_dir_recursive_absolute(bench_dir)
	var bench_file := FileAccess.open(bench_dir.path_join("celestial_env_bench.json"), FileAccess.WRITE)
	if bench_file != null:
		bench_file.store_string(JSON.stringify(bench_doc, "  ") + "\n")
		bench_file.close()
	# Budget goal from plan: <= 0.1 ms p95. Keep hard guard at 0.5 ms in CI so a
	# loaded shared host does not produce flaky failures; report exact p95 above.
	_assert(p95 <= 0.5, "Math p95 should stay well below 0.5 ms (target 0.1 ms), got %s ms" % str(p95))
	system.free()


func _test_preset_seekers() -> void:
	var parts: Array = _make_system(["earth"])
	var system = parts[0]
	var clock = parts[1]
	var env = parts[2]
	var earth_fixed: String = system.get_body_fixed_frame_id("earth")
	var up_site: Vector3 = Elevation.direction(46.61796054129612, 8.038282105516958).normalized()
	var pos: Vector3 = up_site * 6371969.0
	var t_start: float = clock.get_time_seconds()

	var morning_t: float = env.seek_sun_preset_time("earth", pos, up_site, "утро", t_start)
	var ms: Dictionary = env.sample_for_body("earth", pos, up_site, [], morning_t)
	_assert(absf(float(ms.star_elevation_sine) - 0.35) < 0.002, "Morning preset hits sine ~0.35, got %s" % str(ms.star_elevation_sine))
	var m_after: Dictionary = env.sample_for_body("earth", pos, up_site, [], morning_t + 60.0)
	_assert(float(m_after.star_elevation_sine) > float(ms.star_elevation_sine), "Morning preset is on rising branch")

	var sunset_t: float = env.seek_sun_preset_time("earth", pos, up_site, "закат", t_start)
	var ss: Dictionary = env.sample_for_body("earth", pos, up_site, [], sunset_t)
	_assert(absf(float(ss.star_elevation_sine) - 0.04) < 0.002, "Sunset preset hits sine ~0.04, got %s" % str(ss.star_elevation_sine))
	var s_after: Dictionary = env.sample_for_body("earth", pos, up_site, [], sunset_t + 60.0)
	_assert(float(s_after.star_elevation_sine) < float(ss.star_elevation_sine), "Sunset preset is on falling branch")

	var noon_t: float = env.seek_sun_preset_time("earth", pos, up_site, "noon", t_start)
	var ns: Dictionary = env.sample_for_body("earth", pos, up_site, [], noon_t)
	_assert(float(ns.star_elevation_sine) > 0.85, "Noon preset is near daily peak, sine=%s" % str(ns.star_elevation_sine))

	var night_t: float = env.seek_sun_preset_time("earth", pos, up_site, "night", t_start)
	var nts: Dictionary = env.sample_for_body("earth", pos, up_site, [], night_t)
	_assert(float(nts.star_elevation_sine) < -0.25, "Night preset is dark, sine=%s" % str(nts.star_elevation_sine))
	# Night preset is genuinely dark for several surrounding hours (not a narrow crossing).
	var nt2: Dictionary = env.sample_for_body("earth", pos, up_site, [], night_t + 1800.0)
	_assert(float(nt2.star_elevation_sine) < -0.2, "30 min after night preset still dark")

	var phases := [
		["new", 0.0, false],
		["q1", 0.5, true],
		["full", 1.0, false],
		["q3", 0.5, false],
	]
	var prev_phase_t: float = t_start
	for row in phases:
		var label: String = row[0]
		var target: float = row[1]
		var waxing: bool = row[2]
		var pt: float = env.seek_moon_phase_time("earth", pos, up_site, "moon", target, waxing, prev_phase_t)
		var ps: Dictionary = env.sample_for_body("earth", pos, up_site, ["moon"], pt)
		var lit: float = float(ps.targets.moon.lit_fraction)
		_assert(pt > prev_phase_t, "Phase %s seek advances time strictly forward" % label)
		_assert(absf(lit - target) < 0.002, "Phase %s lit_fraction ~ %s, got %s" % [label, str(target), str(lit)])
		prev_phase_t = pt
		var vis_pt: float = env.seek_visible_moon_phase_time("earth", pos, up_site, "moon", target, waxing, prev_phase_t)
		var vps: Dictionary = env.sample_for_body("earth", pos, up_site, ["moon"], vis_pt)
		_assert(up_site.dot(vps.targets.moon.direction) > 0.2, "Visible phase %s places Moon above observer horizon (sin_el=%s)" % [label, str(up_site.dot(vps.targets.moon.direction))])
		_assert(absf(float(vps.targets.moon.lit_fraction) - target) < 0.05, "Visible phase %s stays near target lit_fraction (got %s)" % [label, str(vps.targets.moon.lit_fraction)])
	system.free()


func _collect_chain(graph, frame_id: String, out: Dictionary) -> void:
	var cursor: String = frame_id
	while not cursor.is_empty() and not out.has(cursor):
		out[cursor] = true
		cursor = String(graph.frames[cursor].get("parent_id", ""))


func _base_synthetic_config(space_id: String, star_id: String) -> Dictionary:
	var root_id: String = "%s.barycentric" % space_id
	return {
		"schema": "planet_simulator.celestial_system.v4",
		"universe_id": "test",
		"space_id": space_id,
		"root_frame_id": root_id,
		"clock": {"epoch_seconds": 0.0, "initial_time_s": 0.0, "time_scale": 1.0, "paused": true},
		"bodies": [
			{
				"id": star_id,
				"radius_m": 695700000.0,
				"gravity_mps2": 274.0,
				"gravitational_parameter_m3_s2": 1.327e20,
				"parent_frame_id": root_id,
				"inertial_frame_id": "body/%s/inertial" % star_id,
				"body_fixed_frame_id": "body/%s/fixed" % star_id,
				"orbit": {"type": "static", "position_m": [0.0, 0.0, 0.0], "velocity_mps": [0.0, 0.0, 0.0]},
				"rotation": {"type": "static"},
			},
			{
				"id": "planet_a",
				"radius_m": 6371000.0,
				"gravity_mps2": 9.81,
				"gravitational_parameter_m3_s2": 3.98e14,
				"parent_frame_id": root_id,
				"inertial_frame_id": "body/planet_a/inertial",
				"body_fixed_frame_id": "body/planet_a/fixed",
				"orbit": {"type": "static", "position_m": [200000000000.0, 0.0, 0.0], "velocity_mps": [0.0, 0.0, 0.0]},
				"rotation": {"type": "uniform", "period_s": 80000.0, "axial_tilt_deg": 0.0, "phase_deg": 0.0},
			},
			{
				"id": "moon",
				"radius_m": 1737400.0,
				"gravity_mps2": 1.62,
				"gravitational_parameter_m3_s2": 4.89e12,
				"parent_frame_id": "body/planet_a/inertial",
				"inertial_frame_id": "body/moon/inertial",
				"body_fixed_frame_id": "body/moon/fixed",
				"orbit": {"type": "circular", "radius_m": 400000000.0, "period_s": 1000000.0, "phase_deg": 0.0},
				"rotation": {"type": "tidally_locked"},
			},
		],
	}
