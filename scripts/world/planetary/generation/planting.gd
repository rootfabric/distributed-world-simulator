extends RefCounted
const Body = preload("body_generator.gd")
const SIDE := 16
# A profile selects a recipe set. Species keys also name the existing unit meshes.
const FORESTS := {
	"earth_manual_v1": {"taiga": {"spruce": 5, "pine": 3, "birch": 1},
		"temperate": {"oak": 4, "birch": 3, "pine": 2}, "tropical": {"oak": 1}},
	"test_manual": {"taiga": {"pine": 1}, "temperate": {"birch": 1}, "tropical": {"birch": 1}}
}


static func level(body: Body) -> int:
	return clampi(roundi(log(body.radius_m() * 2 / 96.0) / log(2)), 0, 24)


static func species(h: Dictionary, recipes: Dictionary, rng: RandomNumberGenerator) -> String:
	var pick: float = rng.randf() * (h.weights.taiga + h.weights.temperate + h.weights.tropical)
	for zone in ["taiga", "temperate", "tropical"]:
		pick -= h.weights[zone]
		if pick < 0:
			var pool: Dictionary = recipes[zone]
			var total := 0
			for weight in pool.values():
				total += weight
			var ticket := rng.randi_range(0, total - 1)
			for kind in pool:
				ticket -= pool[kind]
				if ticket < 0:
					return kind
	return ""


# Within an active volume, reject roots over natural voids or player cuts.
static func supported(item: Dictionary, volume) -> bool:
	var root: Vector3 = item.point
	var probe: Dictionary = volume.probe(root - root.normalized() * 0.15)
	return probe.get("solid", false)


static func page(body: Body, cell: Vector3i) -> Array:
	var lod := level(body)
	var owner := body.generate_cell(cell, lod)
	if owner.is_empty():
		return []
	var result := []
	var rng := RandomNumberGenerator.new()
	var noise := FastNoiseLite.new()
	noise.frequency = 0.035
	var axis := cell.x >> 1
	for i in SIDE * SIDE:
		var key: String = owner.cell_id + "/flora1/" + str(i)
		rng.seed = key.hash()
		var n := Vector3.ZERO
		n[axis] = 1.0 if cell.x % 2 == 0 else -1.0
		n[(axis + 1) % 3] = 2.0 * (cell.y + (i % SIDE + rng.randf_range(0.21, 0.79)) / SIDE) / (1 << lod) - 1
		n[(axis + 2) % 3] = 2.0 * (cell.z + (floori(float(i) / SIDE) + rng.randf_range(0.21, 0.79)) / SIDE) / (1 << lod) - 1
		var up := n.normalized()
		var d: Dictionary = body.sample(up).layers
		var h: Dictionary = d.habitat
		var point: Vector3 = up * (body.radius_m() + d.terrain.elevation_m)
		var grove := smoothstep(-0.58, 0.18, noise.get_noise_3dv(point))
		# Cube projection area correction near edges and corners.
		var density := 1.0 / pow(n.length(), 3)
		var kind := ""
		var mode := "visual"
		var size := Vector3.ONE
		var recipes: Dictionary = FORESTS.get(d.cover.catalog, {})
		if not recipes.is_empty() and rng.randf() < h.trees * grove * density:
			kind = species(h, recipes, rng)
			var height := rng.randf_range(6, 13)
			var width := height * (0.38 if kind in ["spruce", "pine"] else 0.52)
			size = Vector3(width, height, width)
			mode = "trunk"
		elif rng.randf() < h.stones * density:
			kind = "stone"
			var diameter := rng.randf_range(0.12, 0.95 + h.scree)
			size = Vector3.ONE * diameter
			if diameter >= 0.72:
				mode = "static"
			elif diameter >= 0.48 and h.scree > 0.16:
				mode = "loose"
		elif not recipes.is_empty() and rng.randf() < h.understory * density:
			if rng.randf() < 0.22 * grove:
				kind = "hazel" if h.trees > 0.35 else "rose"
				size *= rng.randf_range(0.78, 1.85)
			else:
				kind = "woodland" if h.trees * grove > 0.35 else ("prairie" if h.weights.steppe > 0.45 else "meadow")
				size *= rng.randf_range(0.38, 0.67)
		if not kind.is_empty():
			result.append({"id": key, "kind": kind, "mode": mode, "point": point,
				"size": size, "yaw": rng.randf_range(0, TAU), "biome": h.biome})
	return result
