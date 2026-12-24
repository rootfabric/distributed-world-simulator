extends RefCounted
## Collect detached basalt in fans below steep, exposed sections only.
## Shapes use the same quarter-metre cells as broken supports.
const Fragments = preload("res://scripts/research/surface_cave/fragment_compiler.gd")
const Materials = preload("res://scripts/research/surface_cave/lab_material_catalog.gd")


static func populate(field, local_seed: int) -> void:
	var occupied := []
	for group in 13:
		var rng := RandomNumberGenerator.new()
		rng.seed = (local_seed * 65537 + group) ^ 0x54414C55
		var source := -18.0 + group * 3.0 + rng.randf_range(-0.8, 0.8)
		var col := roundi((source - field.ORIGIN.x) / field.STEP)
		var toe: float = field.front[col]
		var drop := _top(field, source, toe - 1.5) - _top(field, source, toe + 1.5)
		if drop < 2.4:
			continue
		for k in roundi(23 * field.scree_density):
			var x := source + rng.randfn(0.0, 1.15)
			var z := toe + rng.randf_range(1.6, 3.0) + pow(rng.randf(), 1.6) * 4.2
			var i := roundi((x - field.ORIGIN.x) / field.STEP)
			var j := roundi((z - field.ORIGIN.z) / field.STEP)
			if absf(x) > 21.0 or z > 12.0 or z - field.front[i] < 1.55 or field.incision[i + j * field.ROW] > 0.8:
				continue
			var size := rng.randi_range(2, 4) if k < 5 else rng.randi_range(1, 2)
			var radius := 0.18 * size
			var pos := Vector2(x, z)
			if _overlaps(occupied, pos, radius):
				continue
			var high := _top(field, x, z)
			var low := high
			for dir in [Vector2.LEFT, Vector2.RIGHT, Vector2.UP, Vector2.DOWN]:
				var h := _top(field, x + dir.x * radius, z + dir.y * radius)
				high = maxf(high, h)
				low = minf(low, h)
			if high - low > 0.62:
				continue
			var sites := []
			var width := rng.randi_range(maxi(1, size - 1), size)
			var levels := rng.randi_range(maxi(1, size - 2), size)
			for u in size:
				for v in width:
					for y in levels:
						sites.append(Vector3i(u, y, v))
			var piece := Fragments.compile_piece(field, sites, Materials.ROCK)
			var basis := Basis(Vector3.UP, rng.randf_range(-PI, PI))
			piece.pose = Transform3D(basis, Vector3(x, high + piece.center.y + 0.16, z))
			field.blocks["talus/%d/%d/%d" % [local_seed, group, k]] = piece
			field.initial_units += piece.units
			occupied.append(Vector3(x, z, radius))


static func _top(field, x: float, z: float) -> float:
	var i := roundi((x - field.ORIGIN.x) / field.STEP)
	var j := roundi((z - field.ORIGIN.z) / field.STEP)
	return field.tops[i + j * field.ROW]


static func _overlaps(occupied: Array, pos: Vector2, radius: float) -> bool:
	for p in occupied:
		if pos.distance_squared_to(Vector2(p.x, p.y)) < (p.z + radius) ** 2:
			return true
	return false
