extends RefCounted
## Pure projection. All positions are local to a shore or the moving deck.
## Builder kits have no density/grade. These are explicitly experimental values.
const Rules = preload("res://scripts/runtime/networked_gameplay/planet_duo/build_rules.gd")
const Part = preload("res://scripts/construction/contracts/construction_part_record.gd")
const Bond = preload("res://scripts/construction/contracts/construction_bond_record.gd")
const Snapshot = preload("res://scripts/construction/contracts/construct_snapshot.gd")
const Composition = preload("res://scripts/simulation/matter/contracts/matter_composition.gd")
const Batch = preload("res://scripts/simulation/matter/contracts/matter_material_batch.gd")
const R2 = preload("res://scripts/research/fabric_bake0/fabric_physics_r2_compiler_v1.gd")
const R3 = preload("res://scripts/research/fabric_bake0/fabric_composition_r3_general_mechanics_v1.gd")
const PROFILE := "steel-frame-1pct-v1"
const DENSITY := 7850.0
const FILL := 0.01
const GRAVITY := 9.81
const LIMIT := 128


# Sum the non-overlapping Builder boxes for mass. For vertical stiffness,
# combine the parallel strips of a given storey in series with other heights.
static func section(plan: Dictionary) -> Dictionary:
	var boxes := Rules.boxes(plan, 0.0)
	var volume := 0.0
	var levels := []
	for box in boxes:
		volume += box.get_volume()
		for y in [box.position.y, box.end.y]:
			if not levels.has(y):
				levels.append(y)
	var area := 0.0
	if Rules.upright(plan):
		levels.sort()
		var compliance := 0.0
		for i in range(1, levels.size()):
			var mid: float = (levels[i-1] + levels[i]) * 0.5
			var strip := 0.0
			for box in boxes:
				if box.position.y <= mid and mid < box.end.y:
					strip += box.size.x * box.size.z
			if strip <= 0.0:
				return {}
			compliance += (levels[i] - levels[i-1]) / (FILL * strip)
		area = Rules.HEIGHT / compliance
	return {"kg": volume * FILL * DENSITY, "area": area}


# One vertically guided rigid roof per cell. A shared wall accumulates the
# reactions of its neighbouring roofs. This does not model rotation or bending.
static func _roof(id: int, supports: Array, pieces: Dictionary) -> Dictionary:
	var top := "part/roof-%d" % id
	var kg: float = pieces[id].kg
	var parts := [Part.create(top, "item/kit-%d" % id, "BEAM", "member", kg,
		[0.0, Rules.HEIGHT, 0.0], {"physics_r2_anchor": false})]
	var bonds := []
	var by_bond := {}
	for other in supports:
		var support := "part/base-%d" % other
		var name := "bond/upright-%d" % other
		var area: float = pieces[other].area
		kg += pieces[other].kg
		parts.append(Part.create(support, "item/kit-%d" % other, "BEAM", "anchor",
			pieces[other].kg, [0.0, 0.0, 0.0], {"physics_r2_anchor": true}))
		# R2 requires a positive capacity. No guard or failure API is called.
		bonds.append(Bond.create(name, support, top, "AXIAL_SPRING", area * 120.0e6,
			"INTACT", {"area_m2": area, "damping_ns_per_m": 0.0}))
		by_bond[name] = other
	var key := "roof-%d" % id
	var snapshot := Snapshot.create("construct/" + key, "item/root-" + key, 0,
		"OPERATIONAL", parts, bonds, {})
	var batch := Batch.create({"batch_id":"batch/" + key, "container_id":"container/" + key,
		"source_body_id":"body/planet", "source_operation_id":"operation/" + key,
		"total_mass_kg":kg, "bulk_volume_m3":kg / DENSITY, "temperature_k":293.15,
		"composition": Composition.create([{"material_id":"material/steel", "mass_fraction":1.0}])})
	var compiled := R2.compile_mechanical(snapshot, batch)
	if not compiled.success:
		return {"error": compiled.error_code}
	var model: Dictionary = compiled.details.model
	var solved := R3.solve_mechanical_static(model, top)
	if not solved.success:
		return {"error": solved.error_code}
	var force: float = pieces[id].kg * GRAVITY
	var displacement: float = solved.details.displacement_per_newton[top] * force
	var total := 0.0
	var reactions := {}
	for e in model.elements:
		var n: float = displacement * e.stiffness_n_per_m
		if not is_finite(n) or n <= 0.0:
			return {"error":"INVALID_REACTION"}
		reactions[by_bond[e.element_id]] = n
		total += n
	if absf(total - force) > 1e-6:
		return {"error":"UNBALANCED_ROOF"}
	return {"forces":reactions, "settlement_m":displacement}


static func failure(reason: String) -> Dictionary:
	return {"status":"error", "reason":reason}


static func evaluate(plans: Dictionary) -> Dictionary:
	if plans.size() > LIMIT:
		return failure("LIMIT")
	var ids := plans.keys()
	for id in ids:
		if not id is int or id <= 0 or not plans[id] is Dictionary or not Rules.valid(plans[id]):
			return failure("INVALID_PLAN")
	ids.sort()
	var edges := {}
	var occupied := {}
	var pieces := {}
	var kg := 0.0
	for id in ids:
		var p: Dictionary = plans[id]
		var at := Rules.anchor(p)
		var key := [p.deck, at, "edge" if Rules.upright(p) else p.piece]
		if occupied.has(key):
			return failure("OCCUPIED")
		occupied[key] = true
		if Rules.upright(p):
			edges[[p.deck, at]] = id
		var part := section(p)
		if part.is_empty() or not is_finite(part.kg) or part.kg <= 0.0:
			return failure("INVALID_GEOMETRY")
		kg += part.kg
		pieces[id] = part
		part.id = id
		part.load_n = part.kg * GRAVITY
		part.links = []
		part.settlement_m = 0.0
	for id in ids:
		var p: Dictionary = plans[id]
		if p.piece != "roof":
			continue
		var supports := []
		for normal in Rules.NORMALS:
			var key := [p.deck, p.cell + normal]
			if edges.has(key):
				supports.append(edges[key])
		if supports.is_empty():
			return failure("UNSUPPORTED_ROOF")
		var result := _roof(id, supports, pieces)
		if result.has("error"):
			return failure(result.error)
		pieces[id].settlement_m = result.settlement_m
		for other in supports:
			pieces[id].links.append(other)
			pieces[other].links.append(id)
			pieces[other].load_n += result.forces[other]
	var reaction := 0.0
	var rows := []
	for id in ids:
		var part: Dictionary = pieces[id]
		# Floor and upright bases bear directly on terrain or ferry. Count
		# the roof once, through its supports, when summing foundation loads.
		if plans[id].piece != "roof":
			reaction += part.load_n
		part.erase("area")
		rows.append(part)
	if absf(reaction - kg * GRAVITY) > 1e-5:
		return failure("UNBALANCED_BASE")
	return {"status":"ready", "profile":PROFILE, "mass_kg":kg,
		"reaction_n":reaction, "parts":rows}
