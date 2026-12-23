extends SceneTree

const Earth = preload("res://scripts/world/earth/earth_flight_world.gd")
const Chart = preload("res://scripts/world/moon_range/chart.gd")
const Climate = preload("res://scripts/world/planetary/surface_climate.gd")
const Precipitation = preload("res://scripts/world/earth/precipitation.gd")
var failures := 0


func check(ok: bool, label: String) -> void:
	if not ok:
		push_error(label)
		failures += 1


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var world := Earth.new()
	root.add_child(world)
	world.render_enabled = false
	check(world.setup(), "Earth MVP setup")
	var anchor := world.surface_center_direction
	world.prepare_surface_region(Vector3.RIGHT)
	check(world.pipeline == null and world.surface_center_direction == anchor, "MVP keeps its DEM anchor")
	var pipeline = world._environment_pipeline
	for n in [Vector3.UP, Vector3.DOWN, Vector3.RIGHT]:
		var state: Dictionary = pipeline.sample(n, 0)
		var far: Dictionary = pipeline.sample(n, 2)
		check(state.mean_temperature_c == far.mean_temperature_c and state.snow_mask == far.snow_mask, "LOD")
		var land: Dictionary = pipeline.sample_dem(n, 50.0)
		if n.y != 0:
			check(land.mean_temperature_c < -20 and land.biome_code == 3, "polar tundra")
			check(land.snow_mask > 0.5 and land.tree_density == 0 and land.grass_density == 0, "polar cover")
		else:
			check(land.mean_temperature_c > 20 and land.snow_mask == 0, "equator")
			var summit: Dictionary = pipeline.sample_dem(n, 6050.0)
			check(is_equal_approx(land.mean_temperature_c - summit.mean_temperature_c, 37.2), "lapse")
			check(summit.snow_mask == 1 and summit.tree_density == 0, "summit")

	var position := Earth.Elevation.direction(0, 0)
	var day := world.get_surface_state(position)
	world.environment_seconds = Climate.EARTH_DAY_S * 0.5
	var night := world.get_surface_state(position)
	check(day.temperature_c > day.mean_temperature_c and night.temperature_c < day.mean_temperature_c, "Earth day/night")
	for key in ["mean_temperature_c", "snow_mask", "tree_density", "grass_density", "biome_code", "elevation_m"]:
		check(day[key] == night[key], "stable " + key)
	world.environment_seconds *= 2.0
	check(is_equal_approx(day.temperature_c, world.get_surface_state(position).temperature_c), "daily repeat")
	var west := world.get_surface_state(Earth.Elevation.direction(32, -180))
	var east := world.get_surface_state(Earth.Elevation.direction(32, 180))
	check(absf(west.temperature_c - east.temperature_c) < 0.001 and west.weather == east.weather, "dateline")
	check(pipeline.sample_dem(Vector3.UP, -10).snow_mask == 0, "no land cover on water")

	var wet := {"direction":Vector3.RIGHT, "moisture":1.0, "daily_amplitude_c":6.0, "mean_temperature_c":1.0}
	check(Climate.weather(wet, Vector3.RIGHT, 0).weather == "rain", "warm front")
	check(Climate.weather(wet, Vector3.LEFT, 0).weather == "snow", "freezing front")
	wet.moisture = 0.0
	check(Climate.weather(wet, Vector3.LEFT, 0).weather == "clear", "dry frost")
	var drops := Precipitation.new()
	root.add_child(drops)
	drops.show_weather("rain")
	check(drops.emitting and drops.visible, "rain emitter")
	drops.show_weather("snow")
	check(drops.emitting and drops.initial_velocity_max < 3, "snow emitter")
	drops.show_weather("clear")
	check(not drops.emitting and not drops.visible, "stop emitter")

	var moon := Chart.new()
	var lit := Chart.sunlight(0)
	var hot := moon.get_surface_state(lit)
	var dark := moon.get_surface_state(-lit)
	check(hot.temperature_c > 119 and dark.temperature_c == -170, "lunar extremes")
	check(moon.get_surface_state(lit, Climate.MOON_DAY_S * 0.5).temperature_c < -150, "lunar rotation")
	for sample in [hot, dark]:
		check(sample.weather == "none" and sample.tree_density == 0 and sample.grass_density == 0 and sample.snow_mask == 0, "vacuum")
	print("SURFACE_CLIMATE failures=", failures, " Earth=", day.temperature_c, "/", night.temperature_c,
		" Moon=", hot.temperature_c, "/", dark.temperature_c)
	quit(int(failures > 0))
