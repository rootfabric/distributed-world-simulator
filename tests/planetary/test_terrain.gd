extends SceneTree
const Layers = preload("res://scripts/world/planetary/generation/surface_layers.gd")
const Body = Layers.Generator
const Patch = preload("res://scripts/world/planetary/generation/terrain_patch.gd")
var failures := 0


func check(valid: bool, label: String) -> void:
	if not valid:
		failures += 1
		push_error(label)


func _initialize() -> void:
	quit(1)
	run_tests()


func point(body: Body, lat: float, lon: float) -> Dictionary:
	var up := Body.direction(lat, lon)
	var r := body.sample(up)
	var t: Dictionary = r.layers.terrain
	check(absf(body.terrain.height(up) - t.elevation_m) < 0.001, "height query")
	check(t.elevation_m == r.layers.site.elevation_m and t.slope_deg == r.layers.site.slope_deg, "site contract")
	check(t.normal.is_normalized() and t.normal.dot(up) > 0, "normal")
	print("point ", lat, " ", lon, " dh=", snappedf(t.delta_m, 0.01),
		" ridge=", snappedf(t.ridge_weight, 0.01), " sand=", snappedf(t.dune_weight, 0.01))
	return t


func patches(a: Body, b: Body, face: int) -> void:
	var cell := Vector3i(face, 101, 703)
	var fine := Patch.build(a, cell, 11, 16, Patch.RIGHT)
	var coarse := Patch.build(b, cell + Vector3i(0, 1, 0), 11, 8)
	var low := Patch.build(b, cell, 11, 8)
	var render := Patch.mesh(fine)
	var shape := Patch.collider(Patch.build(b, cell, 11, 16, Patch.RIGHT))
	var triangles := render.get_faces()
	var faces := shape.get_faces()
	check(triangles.size() == 16 * 16 * 6 and faces.size() == triangles.size(), "topology")
	var error := 0.0
	for i in triangles.size():
		error = maxf(error, faces[i].distance_to(triangles[i]))
	check(error < 0.001, "render vs collider")
	for n in render.surface_get_arrays(0)[Mesh.ARRAY_NORMAL]:
		check(n.dot(fine.origin) > 0, "outward winding")
	for y in 9:
		for x in 9:
			check(low.vertices[9 * y + x].distance_to(fine.vertices[34 * y + 2 * x]) < 0.001, "LOD shared nodes")
	for j in 17:
		var expected: Vector3 = coarse.vertices[(j >> 1) * 9]
		if j % 2:
			expected = expected.lerp(coarse.vertices[((j >> 1) + 1) * 9], 0.5)
		var seam: Vector3 = fine.vertices[j * 17 + 16] + fine.origin - coarse.origin
		check(seam.distance_to(expected) < 0.001, "stitched boundary")


func check_overlay() -> void:
	var chart := Layers.EarthMap.new()
	chart._planet_enabled = false
	var physical := Layers.EarthMap.new()
	physical._planet_enabled = true
	for key in ["drain 20260726", "rock 1337"]:
		chart.relief = Layers.EarthMap.Elevation.Relief.new(key)
		physical.relief = Layers.EarthMap.Elevation.Relief.new(key)
		var model := Layers.create(Layers.earth_overlay(key))
		var peak := 0.0
		for site in [Vector2(62.4,94.7), Vector2(62.40688,94.71541), Vector2(23.00774,10.00871), Vector2(46.20129,7.51139)]:
			for i in range(-12, 13):
				var n := Body.direction(site.x + i * 0.0001, site.y)
				var local := chart.anchor.transposed() * n
				var original := chart.surface(local)
				var delta := model.terrain.displacement(n)
				peak = maxf(peak, absf(delta))
				check(absf(delta) <= 3.0, "bounded overlay")
				check(absf(model.terrain.height(n) - original - delta) < 0.001, "preserve authored height")
				check(absf(physical.surface(local) - original - delta) < 0.001, "player floor")
		check(peak > 0.01, "active overlay")
		print("OVERLAY ", key, " max_m=", peak)


func run_tests() -> void:
	check_overlay()
	var p: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(Layers.PROFILES))
	var variant: Dictionary = p.earth.duplicate(true)
	variant.terrain.local_relief = 1.0
	var detailed := Layers.create(variant)
	var crest := point(detailed, 23.00774, 10.00871)
	check(crest.sand_crest_m > 4, "crescent dune")
	check(point(detailed, 62.40688, 94.71541).ravine_m > 4, "ravine")
	check(point(detailed, 46.20129, 7.51139).outcrop_m > 9, "outcrop")
	check(detailed.sample(Layers.EarthMap.direction(0, 0)).layers.terrain.delta_m == 0, "protected site")
	variant.terrain.wind_deg += 90
	var changed := point(Layers.create(variant), 23.00774, 10.00871)
	check(absf(changed.sand_crest_m - crest.sand_crest_m) > 0.01, "crescent wind")
	variant.terrain.local_relief = -1
	check(Layers.create(variant) == null, "local relief validation")
	var dry: Dictionary = p.test_satellite.duplicate(true)
	dry.terrain.local_relief = 1
	var bare := point(Layers.create(dry), 23, 10)
	check(bare.sand_crest_m == 0 and bare.ravine_m == 0, "airless exclusions")
	var earth := Layers.create(p.earth)
	var amazon := point(earth, -3, -62)
	var sahara := point(earth, 23, 10)
	var alps := point(earth, 45.83, 6.86)
	var polar := point(earth, -90, 0)
	# Compare equal 2.4 km windows. Stacking the legacy rock noise used to bury the dune field.
	var ranges := []
	for centre in [Body.direction(23, 10), Body.direction(45.83, 6.86), Body.direction(-3, -62)]:
		var east: Vector3 = centre.cross(Vector3.UP).normalized()
		var south: Vector3 = east.cross(centre)
		var lo := INF
		var hi := -INF
		for y in range(-12, 13):
			for x in range(-12, 13):
				var n: Vector3 = (centre * earth.radius_m() + (east * x + south * y) * 100.0).normalized()
				var h := earth.terrain.height(n)
				lo = minf(lo, h)
				hi = maxf(hi, h)
		ranges.append(hi - lo)
	check(ranges[1] > 2.0 * ranges[0] and ranges[0] > 2.0 * ranges[2], "regional relief separation")
	print("sampled ranges ", ranges)
	check(sahara.dune_weight > 0.2 and amazon.dune_weight == 0 and alps.dune_weight == 0, "dry dunes")
	check(alps.ridge_weight > amazon.ridge_weight + 0.2 and polar.ridge_weight < 0.1, "ridge and ice")
	check(point(earth, 0, 180).delta_m == 0, "ocean")
	check(earth.sample(Layers.EarthMap.direction(0, 0)).layers.terrain.delta_m == 0, "Earth site")
	var rotated: Dictionary = p.earth.duplicate(true)
	rotated.terrain.wind_deg += 90
	var wind := Layers.create(rotated)
	var rotated_sand := point(wind, 23, 10)
	check(rotated_sand.base_m == sahara.base_m and absf(rotated_sand.delta_m - sahara.delta_m) > 0.01, "wind rotates dunes")
	check(point(wind, -3, -62).delta_m == amazon.delta_m, "wind leaves forest intact")
	var moon := Layers.create(p.moon)
	check(moon.sample(Layers.Chart.SITE.y).layers.terrain.delta_m == 0, "Moon site")
	var satellite := Layers.create(p.test_satellite)
	var planet := Layers.create(p.test_planet)
	var min_crater := 0.0
	var max_rim := 0.0
	var max_plateau := 0.0
	for i in 512:
		var up := Body.direction(i % 151 - 75, i * 137.51)
		var t: Dictionary = satellite.sample(up).layers.terrain
		min_crater = minf(min_crater, t.crater_m)
		max_rim = maxf(max_rim, t.crater_m)
		check(t.dune_weight == 0.0 and t.elevation_m > -satellite.radius_m(), "airless surface")
		var result: Dictionary = planet.sample(up).layers
		max_plateau = maxf(max_plateau, result.terrain.plateau_weight)
		check(result.geography.land == (result.terrain.elevation_m > result.geography.sea_level_m), "coastline")
	check(min_crater < -1 and max_rim > 0.1 and max_plateau > 0.3, "crater bowls, rims and plateaus")
	print("craters=", min_crater, "..", max_rim, " max plateau=", max_plateau)
	var control: Dictionary = p.test_planet.duplicate(true)
	control.terrain.intensity = 0
	var plain := Layers.create(control)
	for i in 35:
		var up := Body.direction(i, i * 10)
		var before: Dictionary = plain.sample(up).layers
		var after: Dictionary = planet.sample(up).layers
		check(before.geography == after.geography and before.climate == after.climate, "no feedback")
		check(before.terrain.delta_m == 0.0, "disabled relief")
	control.terrain.scale_m = -2
	check(Layers.create(control) == null, "invalid scale")
	# +X face at u=1 meets +Y face at v=1. Their varying coordinates swap axes.
	var left := Patch.build(earth, Vector3i(0, 2047, 701), 11, 8)
	var right := Patch.build(earth, Vector3i(2, 701, 2047), 11, 8)
	for i in 9:
		var from_left: Vector3 = left.origin + left.vertices[i * 9 + 8]
		var from_right: Vector3 = right.origin + right.vertices[8 * 9 + i]
		check(from_left.distance_to(from_right) < 0.001, "cube seam")
	var twin := Layers.create(p.test_planet)
	for face in 6:
		patches(planet, twin, face)
	patches(earth, Layers.create(p.earth), 0)
	patches(moon, Layers.create(p.moon), 3)
	if failures == 0:
		print("PLANET_TERRAIN_PASS")
		quit(0)
