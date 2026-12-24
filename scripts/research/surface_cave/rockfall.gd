extends RefCounted
## A weathering pulse reduces the remaining load-bearing area on exposed
## joints. The strength test uses the actual quarter-metre contact faces.
const Support = preload("res://scripts/research/surface_cave/roof_compiler.gd")
const Fragments = preload("res://scripts/research/surface_cave/fragment_compiler.gd")
const M = preload("res://scripts/research/surface_cave/lab_material_catalog.gd")


static func apply(field, feet: Vector3) -> Dictionary:
	if field.gravity < 0.01 or field.exposure < 0.12:
		return {"error": "Нет нагрузки на скальные уступы"}
	var visited := {}
	var best := {}
	var peak := 0.0
	var damage: float = field.damage
	var remaining: float = lerpf(0.12, 0.012, damage) * (1.0 - 0.64 * field.joints)
	var shear: float = M.TYPES[M.ROCK].cohesion_pa * remaining
	# Search the visible cliff from the front. Consider only the ends of
	# hanging columns, never lift blocks out of supported bedrock.
	for i in range(29, 100):
		var start := roundi((field.front[i] - field.ORIGIN.z) / field.STEP)
		for j in range(start + 7, start - 8, -1):
			for y in range(42, 9, -1):
				var p := Vector3i(i, y, j)
				if field.value(p) >= 0 or field.value(p + Vector3i.DOWN) < 0:
					continue
				var q := p * 2
				while field.fine_value(q + Vector3i.DOWN) < 0:
					q.y -= 1
				if not field._inside(q, 4.0) or visited.has(q):
					continue
				var sites := _lip(field, q, visited)
				if sites.size() < 3:
					continue
				var faces := 0
				var safe := true
				for v in sites:
					if (field.ORIGIN + Vector3(v) * field.FINE).distance_to(feet) < 3.0:
						safe = false
						break
					for dir in Fragments.DIRS:
						if not sites.has(v + dir) and field.fine_value(v + dir) < 0:
							faces += 1
				if not safe or not faces:
					continue
				var mass := M.mass_kg(M.ROCK, sites.size(), field.CELL_VOLUME)
				var ratio: float = mass * field.gravity / (faces * shear * field.FINE * field.FINE)
				# Prefer the largest overloaded slab. The solver decides failure.
				var score := mass if ratio >= 1.0 else ratio
				if score > peak:
					peak = score
					best = {"sites": sites, "faces": faces, "mass": mass}
	if best.is_empty():
		return {"error": "Не найден свободный край. Попробуйте другой участок"}
	var response := Support.solve(best.mass, field.gravity, field.FINE, {shear: best.faces})
	if not response.success or not response.broken:
		return {"error": "Уступ устойчив при этой нагрузке"}
	var report := {"failed": best.sites, "compiled": response.compiled, "risk": response.risk,
		"mass_kg": best.mass, "energy": 0.0, "faces": best.faces}
	var tiles := {}
	var motion: Dictionary = field.resolve_motion(report, {}, false, feet, tiles, PackedVector3Array())
	field.revision += 1
	return {"changed": best.sites.size(), "rockfall": true, "revision": field.revision,
		"tiles": tiles.keys(), "mining": {"duration_s": 0.0}, "motion": motion,
		"materials": {}, "support": report}


static func _lip(field, start: Vector3i, visited: Dictionary) -> Dictionary:
	# Extend a connected slab laterally only over a real air gap. All
	# columns terminate at the same fracture plane above the soffit.
	var sites := {}
	var queue := [start]
	var seen := {start: true}
	var cursor := 0
	while cursor < queue.size():
		var p: Vector3i = queue[cursor]
		cursor += 1
		if field.fine_value(p + Vector3i.DOWN) < 0 or field.fine_value(p + 2 * Vector3i.DOWN) < 0:
			continue
		if field.fine_value(p) >= 0 or field.placed.has(p) or field.material_at(p) != M.ROCK:
			continue
		visited[p] = true
		for h in 4:
			var v: Vector3i = p + Vector3i.UP * h
			if field.fine_value(v) >= 0 or field.placed.has(v) or field.material_at(v) != M.ROCK:
				break
			sites[v] = M.ROCK
		for dir in Support.SIDES:
			var q: Vector3i = p + dir
			if not seen.has(q) and absi(start.x-q.x) <= 3 and absi(start.z-q.z) <= 2:
				queue.append(q)
				seen[q] = true
	return sites
