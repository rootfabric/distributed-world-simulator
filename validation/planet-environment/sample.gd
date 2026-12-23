extends SceneTree
# Sample the actual body-fixed MVP providers in one-degree cells at tick zero.
const Earth = preload("res://scripts/world/earth/earth_flight_world.gd")
const Chart = preload("res://scripts/world/moon_range/chart.gd")


func _initialize() -> void:
	export_map.call_deferred()


func export_map() -> void:
	var earth := Earth.new()
	earth.render_enabled = false
	root.add_child(earth)
	if not earth.setup():
		quit(1)
		return
	var moon := Chart.new()
	var out := FileAccess.open("res://artifacts/temperatures.csv", FileAccess.WRITE)
	out.store_line("latitude,longitude,earth_mean_c,earth_c,moon_surface_c")
	for y in 180:
		var lat := 89.5 - y
		for x in 360:
			var lon := x - 179.5
			var up := Earth.Elevation.direction(lat, lon)
			var air := earth.get_surface_state(up)
			var soil := moon.get_surface_state(up)
			out.store_line("%.1f,%.1f,%.2f,%.2f,%.2f" % [lat, lon, air.mean_temperature_c, air.temperature_c, soil.temperature_c])
	out.close()
	print("TEMPERATURE_MAP 64800 cells")
	quit()
