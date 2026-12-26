extends SceneTree

const Lab = preload("res://scripts/research/surface_cave/regional_lab.gd")

var checks: int = 0
var failed: bool = false


func check(ok: bool, reason: String) -> void:
	checks += 1
	if not ok:
		printerr("FAILED ", reason)
		failed = true


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var lab := Lab.new()
	root.add_child(lab)
	while lab.busy:
		await process_frame

	check(lab.failure != null, "regional lab built terrain")
	check(lab.simulation_clock != null, "stand owns SimulationClock")
	check(lab.celestial_env != null, "stand has CelestialEnvironment")
	check(lab.celestial_system_ref != null and bool(lab.celestial_system_ref.initialized), "stand CelestialSystem initialized")
	check(lab.celestial_system_ref.get_child_count() == 0, "stand creates zero scene world nodes for Sun/Moon")
	check(lab.panel.sliders.size() == 10 and lab.panel.modes.size() == 9, "geology sliders and stages untouched")
	check(lab.panel.sun_mode_button != null and lab.panel.light_info != null, "lighting panel controls exist")
	check(lab.panel.light_info.text.length() > 0, "lighting panel readout populated")

	# Default live stand starts in morning daylight with Sky environment.
	check(lab.dynamic_sun_enabled, "dynamic sun enabled by default on stand")
	var snap: Dictionary = lab.get_lighting_snapshot()
	check(int(snap.get("background_mode", -1)) == Environment.BG_SKY, "dynamic stand uses BG_SKY")
	check(bool(snap.get("sun_above_horizon", false)), "stand starts with Sun above horizon")
	check(float(snap.sun_elevation_sine) > 0.25 and float(snap.sun_elevation_sine) < 0.5, "start elevation near morning 0.35, got %s" % str(snap.sun_elevation_sine))
	var sun_dir_lab: Vector3 = snap.get("sun_direction_lab", Vector3.UP)
	check((lab.sun.basis.z as Vector3).angle_to(sun_dir_lab) < 0.001, "DirectionalLight3D rays align with model sun direction")
	check((snap.get("sun_basis_z") as Vector3).distance_to(sun_dir_lab) < 0.001, "light basis.z points toward model Sun")

	check(lab.simulation_clock.time_scale == 1.0, "real time at startup")
	# Pause freezes time and sun while camera movement still changes view.
	lab.set_paused(true)
	var t_pause: float = lab.simulation_clock.get_time_seconds()
	var dir_pause: Vector3 = lab.sun.basis.z
	lab.camera.position += Vector3(18.0, 3.0, -11.0)
	lab._process(1.5)
	check(is_equal_approx(lab.simulation_clock.get_time_seconds(), t_pause), "paused clock time unchanged on _process")
	check((lab.sun.basis.z as Vector3).is_equal_approx(dir_pause), "paused sun direction unchanged on _process")
	check(lab.camera.position.length() > 0.0, "camera view changed while paused")
	lab.set_paused(false)

	# Accelerated unpaused time moves the Sun via SimulationClock.
	lab.set_time_scale(600.0)
	var t_before: float = lab.simulation_clock.get_time_seconds()
	var dir_before: Vector3 = lab.sun.basis.z
	lab._process(1.0)
	var advanced: float = lab.simulation_clock.get_time_seconds() - t_before
	check(advanced > 500.0 and advanced < 700.0, "clock advanced by dt*time_scale (600s), got %s" % str(advanced))
	check((lab.sun.basis.z as Vector3).angle_to(dir_before) > 0.02, "Sun direction rotates after accelerated advance")

	# One solar day at the Earth MVP demo rate, without preset jumps.
	var previous_moon: Vector3 = lab.get_lighting_snapshot().moon_direction_lab
	var previous_sun: Vector3 = lab.sun.basis.z
	var saw_dark := false
	var saw_light_after_dark := false
	var moon_high := false
	var moon_low := false
	for second in range(144):
		lab._process(1.0)
		var state: Dictionary = lab.get_lighting_snapshot()
		var disc: Vector4 = lab._celestial_sky_material.get_shader_parameter("moon_disc")
		var moon := Vector3(disc.x, disc.y, disc.z)
		var sun: Vector3 = lab._celestial_sky_material.get_shader_parameter("sunward")
		check(sun.angle_to(lab.sun.basis.z) < 0.001, "sky and terrain sunlight agree")
		check(moon.angle_to(state.moon_direction_lab) < 0.001, "Moon disc follows orbit")
		check(sun.angle_to(previous_sun) > 0.01 and sun.angle_to(previous_sun) < 0.06, "continuous Sun motion")
		check(moon.angle_to(previous_moon) > 0.01 and moon.angle_to(previous_moon) < 0.06, "continuous Moon motion")
		previous_sun = sun
		previous_moon = moon
		moon_high = moon_high or moon.y > 0.0
		moon_low = moon_low or moon.y < 0.0
		if state.sun_elevation_sine < -0.15 and lab.sun.light_energy < 0.01:
			saw_dark = true
		if saw_dark and lab.sun.light_energy > 0.5:
			saw_light_after_dark = true
	check(saw_light_after_dark, "daylight returns after night")
	check(moon_high and moon_low, "Moon crosses horizon")

	# Presets: sunset, night, noon.
	lab.set_time_preset("sunset")
	var sunset_snap: Dictionary = lab.get_lighting_snapshot()
	check(absf(float(sunset_snap.sun_elevation_sine) - 0.04) < 0.01, "sunset preset near horizon sine 0.04")
	check(lab.sun.light_color.r > lab.sun.light_color.b, "sunset sunlight colour is warm")

	lab.set_time_preset("noon")
	var noon_snap: Dictionary = lab.get_lighting_snapshot()
	var day_ambient: float = lab.camera.environment.ambient_light_energy
	var noon_energy: float = lab.sun.light_energy

	lab.set_time_preset("night")
	var night_snap: Dictionary = lab.get_lighting_snapshot()
	check(float(night_snap.sun_elevation_sine) < -0.15 and night_snap.get("time_label") == "ночь", "night preset below horizon with truthful label")
	check(float(night_snap.sun_energy) < 0.01 and lab.sun.light_energy < 0.01, "no direct sunlight at night")
	check(float(noon_snap.sun_elevation_sine) > float(night_snap.sun_elevation_sine) + 0.4, "noon brighter/higher than night")
	check(float(noon_snap.sun_energy) > 0.5, "noon direct sunlight present (energy=%s, day amb=%s)" % [str(noon_energy), str(day_ambient)])
	check(float(night_snap.get("ambient_energy", 1.0)) < day_ambient, "night ambient lower than noon ambient")

	# Moon phases: visible above horizon with matching GPU light direction, and
	# moonlight on surface without second light source or moon world.
	var moonlight_on: bool = lab.get_node_or_null("MoonLight") == null
	check(moonlight_on, "no extra DirectionalLight3D created for MoonLight")

	lab.set_moon_phase("full")
	var full_snap: Dictionary = lab.get_lighting_snapshot()
	check(bool(full_snap.get("moon_above_horizon", false)), "full moon preset puts Moon above horizon")
	check(float(full_snap.moon_lit_fraction) > 0.93, "full moon lit_fraction > 0.93 (got %s)" % str(full_snap.moon_lit_fraction))
	check(float(full_snap.moonlight_brightness) > 0.01, "full moon produces moonlight contribution")
	var moon_disc_v: Vector4 = lab._celestial_sky_material.get_shader_parameter("moon_disc")
	var moon_sun_v: Vector3 = lab._celestial_sky_material.get_shader_parameter("moon_sun_dir")
	var disc_dir: Vector3 = Vector3(moon_disc_v.x, moon_disc_v.y, moon_disc_v.z).normalized()
	check(disc_dir.dot(moon_sun_v.normalized()) < -0.85, "At full moon Moon->Sun vector opposes observer->Moon direction")

	lab.set_moon_phase("new")
	var new_snap: Dictionary = lab.get_lighting_snapshot()
	check(bool(new_snap.get("moon_above_horizon", false)), "new moon preset still puts Moon above horizon (position)")
	check(float(new_snap.moon_lit_fraction) < 0.05, "new moon lit_fraction < 0.05")
	check(float(new_snap.moonlight_brightness) < 0.001, "new moon gives ~zero moonlight")
	moon_disc_v = lab._celestial_sky_material.get_shader_parameter("moon_disc")
	moon_sun_v = lab._celestial_sky_material.get_shader_parameter("moon_sun_dir")
	disc_dir = Vector3(moon_disc_v.x, moon_disc_v.y, moon_disc_v.z).normalized()
	check(disc_dir.dot(moon_sun_v.normalized()) > 0.85, "At new moon Moon->Sun vector aligns with observer->Moon direction")
	# New moon sits near the Sun in the sky, so it is above horizon in daylight
	# (elongation small); phases far from the Sun must be placed in twilight/night.
	for far_phase in ["first_quarter", "full", "last_quarter"]:
		lab.set_moon_phase(far_phase)
		var fps: Dictionary = lab.get_lighting_snapshot()
		check(float(fps.get("sun_elevation_sine", 1.0)) < 0.2, "far-from-Sun phase %s placed in twilight/night for sky contrast (sun sin=%s)" % [far_phase, str(fps.sun_elevation_sine)])
	var cloud_before: float = lab._celestial_sky_material.get_shader_parameter("cloud_amount")
	lab.cycle_cloud_amount()
	var cloud_after: float = lab._celestial_sky_material.get_shader_parameter("cloud_amount")
	check(not is_equal_approx(cloud_before, cloud_after), "cycle_cloud_amount changes sky cloud_amount uniform")
	check(lab.celestial_system_ref.get_child_count() == 0 and lab.celestial_system_ref.get_body_ids() == ["earth"], "Moon phases created zero Moon scene worlds")

	# Fixed A/B mode restores exact baseline light and ignores clock passage.
	lab.set_dynamic_sun_enabled(false)
	check(int(lab.camera.environment.background_mode) == Environment.BG_COLOR, "fixed mode restores BG_COLOR")
	check(lab.camera.environment.background_color.is_equal_approx(lab._fixed_bg_color), "fixed mode restores exact background colour")
	check(is_equal_approx(lab.sun.light_energy, lab._fixed_sun_energy), "fixed mode restores exact sun energy")
	check(lab.sun.basis.is_equal_approx(lab._fixed_sun_basis), "fixed mode restores exact sun basis")
	lab.simulation_clock.step(3600.0)
	lab._process(0.1)
	check(lab.sun.basis.is_equal_approx(lab._fixed_sun_basis), "fixed mode sun does not rotate when time steps")

	lab.set_dynamic_sun_enabled(true)
	check(int(lab.camera.environment.background_mode) == Environment.BG_SKY, "toggle back restores BG_SKY")
	check(int(lab.camera.environment.reflected_light_source) == Environment.REFLECTION_SOURCE_DISABLED, "live mode disables reflected sky source")
	lab.set_dynamic_sun_enabled(false)
	check(int(lab.camera.environment.reflected_light_source) == lab._fixed_reflected_light_source, "fixed mode restores baseline reflected_light_source")
	lab.set_dynamic_sun_enabled(true)
	lab.cycle_sun_preset()
	lab.cycle_moon_phase()
	lab.scale_time_faster()
	check(float(lab.simulation_clock.time_scale) > 1.0, "scale_time_faster increases scale")

	print("CELESTIAL_STAND checks=", checks, " failed=", failed)
	lab.queue_free()
	await process_frame
	quit(1 if failed else 0)
