extends RefCounted
const Body = preload("body_generator.gd")
const SIDE := 16


static func level(body: Body) -> int:
	return clampi(roundi(log(body.radius_m() * 2 / 96.0) / log(2)), 0, 24)


# Within an active volume, reject roots over natural voids or player cuts.
static func supported(item: Dictionary, volume) -> bool:
	var root: Vector3 = item.point
	var probe: Dictionary = volume.probe(root - root.normalized() * 0.15)
	return probe.get("solid", false)


static func candidate(cell: Vector3i, lod: int, i: int, rng: RandomNumberGenerator) -> Vector3:
	var axis := cell.x >> 1
	var n := Vector3.ZERO
	n[axis] = 1.0 if cell.x % 2 == 0 else -1.0
	n[(axis + 1) % 3] = 2.0 * (cell.y + (i % SIDE + rng.randf_range(0.21, 0.79)) / SIDE) / (1 << lod) - 1
	n[(axis + 2) % 3] = 2.0 * (cell.z + (floori(float(i) / SIDE) + rng.randf_range(0.21, 0.79)) / SIDE) / (1 << lod) - 1
	# Apply the cube Jacobian once for each independent stratum.
	return n.normalized() if rng.randf() < 1.0 / pow(n.length(), 3) else Vector3.ZERO


static func page(body: Body, cell: Vector3i, canopy_only := false) -> Array:
	var lod := level(body)
	var owner := body.generate_cell(cell, lod)
	if owner.is_empty():
		return []
	var result := []
	var rng := RandomNumberGenerator.new()
	var vegetated := not body.forest.recipe.is_empty()
	for i in SIDE * SIDE:
		var occupied := Vector3.INF
		for layer in (2 if vegetated and not canopy_only else 1):
			var key: String = owner.cell_id + ("/flora3/" if vegetated else "/flora2/") + str(i)
			if layer == 1:
				key += "/lower"
			rng.seed = key.hash()
			var up := candidate(cell, lod, i, rng)
			if up == Vector3.ZERO:
				continue
			var d: Dictionary = body.sample(up).layers
			var h: Dictionary = d.habitat
			var f: Dictionary = d.forest
			var point: Vector3 = up * (body.radius_m() + d.terrain.elevation_m)
			var kind := ""
			var mode := "visual"
			var size := Vector3.ONE
			if layer == 1:
				if rng.randf() >= f.lower or point.distance_squared_to(occupied) < 0.81:
					continue
				kind = body.forest.lower(h, f, rng)
				size = body.forest.size(kind, f, rng)
			elif vegetated and rng.randf() < f.canopy:
				kind = body.forest.tree(h, f, rng)
				size = body.forest.size(kind, f, rng, true)
				mode = "trunk"
			elif not canopy_only and rng.randf() < h.stones:
				kind = "stone"
				var diameter := rng.randf_range(0.12, 0.95 + h.scree)
				size = Vector3.ONE * diameter
				if diameter >= 0.72:
					mode = "static"
				elif diameter >= 0.48 and h.scree > 0.16:
					mode = "loose"
			else:
				continue
			if layer == 1:
				tufts(result, body, cell, lod, key, point, occupied, f)
			occupied = point
			result.append({"id": key, "kind": kind, "mode": mode, "point": point,
				"size": size, "yaw": rng.randf_range(0, TAU), "biome": h.biome})
	return result


# Fold a crossing offset at the page edge, including cube corners. Dropping
# it instead leaves a sparse strip of grass on both sides of every boundary.
static func fold(point: Vector3, cell: Vector3i, lod: int) -> Vector3:
	if Body.address(point, lod) == cell:
		return point.normalized()
	var axis := cell.x >> 1
	var n := point / absf(point[axis])
	for k in [1, 2]:
		var coord: int = (axis + k) % 3
		var local := (n[coord] + 1) * 0.5 * (1 << lod) - cell[k]
		local = clampf(1 - absf(fposmod(local, 2) - 1), 1e-6, 1 - 1e-6)
		n[coord] = 2 * (cell[k] + local) / (1 << lod) - 1
	return n.normalized()


# A clump belongs to its anchor page. Recheck each offset against the terrain,
# including shores and protected areas. Offsets never mint objects on a neighbour.
static func tufts(result: Array, body: Body, cell: Vector3i, lod: int, key: String,
		anchor: Vector3, occupied: Vector3, stand: Dictionary) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = (key + "/grass").hash()
	var up := anchor.normalized()
	var east := up.cross(Vector3.UP if absf(up.y) < 0.95 else Vector3.RIGHT).normalized()
	var north := up.cross(east)
	var phase := rng.randf_range(0, TAU)
	var count := rng.randi_range(2, 4) + roundi(3 * stand.edge)
	for i in count:
		var angle := phase + i * 2.4
		var offset := (east * cos(angle) + north * sin(angle)) * rng.randf_range(0.45, 1.75)
		var direction := fold(anchor + offset, cell, lod)
		var d: Dictionary = body.sample(direction).layers
		var point: Vector3 = direction * (body.radius_m() + d.terrain.elevation_m)
		if point.distance_squared_to(occupied) < 0.49 or rng.randf() >= d.habitat.understory:
			continue
		var kind := body.forest.grass(d.habitat, d.forest, rng)
		result.append({"id": key + "/grass/" + str(i), "kind": kind, "mode": "visual",
			"point": point, "size": body.forest.size(kind, d.forest, rng),
			"yaw": rng.randf_range(0, TAU), "biome": d.habitat.biome})
