extends SceneTree
const Layers = preload("res://scripts/world/planetary/generation/surface_layers.gd")
var failures := 0


func check(condition: bool, label: String) -> void:
	if not condition:
		push_error(label)
		failures += 1


func _initialize() -> void:
	quit(1)
	run_tests()


func at(body: Layers.Generator, lat: float, lon: float) -> Dictionary:
	var r: Dictionary = body.sample(Layers.Generator.direction(lat, lon)).layers
	check(r.site.temp_c == r.climate.temp_c and r.site.moisture == r.climate.moisture, "site climate")
	check(r.geography.elevation_m == r.terrain.base_m and r.terrain.elevation_m == r.site.elevation_m, "site height")
	return r


func run_tests() -> void:
	var profiles: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(Layers.PROFILES))
	var earth := Layers.create(profiles.earth)
	var forest := at(earth, -3, -62)
	var desert := at(earth, 23, 10)
	var taiga := at(earth, 62.4, 94.7)
	var alps := at(earth, 45.83, 6.86)
	var ice := at(earth, 72, -40)
	var pole := at(earth, -90, 0)
	check(forest.climate.precip_mm_year > 1800 and forest.cover.tree_fraction > 0.8, "Amazon")
	check(desert.site.biome == "desert" and desert.land_cover.bare > 0.95 and not desert.cover.eligible, "Sahara")
	check(is_equal_approx(desert.climate.temp_c, 23.89) and is_equal_approx(desert.climate.relative_humidity, 0.2205), "POWER node and units")
	check(is_equal_approx(desert.climate.precip_mm_year, 0.06 * 365.25), "rain conversion")
	check(taiga.site.biome == "forest" and taiga.climate.temp_c < 0 and taiga.cover.tree_fraction > 0.7, "Siberia")
	check(alps.geography.elevation_m > 2500 and alps.land_cover.snow_ice > 0.2, "Alps")
	check(ice.land_cover.snow_ice > 0.95 and not ice.cover.eligible, "Greenland")
	check(pole.land_cover.source == "unmapped" and pole.climate.temp_c < -35, "south pole")
	var vietnam := at(earth, 15.65, 107.05)
	check(is_equal_approx(vietnam.land_cover.trees, 0.97) and vietnam.land_cover.bare == -1.0, "Vietnam partial forest")
	var partial := at(earth, 20.45, 7.75)
	check(partial.land_cover.source == "worldcover_partial" and partial.land_cover.trees == 0.0, "partial tree data")
	check(partial.land_cover.snow_ice == -1.0 and partial.cover.tree_fraction >= 0, "partial snow nodata")
	var ocean := at(earth, 0, 180)
	check(ocean == at(earth, 0, -180) and not ocean.geography.land, "date line")
	check(ocean.climate.root_wetness == -1.0 and ocean.land_cover.source == "ocean", "marine nodata")
	check(absf(at(earth, 0, 179.999).climate.temp_c - at(earth, 0, -179.999).climate.temp_c) < 0.01, "wrapped interpolation")
	var planet := Layers.create(profiles.test_planet)
	var twin := Layers.create(profiles.test_planet)
	var land := 0
	var water := 0
	var humidities := {}
	for i in 72:
		var sample_a := at(planet, 15, i * 5)
		var sample_b := at(twin, 15, i * 5)
		check(sample_a == sample_b, "repeatable longitude")
		humidities[sample_a.climate.relative_humidity] = true
		if sample_a.geography.land:
			land += 1
		else:
			water += 1
			check(not sample_a.cover.eligible and sample_a.caves.probability == 0, "ocean exclusions")
	check(land > 0 and water > 0 and humidities.size() > 10, "procedural geography")
	check(at(planet, 90, 0).climate.temp_c < at(planet, 0, 0).climate.temp_c, "polar gradient")
	var dry: Dictionary = profiles.test_planet.duplicate(true)
	dry.climate.humidity = 0.0
	var arid := Layers.create(dry)
	check(at(arid, 15, 0).climate.precip_mm_year == 0 and at(arid, 15, 0).geography == at(planet, 15, 0).geography, "independent climate")
	var moon := Layers.create(profiles.moon)
	check(at(moon, 0, 0).land_cover.source == "airless" and at(moon, 0, 0).climate.precip_mm_year == 0, "airless moon")
	for invalid in [{"source": "unknown"}, profiles.earth.climate, {"source": "procedural"}]:
		var profile: Dictionary = profiles.test_planet.duplicate(true)
		profile.climate = invalid
		check(Layers.create(profile) == null, "reject invalid or foreign provider")
	if failures == 0:
		print("PLANET_GEOGRAPHY_PASS land=", land, " ocean=", water, " humidity_samples=", humidities.size())
		quit(0)
