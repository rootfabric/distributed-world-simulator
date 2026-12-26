extends RefCounted
## Cave geometry stays in a tangent frame. Never insert these pages into a save.
const Planner = preload("../caves/cave_biome_selector.gd")
const Generator = preload("body_generator.gd")


static func plan(p: Dictionary, _up: Vector3, inputs: Dictionary, cell: Dictionary) -> Dictionary:
	var s: Dictionary = inputs.site
	var result := {"probability": s.p_cave, "instances": []}
	if cell.level != int(p.cave_level) or s.p_cave <= 0:
		return result
	var rng := RandomNumberGenerator.new()
	rng.seed = Planner.seed_from_parts([cell.id, Planner.CAVE_GEN_VERSION])
	if rng.randf() >= s.p_cave:
		return result
	var total := 0.0
	for kind in Planner.Catalog.IDS:
		total += maxf(0.0, s.weights.get(kind, 0.0))
	var roll := rng.randf() * total
	for kind in Planner.Catalog.IDS:
		roll -= maxf(0.0, s.weights.get(kind, 0.0))
		if roll >= 0.0:
			continue
		var spec: Dictionary = Planner.Catalog.get_type(kind)
		var quality := clampf(s.p_cave / 0.36, 0.3, 1.0)
		var desc := {"type": kind, "seed": rng.randi() % 100000000,
			"length": rng.randf_range(spec.len_min, lerpf(spec.len_min, spec.len_max, quality)),
			"size": rng.randf_range(spec.size_min, lerpf(spec.size_min, spec.size_max, quality)),
			"branching": clampf(spec.branch_def + rng.randf_range(-0.18, 0.18), 0.05, 1.0),
			"heading": rng.randf_range(-PI, PI), "origin_x": 0, "origin_z": 0,
			"gen_v": Planner.CAVE_GEN_VERSION}
		result.instances.append({"id": cell.id + "/0", "type": kind,
			"wire": Planner.descriptor_to_wire(desc)})
		break
	return result


## Local preview only. Recompute the plan at the canonical address, never trust external stamps.
static func preview(generator: Generator, cell: Vector3i, level: int) -> Dictionary:
	var region := generator.generate_cell(cell, level)
	if region.is_empty() or not region.layers.has("caves") or region.layers.caves.instances.is_empty():
		return {}
	var instance: Dictionary = region.layers.caves.instances[0]
	var params := Planner.descriptor_from_wire(instance.wire)
	var up: Vector3 = region.up
	var east := up.cross(Vector3.UP if absf(up.y) < 0.95 else Vector3.RIGHT).normalized()
	var frame := Basis(east, up, east.cross(up))
	var radius := generator.radius_m()
	var origin: Vector3 = up * (radius + region.layers.site.elevation_m)
	var heights := {}
	params.height_fn = func(x: float, z: float) -> float:
		var key := Vector2(x, z)
		if not heights.has(key):
			var ray := (origin + frame * Vector3(x, 0, z)).normalized()
			var height: float = generator.sample(ray).layers.site.elevation_m
			heights[key] = (radius + height) * ray.dot(up) - origin.length()
		return heights[key]
	var geometry := Planner.CaveGen.new().generate(params)
	return {"id": instance.id, "body_from_local": Transform3D(frame, origin), "geometry": geometry}
