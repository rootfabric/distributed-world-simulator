extends SceneTree
# Exercise the MVP's camera-relative render path on real DEM sites.
const Earth = preload("res://scripts/world/earth/earth_flight_world.gd")


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var earth := Earth.new()
	root.add_child(earth)
	var camera := Camera3D.new()
	root.add_child(camera)
	camera.make_current()
	if not earth.setup():
		quit(1)
		return
	var found := {}
	for latitude in [10, 30, 45, 60, 70, 80]:
		for longitude in range(-175, 180, 5):
			var up := Earth.Elevation.direction(latitude, longitude)
			var state := earth.get_surface_state(up)
			if state.elevation_m < 10 or state.elevation_m > 1600:
				continue
			var forest: bool = state.tree_density > 0.3 and state.grass_density > 0.0
			if not forest and state.snow_mask < 0.5:
				continue
			if found.has(forest):
				continue
			var eye := earth.get_surface_point(up) + up * 2.0
			earth.update_for_view(eye, eye, true)
			earth._process(0.016)
			var cover = earth._surface.cover
			var snow: float = earth._surface.materials[0].get_shader_parameter("climate_snow")
			var trees: float = cover.layers[1].material_override.get_shader_parameter("growth")
			var grass: float = cover.layers[0].material_override.get_shader_parameter("growth")
			print(latitude, " ", longitude, " tree=", trees, " grass=", grass, " snow=", snow)
			if not is_equal_approx(snow, state.snow_mask) or not is_equal_approx(trees, state.tree_density) \
					or not is_equal_approx(grass, state.grass_density):
				quit(1)
				return
			found[forest] = true
	print("MVP_COVER sites=", found.size())
	quit(int(found.size() != 2))
