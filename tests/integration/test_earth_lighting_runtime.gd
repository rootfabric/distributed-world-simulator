extends SceneTree

const EarthAppScript = preload("res://scripts/app/earth_app.gd")
const CommandRegistryScript = preload("res://scripts/core/command_registry.gd")

var failures: Array[String] = []


func _init() -> void:
	_run.call_deferred()


func _assert(ok: bool, message: String) -> void:
	if not ok:
		failures.append(message)


func _run() -> void:
	var prev_env: String = OS.get_environment("DWS_EARTH_MVP")
	OS.set_environment("DWS_EARTH_MVP", "1")
	var app = EarthAppScript.new()
	app.runtime_role = "game-client"
	app.presentation_enabled = false
	app.local_input_enabled = false
	root.add_child(app)
	await process_frame
	_assert(bool(app.initialized), "EarthApp initialized with EarthFlightWorld")
	_assert(app.celestial_lighting_env != null, "EarthApp bound CelestialEnvironment")
	_assert(app.simulation_clock != null, "EarthApp has SimulationClock reference")
	_assert(app.earth_world.get("celestial_lighting_enabled") == true, "earth_world uses CelestialEnvironment")

	var registry = CommandRegistryScript.new()
	app.register_runtime_commands(registry, "test_lighting")

	_assert(registry.has_command("lighting.status"), "lighting.status registered")
	_assert(registry.has_command("lighting.sun.preset"), "lighting.sun.preset registered")
	_assert(registry.has_command("lighting.moon.phase"), "lighting.moon.phase registered")

	var r_night: Dictionary = registry.execute_line("lighting.sun.preset night")
	_assert(bool(r_night.get("success", false)), "lighting.sun.preset night executed")
	var st_night: Dictionary = app.get_lighting_status()
	_assert(float(st_night.sun_elevation_sine) < -0.2, "EarthFlight night preset below horizon: %s" % str(st_night.sun_elevation_sine))
	_assert(float(app.earth_world.earth_light.light_energy) < 0.01, "DirectionalLight3D energy zero at night")
	# Ambient for props is darkened at night with moonlight allowance.
	_assert(float(app.earth_world._sky_environment.ambient_light_energy) < 0.25, "night ambient lowered for props")

	var r_noon: Dictionary = registry.execute_line("lighting.sun.preset noon")
	_assert(bool(r_noon.get("success", false)), "lighting.sun.preset noon executed")
	var st_noon: Dictionary = app.get_lighting_status()
	_assert(float(st_noon.sun_elevation_sine) > float(st_night.sun_elevation_sine) + 0.5, "noon sun higher than night")
	_assert(float(app.earth_world.earth_light.light_energy) > 0.5, "DirectionalLight3D energy restored at day")

	# Weather/climate surface state shares the same celestial sun vector.
	var up_dir: Vector3 = (app.earth_world.surface_center_direction as Vector3).normalized()
	_assert(up_dir.length_squared() > 0.5, "surface direction valid")

	# Moon phase preset puts Moon above horizon with matching lit fraction.
	var r_full: Dictionary = registry.execute_line("lighting.moon.phase full")
	_assert(bool(r_full.get("success", false)), "lighting.moon.phase full executed")
	var st_full: Dictionary = app.get_lighting_status()
	_assert(float(st_full.moon_lit_fraction) > 0.93, "MVP full moon lit_fraction > 0.93 (got %s)" % str(st_full.moon_lit_fraction))
	_assert(bool(st_full.moon_above_horizon), "MVP full moon is above observer horizon")

	var r_q1: Dictionary = registry.execute_line("lighting.moon.phase first_quarter")
	_assert(bool(r_q1.get("success", false)), "lighting.moon.phase first_quarter executed")
	var st_q1: Dictionary = app.get_lighting_status()
	_assert(absf(float(st_q1.moon_lit_fraction) - 0.5) < 0.05, "quarter moon lit_fraction near 0.5 (got %s)" % str(st_q1.moon_lit_fraction))

	# Status command returns structured dictionary.
	var r_status: Dictionary = registry.execute_line("lighting.status")
	_assert(bool(r_status.get("success", false)) and r_status.get("lighting") is Dictionary, "lighting.status returns structured data")

	root.remove_child(app)
	app.free()
	if prev_env.is_empty():
		OS.set_environment("DWS_EARTH_MVP", "")
	else:
		OS.set_environment("DWS_EARTH_MVP", prev_env)

	if failures.is_empty():
		print("EARTH_LIGHTING_RUNTIME PASS")
		quit(0)
		return
	for f in failures:
		push_error(f)
	print("EARTH_LIGHTING_RUNTIME FAIL count=", failures.size())
	quit(1)
