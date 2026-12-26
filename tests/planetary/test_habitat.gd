extends SceneTree
const Layers = preload("res://scripts/world/planetary/generation/surface_layers.gd")
const Plants = preload("res://scripts/world/planetary/generation/planting.gd")
var failures := 0


func check(ok: bool, what: String) -> void:
	if not ok:
		push_error(what)
		failures += 1


func _initialize() -> void:
	var profiles: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(Layers.PROFILES))
	for id in profiles:
		var body := Layers.create(profiles[id])
		var points := [Vector2(15, 40)]
		if id == "earth":
			points = [Vector2(62.4,94.7), Vector2(-3,-62), Vector2(23,10), Vector2(45.83,6.86), Vector2(0,-140)]
		for coords in points:
			var up := Layers.Generator.direction(coords.x, coords.y)
			var d: Dictionary = body.sample(up).layers
			var h: Dictionary = d.habitat
			var cell := Layers.Generator.address(up, Plants.level(body))
			var page := Plants.page(body, cell)
			var counts := {}
			var seen := {}
			for item in page:
				counts[item.kind] = counts.get(item.kind, 0) + 1
				check(not seen.has(item.id), "duplicate")
				seen[item.id] = true
				check(Layers.Generator.address(item.point, Plants.level(body)) == cell, "owner")
				check(absf(item.point.length() - body.radius_m() - body.terrain.height(item.point.normalized())) < 0.001, "root")
				if id in ["moon","test_satellite"] or coords.x == 23:
					check(item.kind == "stone", "barren")
			print(id, coords, " ", h.biome, " ", counts)
			if not h.weights.is_empty():
				var total := 0.0
				for weight in h.weights.values():
					total += weight
				check(is_equal_approx(total, 1.0), "weights")
			if id == "test_planet":
				check(counts.has("birch") and not counts.has("oak"), "test catalog")
			if coords.x == 62.4:
				check(h.biome == "taiga" and counts.has("spruce"), "Siberia")
				Plants.page(body, cell + Vector3i(0,1,0))
				check(page == Plants.page(body, cell), "order")
				var volume := preload("res://scripts/world/planetary/generation/planet_volume.gd").new(body)
				var tree: Dictionary = page.filter(func(v): return v.mode == "trunk")[0]
				check(volume.focus(tree.point) and Plants.supported(tree, volume), "solid root")
				check(not volume.dig(tree.point - tree.point.normalized() * 0.2).is_empty() and not Plants.supported(tree, volume), "excavated root")
				d.terrain.slope_deg = 52.0
				var cliff := preload("res://scripts/world/planetary/generation/habitat.gd").sample(profiles[id], up, d, {})
				check(cliff.trees == 0 and cliff.understory == 0, "cliff")
			if coords.x == -3:
				check(h.biome == "tropical" and counts.has("oak"), "tropics")
			if coords.x == 0:
				check(page.is_empty(), "ocean")
	if failures == 0:
		print("PLANET_HABITAT_PASS")
	quit(int(failures != 0))
