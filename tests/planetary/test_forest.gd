extends SceneTree
const Layers = preload("res://scripts/world/planetary/generation/surface_layers.gd")
const Plants = preload("res://scripts/world/planetary/generation/planting.gd")
const Forest = preload("res://scripts/world/planetary/generation/forest.gd")
var failures := 0


func check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		push_error(label)


func _initialize() -> void:
	quit(1)
	var profiles: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(Layers.PROFILES))
	var p: Dictionary = profiles.earth
	p.terrain.local_relief = 1.0
	var body := Layers.create(p)
	var up := Layers.Generator.direction(62.4, 94.7)
	var east := up.cross(Vector3.UP).normalized()
	var d: Dictionary = body.sample(up).layers
	var inside := 0
	var open := 0
	var edge := 0
	var herbs := 0
	var shrubs := 0
	var glades := 0
	var stems := 0
	var seen := {}
	var lod := Plants.level(body)
	var cell := Layers.Generator.address(up, lod)
	var page := Plants.page(body, cell)
	for batch in [page, Plants.page(body, cell + Vector3i(0, 1, 0))]:
		for item in batch:
			check(not seen.has(item.id), "overlapping ownership")
			seen[item.id] = true
			if item.kind == "stone":
				continue
			var field: Dictionary = body.sample(item.point).layers.forest
			if item.mode == "trunk":
				check(field.canopy > 0, "stem in clearing")
				stems += 1
			elif item.kind in ["hazel", "rose"]:
				shrubs += 1
			else:
				herbs += 1
				if field.glade > 0.65:
					glades += 1
	check(herbs > stems and stems > 10 and shrubs > 0 and glades > 0, "forest strata")
	check(Plants.page(Layers.create(p), cell) == page, "independent worker")
	var data := Forest.catalog()
	for model in data.models.values():
		check(load(model.mesh) is Mesh, "catalog mesh")
	# Hold habitat fixed to distinguish woodland structure from climate gradients.
	var other := Forest.new()
	var variant := p.duplicate(true)
	variant.seed += 19
	check(other.setup(variant), "variant")
	var changed := 0
	for i in 601:
		var n: Vector3 = (up * p.radius_m + east * i).normalized()
		var f := body.forest.sample(p, n, d, {})
		check(f.canopy >= 0 and f.canopy <= d.habitat.trees and f.lower <= d.habitat.understory, "habitat bounds")
		if f.edge > 0.75:
			edge += 1
		if f.glade > 0.75:
			open += 1
		if f.canopy > 0.55:
			inside += 1
		if absf(other.sample(variant, n, d, {}).canopy - f.canopy) > 0.1:
			changed += 1
	check(inside > 15 and open > 15 and edge > 15 and changed > 50, "groves, glades, margins and seed")
	for face in 6:
		var corner := Vector3i(face, 0, 0)
		var point := -Vector3.ONE * (1.0 + 0.1 / (1 << lod))
		point[face >> 1] = 1 if face % 2 == 0 else -1
		check(Layers.Generator.address(Plants.fold(point, corner, lod), lod) == corner, "grass corner")
	var a := Vector3(1, 1 - 1e-11, 0).normalized()
	var b := Vector3(1 - 1e-11, 1, 0).normalized()
	check(Layers.Generator.address(a, lod).x != Layers.Generator.address(b, lod).x, "cross face")
	var left := body.forest.sample(p, a, d, {})
	var right := body.forest.sample(p, b, d, {})
	for key in left:
		check(absf(left[key] - right[key]) < 0.001, "face continuity " + key)
	var no_life: Dictionary = profiles.test_satellite.duplicate(true)
	no_life.vegetation_catalog = "earth_manual_v1"
	check(Layers.create(no_life).forest.recipe.is_empty(), "airless override")
	var satellite: Dictionary = profiles.test_planet.duplicate(true)
	satellite.body_id = "garden_moon"
	satellite.radius_m *= 0.5
	var moon := Layers.create(satellite)
	check(moon.sample(Layers.Generator.direction(15, 40)).layers.forest.lower > 0, "vegetated moon")
	print("transect ", [inside, edge, open], " plants ", [stems, shrubs, herbs], " herbs in clearings ", glades)
	if failures == 0:
		print("PLANET_FOREST_PASS")
		quit(0)
