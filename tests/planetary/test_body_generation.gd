extends SceneTree
const Layers = preload("res://scripts/world/planetary/generation/surface_layers.gd")
const Generator = Layers.Generator
var failures := 0


func check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		push_error(label)


func _initialize() -> void:
	# A script error must not yield a passing exit status.
	quit(1)
	run_tests()


func ore(_p, _up, inputs, cell) -> Dictionary:
	return {"rock": inputs.site.lithology, "id": cell.id + "/0"}


func run_tests() -> void:
	var profiles: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(Layers.PROFILES))
	check(Generator.direction(90, 25) == Generator.direction(90, -70), "pole")
	check(Generator.direction(-20, 180) == Generator.direction(-20, -180), "dateline")
	for n in [Vector3.UP, Vector3.DOWN, Vector3.ONE, -Vector3.ONE, Vector3(0, -1, 1)]:
		var address := Generator.address(n, 15)
		check(Generator.address(Generator.center(address, 15), 15) == address, "seam address")
	for face in 6:
		for i in 8:
			for j in 8:
				var c := Vector3i(face, i, j)
				check(Generator.address(Generator.center(c, 3), 3) == c, "cell roundtrip")
	var early := Generator.new()
	early.add_layer("probe", [], func(_p, _u, _i, _c): return {"ok": true})
	check(not early.compile_layers(), "unconfigured compile")
	check(early.sample(Vector3.UP).is_empty() and early.sample(Vector3.UP).is_empty(), "unconfigured repeat")
	check(early.configure(profiles.moon) and not early.sample(Vector3.UP).is_empty(), "late configure")
	var bad := Generator.new()
	check(bad.configure(profiles.moon), "configure")
	check(bad.add_layer("a", ["b"], ore) and not bad.compile_layers(), "missing dependency")
	check(bad.add_layer("b", ["a"], ore) and not bad.compile_layers(), "cycle")
	check(not bad.add_layer("b", [], ore), "duplicate")
	for field in ["radius_m", "version", "wavelength_m"]:
		var invalid: Dictionary = profiles.test_satellite.duplicate()
		invalid[field] = 0
		check(Layers.create(invalid) == null, "invalid " + field)
	var satellite := Layers.create(profiles.test_satellite)
	var other := Layers.create(profiles.test_satellite)
	check(satellite.sample(Vector3.ZERO).is_empty(), "invalid direction")
	check(satellite.generate_cell(Vector3i(6, 0, 0), 2).is_empty(), "invalid face")
	check(other.add_layer("ore", ["site"], ore), "extension")
	var count := 0
	var preview_cell := Vector3i.ZERO
	var results := []
	for i in 128:
		var c := Vector3i(1, i, 350)
		var r := satellite.generate_cell(c, 11)
		results.append(r)
		for item in r.layers.caves.instances:
			check(item.type in Layers.Geology.DRY_TYPES and item.id == r.cell_id + "/caves/0", "basalt cave")
			count += 1
			preview_cell = c
		check(satellite.generate_cell(c, 12).layers.caves.instances.is_empty(), "LOD duplication")
	check(count > 0 and count < 128, "cave distribution")
	var preview := preload("res://scripts/world/planetary/generation/cave_layer.gd").preview(satellite, preview_cell, 11)
	check(preview.geometry.stamps > 0 and preview.geometry.pages_count > 0, "cave geometry")
	print("preview stamps=", preview.geometry.stamps)
	results.reverse()
	for i in 128:
		var r := other.generate_cell(Vector3i(1, 127 - i, 350), 11)
		check(r.layers.ore.rock == "basalt", "ore dependency")
		r.layers.erase("ore")
		check(r == results[i], "order and extension invariance")
	var n := Vector3.RIGHT
	var variant: Dictionary = profiles.test_satellite.duplicate()
	variant.seed += 1
	check(Layers.create(variant).sample(n).layers.site.elevation_m != satellite.sample(n).layers.site.elevation_m, "seed")
	var moon := Layers.create(profiles.moon)
	var chart := Layers.Chart.new()
	for up in [Vector3.UP, Vector3.RIGHT, Vector3.FORWARD]:
		var r := moon.sample(up)
		check(r.layers.terrain.base_m == chart.get_surface_height(up), "lunar height")
		check(not r.layers.cover.eligible and r.layers.geology.surface == "regolith" and r.layers.geology.weights.keys().all(func(kind): return kind in Layers.Geology.DRY_TYPES), "lunar isolation")
	var earth := Layers.create(profiles.earth)
	var pad := earth.sample(Layers.EarthMap.direction(0, 0))
	check(pad.layers.site.protected and pad.layers.caves.probability == 0, "pad protection")
	var ocean := earth.sample(Vector3(-1, 0, 0))
	check(ocean.layers.site.elevation_m <= 0 and not ocean.layers.cover.eligible and ocean.layers.caves.probability == 0, "ocean")
	var land := 0
	var families := {}
	var planned := 0
	for face in 6:
		for i in 12:
			for j in 12:
				var direction := Generator.center(Vector3i(face, i, j), 4)
				var address := Generator.address(direction, 15)
				var region := earth.generate_cell(address, 15)
				var site: Dictionary = region.layers.site
				if site.elevation_m <= 0:
					check(region.layers.caves.instances.is_empty(), "no sea caves underwater")
					continue
				land += 1
				families[site.lithology] = true
				for item in region.layers.caves.instances:
					planned += 1
					check(item.wire.size() == 9 and region.layers.geology.weights[item.type] > 0, "earth wire")
	check(families.size() > 1 and planned > 0 and land < 864, "Earth diversity")
	print("earth samples=864 land=", land, " lithologies=", families.size(), " caves=", planned)
	print("satellite caves=", count, " earth pad=", pad.layers.site.elevation_m)
	if failures == 0:
		print("BODY_GENERATION_PASS")
		quit(0)
