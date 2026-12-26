extends SceneTree
const Layers = preload("res://scripts/world/planetary/generation/surface_layers.gd")
const Habitat = Layers.Habitat
var failures := 0


func check(ok: bool, message: String) -> void:
	if not ok:
		push_error(message)
		failures += 1


func evaluate(d: Dictionary, settings := {}) -> Dictionary:
	return Habitat.sample({"habitat": settings}, Vector3.RIGHT, d, {})


func ice_boundary(profile: Dictionary, site: Dictionary) -> void:
	var map := preload("res://scripts/world/planetary/generation/land_cover.gd").new()
	map._grid.resize(2 * map.WIDTH * 3)
	site.geography.latitude_deg = 83.95
	site.terrain.slope_deg = 0
	site.terrain.dune_weight = 0
	site.terrain.normal = Vector3.RIGHT
	site.climate.moisture = 0.8
	site.climate.warm_month_c = 18
	for snow in [30, 56]:
		map._grid[0] = 90
		map._grid[3] = 40
		map._grid[5] = snow
		var previous := 1.0
		for i in 201:
			site.geography.longitude_deg = -179.95 + 0.1 * i / 200
			site.land_cover = map.sample(profile, Vector3.RIGHT, site, {})
			site.regional_cover = map.blended(profile, Vector3.RIGHT, site, {})
			site.geology = Layers.Geology.sample(profile, Vector3.RIGHT, site, {})
			var h := Habitat.sample(profile, Vector3.RIGHT, site, {})
			if i == 0:
				check(h.trees > 0.5, "forest before snow")
			else:
				check(absf(h.trees - previous) < 0.04, "continuous snow boundary")
			if i > 100 and snow == 56:
				check(site.geology.surface == "ice" and h.trees == 0 and h.understory == 0, "solid ice")
			previous = h.trees


func _initialize() -> void:
	var profiles: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(Layers.PROFILES))
	var earth := Layers.create(profiles.earth)
	ice_boundary(profiles.earth, earth.sample(Layers.Generator.direction(62.4,94.7)).layers)
	for lon in [94.7, 94.8, -62.0, 10.0, 6.8, 180.0]:
		var lat := 62.4 if lon > 90 else -3.0
		var a: Dictionary = earth.sample(Layers.Generator.direction(lat, lon - 1e-7)).layers.regional_cover
		var b: Dictionary = earth.sample(Layers.Generator.direction(lat, lon + 1e-7)).layers.regional_cover
		for key in ["trees", "bare", "snow_ice"]:
			check(absf(a[key] - b[key]) < 0.00001, "map seam " + str(lon))
	var data := {
		"geography": {"land": true, "sea_level_m": 0},
		"site": {"biome": "forest"},
		"terrain": {"normal": Vector3.RIGHT, "elevation_m": 100, "slope_deg": 0, "dune_weight": 0},
		"climate": {"source": "procedural", "moisture": 0.8, "temp_c": 4.5, "warm_month_c": 16},
		"geology": {"surface": "soil", "cover_m": 0.5, "fracturing": 0.5},
		"regional_cover": {"trees": 0.8, "snow_ice": 0.0, "bare": 0.0},
		"cover": {"catalog": "test_manual"}}
	var mixed := evaluate(data)
	check(is_equal_approx(mixed.weights.taiga, 0.4) and is_equal_approx(mixed.weights.temperate, 0.4), "mixed forest")
	for field in ["height", "slope", "soil", "darkness", "sand", "aridity", "cold", "canopy", "snow"]:
		var d := data.duplicate(true)
		var previous := mixed
		var worst := 0.0
		for i in 501:
			var u := i / 500.0
			var settings := {}
			match field:
				"height": d.terrain.elevation_m = 100 + u * 4000
				"slope": d.terrain.slope_deg = 55 * u
				"soil": d.geology.cover_m = 0.5 * (1 - u)
				"darkness": settings.irradiance = 1 - u
				"sand": d.terrain.dune_weight = u
				"aridity": d.climate.moisture = 0.8 * (1 - u)
				"cold": d.climate.warm_month_c = 16 * (1 - u)
				"canopy": d.regional_cover.trees = 0.8 * (1 - u)
				"snow": d.regional_cover.snow_ice = u
			var current := evaluate(d, settings)
			var total := 0.0
			for k in current.weights:
				total += current.weights[k]
				worst = maxf(worst, absf(current.weights[k] - previous.weights[k]))
			for k in ["trees", "understory"]:
				worst = maxf(worst, absf(current[k] - previous[k]))
				check(current[k] >= 0 and current[k] <= 1, field + " probability")
			check(is_equal_approx(total, 1) and current.trees <= previous.trees + 1e-8, field + " monotonic")
			previous = current
		print(field, " max_step=", worst, " end=", previous.biome)
		check(worst < 0.03 and is_zero_approx(previous.trees), field + " transition")
	check(evaluate(data, {"fixed_star": [-1,0,0], "diffuse": 0}).understory == 0, "permanent night")
	check(evaluate(data, {"root_depth_m": 2}).trees < mixed.trees, "deep roots")
	check(evaluate(data, {"treeline_m": 50, "transition_m": 20}).trees == 0, "low treeline")
	for bad in [{"fixed_star": [0,0,0]}, {"root_depth_m": 0}, {"diffuse": 2}, {"unknown": 1}]:
		check(not Habitat.valid({"habitat": bad}), "invalid setting")
	var other: Dictionary = profiles.test_planet.duplicate(true)
	other.habitat = {"fixed_star": [-1,0,0], "diffuse": 0.0}
	var night: Dictionary = Layers.create(other).sample(Layers.Generator.direction(15,40)).layers.habitat
	check(night.trees == 0 and night.light == 0, "profile integration")
	if failures == 0:
		print("PLANET_TRANSITIONS_PASS")
	quit(int(failures > 0))
