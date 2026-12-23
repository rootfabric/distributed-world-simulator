extends RefCounted
## Plastic settlement of short, supported columns. The ram has a finite
## stroke and work budget. A second pass cannot repack the same material.
const M = preload("res://scripts/research/surface_cave/material_catalog.gd")
const PRESSURE_PA := 800000.0
const BUDGET_J := 240000.0


static func apply(field, hit: Vector3, feet: Vector3, pressure := PRESSURE_PA) -> Dictionary:
	if not hit.is_finite() or not feet.is_finite() or not is_finite(pressure) or pressure <= 0.0 			or (feet + Vector3.UP * 1.55).distance_to(hit) > field.REACH + field.REACH_EPS:
		return {"error": "Проверьте расстояние и давление"}
	var center := Vector3i(((hit - field.ORIGIN) / field.FINE).round())
	var tiles := {}
	var work := 0.0
	var removed := {}
	var units := {}
	var volume: float = field.CELL_VOLUME
	for z in range(-3, 4):
		for x in range(-3, 4):
			if x*x + z*z > 10 or work + pressure * volume > BUDGET_J:
				continue
			var q := center + Vector3i(x, 2, z)
			if not field._inside(q, 0.5) or q.y > field.MAX_Y or q.y < field.MIN_Y + 1:
				continue
			var pos: Vector3 = field.ORIGIN + Vector3(q) * field.FINE
			if Vector2(pos.x - field.SPAWN.x, pos.z - field.SPAWN.z).length() < 1.25:
				continue
			while q.y >= center.y - 2 and field.fine_value(q) >= 0:
				q.y -= 1
			if q.y < center.y - 2 or field.fine_value(q + Vector3i.UP) < 0:
				continue
			var id: String = field.material_at(q)
			if not M.TYPES[id].has("yield_pa") or pressure < M.TYPES[id].yield_pa:
				continue
			# One stroke closes one pore volume. Three soil/coal layers
			# become two, two snow layers become one. No fractional debits.
			var depth := 2 if id == M.SNOW else 3
			var supported := true
			for d in depth + 1:
				var site := q + Vector3i.DOWN * d
				if field.fine_value(site) >= 0 or (d < depth and
						(field.packing.has(site) or field.material_at(site) != id)):
					supported = false
					break
			if not supported:
				continue
			for d in depth:
				var site := q + Vector3i.DOWN * d
				field.cracks.erase(site)
				field.flex.erase(site)
				if d == 0:
					field.changes[site] = field.FINE * 0.5
					field.placed.erase(site)
					removed[site] = true
				else:
					field.changes[site] = -field.FINE * 0.5
					field.placed[site] = id
					field.packing[site] = 2 if d == 1 else 1
				field._mark(site, tiles)
			work += pressure * volume
			units[id] = units.get(id, 0) + depth
	if removed.is_empty():
		return {"error": "Нужен рыхлый слой с опорой. Попробуйте землю или снег"}
	field.revision += 1
	var motion: Dictionary = field.Avalanche.new().settle(field, removed, false, feet, tiles, PackedVector3Array())
	return {"changed": removed.size(), "revision": field.revision, "tiles": tiles.keys(),
		"compaction": {"volume_loss_m3": removed.size() * volume, "mass_kg": M.total_kg(units, volume),
			"pressure_pa": pressure, "work_j": work},
		"mining": {"duration_s": work / 300000.0, "hardness_pa": pressure},
		"materials": {}, "motion": motion, "support": {}}
