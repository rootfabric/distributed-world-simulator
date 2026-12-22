extends RefCounted
## Event-driven shear reduction plus a beam along the major span.
const Flex = preload("res://scripts/world/earth/hill/flexure.gd")
var impact = null
const M = preload("res://scripts/research/surface_cave/material_catalog.gd")
const R2 = preload("res://scripts/research/fabric_bake0/fabric_physics_r2_compiler_v1.gd")
const R3 = preload("res://scripts/research/fabric_bake0/fabric_composition_r3_general_mechanics_v1.gd")
const SIDES := [Vector3i.LEFT, Vector3i.RIGHT, Vector3i.BACK, Vector3i.FORWARD]
const MAX_SITES := 768
const SLIP_M := 0.003
var field
var spans := {}
var seen := {}
var local_columns := {}
var report := {"sections": 0, "links": 0, "broken_links": 0, "compiled": 0, "risk": 0.0,
	"deflection": 0.0, "moment": 0.0, "damage": {}, "offset": {}, "energy": 0.0,
	"peak_damage": 0.0, "failed": {}, "mass_kg": 0.0, "deferred": false}


func compile_edit(source, openings: Dictionary, strike = null) -> Dictionary:
	field = source
	impact = strike
	if not _scan(openings):
		# Large spans use a local punch-through check. The surrounding
		# intact section resists through its actual remaining side faces.
		var local = get_script().new()
		local.field = source
		local.impact = impact
		local.spans = spans
		for q in openings:
			local.local_columns[Vector2i(q.x, q.z)] = true
		local.report.reduced = true
		if not local._scan(openings):
			local.report.deferred = true
		return local.report
	return report


func _scan(openings: Dictionary) -> bool:
	# Removing the foot or the last side tie can release an entire section.
	for q in openings:
		for dir in [Vector3i.UP, Vector3i.LEFT, Vector3i.RIGHT, Vector3i.BACK, Vector3i.FORWARD, Vector3i.DOWN]:
			var p: Vector3i = q + dir
			if not local_columns.is_empty() and not local_columns.has(Vector2i(p.x, p.z)):
				continue
			if seen.has(p) or field.fine_value(p) >= 0:
				continue
			var run := _span(p)
			if not run.grounded and not _section(run):
				return false
	return true


func _span(q: Vector3i) -> Dictionary:
	if spans.has(q):
		return spans[q]
	var lo := q
	var hi := q
	while lo.y > 4 and field.fine_value(lo + Vector3i.DOWN) < 0:
		lo.y -= 1
	while hi.y <= field.MAX_Y and field.fine_value(hi + Vector3i.UP) < 0:
		hi.y += 1
	var run := {"base": lo, "top": hi, "grounded": lo.y == 4}
	for y in range(lo.y, hi.y + 1):
		spans[Vector3i(q.x, y, q.z)] = run
	return run


func _strength(q: Vector3i, id: String) -> float:
	var strength: float = M.TYPES[id].cohesion_pa
	if field.packing.has(q):
		return strength * 4.0
	if field.placed.has(q):
		return 0.0 if M.TYPES[id].get("loose", false) else strength * 0.55
	return strength


func _section(first: Dictionary) -> bool:
	var queue := [first]
	var queued := {first.base: true}
	var sites := {}
	var contacts := {}
	var faces := []
	var ties := []
	var mass := 0.0
	var cursor := 0
	while cursor < queue.size():
		var run: Dictionary = queue[cursor]
		cursor += 1
		var q: Vector3i = run.base
		# Outside the compiled envelope the intact field remains authoritative.
		# Do not cut a large body just because a search reached its budget.
		if run.top.y > field.MAX_Y or not field._inside(q, 1.0):
			return false
		if local_columns.is_empty() and sites.size() + run.top.y - q.y + 1 > MAX_SITES:
			return false
		for y in range(q.y, run.top.y + 1):
			q.y = y
			if seen.has(q):
				continue
			seen[q] = true
			sites[q] = true
			for side in SIDES:
				var p: Vector3i = q + side
				if seen.has(p) or field.fine_value(p) >= 0:
					continue
				var other := _span(p)
				var outside := not local_columns.is_empty() and not local_columns.has(Vector2i(p.x, p.z))
				if not other.grounded and not outside:
					if not queued.has(other.base):
						queue.append(other)
						queued[other.base] = true
					continue
				faces.append([q, p])
	# Defer geology until the topology fits the chosen reduction.
	if impact != null and not sites.has(impact):
		return true
	for q in sites:
		var id: String = field.material_at(q)
		sites[q] = id
		mass += M.mass_kg(id, field.packing.get(q, 1), field.CELL_VOLUME)
	for face in faces:
		var shear := minf(_strength(face[0], sites[face[0]]), _strength(face[1], field.material_at(face[1])))
		if shear > 0:
			ties.append([face[0], shear])
			contacts[shear] = contacts.get(shear, 0) + 1
	report.sections += 1
	var response := solve(mass, field.gravity, field.FINE, contacts)
	if not response.success:
		return false
	report.links += contacts.size()
	report.compiled += response.compiled
	report.risk = maxf(report.risk, response.risk)
	var hit = impact if sites.has(impact) else null
	# A failed shear class can no longer restrain rotation.
	if not response.broken and not response.lost.is_empty():
		ties = ties.filter(func(tie): return not response.lost.has(tie[1]))
	var beam := Flex.compile_span(field, sites, ties, hit)
	if not beam.success:
		return false
	report.moment = maxf(report.moment, beam.moment)
	report.deflection = maxf(report.deflection, beam.deflection)
	report.risk = maxf(report.risk, beam.risk)
	for d in beam.damage.values():
		report.peak_damage = maxf(report.peak_damage, d)
	if response.broken or beam.failed or ties.is_empty():
		report.energy += beam.energy / pow(maxf(1.0, maxf(response.risk, beam.risk)), 2)
		report.broken_links += contacts.size()
		report.failed.merge(sites)
		report.mass_kg += mass
	else:
		report.damage.merge(beam.damage)
		report.offset.merge(beam.offset)
	return true


# Equal-strength faces are interchangeable for this single vertical DOF.
# Recompile after each failed link class to redistribute the remaining load.
static func solve(mass: float, gravity: float, step: float, contacts: Dictionary) -> Dictionary:
	var result := {"success": true, "broken": false, "risk": 0.0, "compiled": 0, "lost": {}}
	if gravity == 0 and contacts.is_empty():
		return result
	var model := {"nodes": [{"node_id": "roof", "anchored": false, "mass_kg": mass,
		"local_position_m": [0.0, 0.0, 0.0]}], "elements": []}
	var strengths := contacts.keys()
	strengths.sort()
	for shear in strengths:
		var area: float = contacts[shear] * step * step
		var name := "tie-%d" % model.elements.size()
		model.nodes.append({"node_id": name, "anchored": true, "mass_kg": mass,
			"local_position_m": [0.0, -step, 0.0]})
		model.elements.append({"shear": shear, "element_id": name, "active": true, "node_a": "roof",
			"node_b": name, "capacity_n": area * shear, "damping_ns_per_m": 0.0,
			"stiffness_n_per_m": area * sqrt(shear * 100000.0) / SLIP_M})
	var active := strengths.size()
	while active > 0:
		var compiled := R3.compile_mechanics(model, {"coupler_node_id": "roof"})
		if not compiled.success:
			return {"success": false}
		result.compiled += 1
		var response := R3.solve_mechanical_static(model, "roof")
		if not response.success:
			return {"success": false}
		var displacement: float = response.details.displacement_per_newton.roof * compiled.details.mobile_masses_kg[0] * gravity
		var previous := active
		for link in model.elements:
			if not link.active:
				continue
			var reaction: float = displacement * link.stiffness_n_per_m
			var guard := R2.evaluate_guard(link, reaction, 0.8)
			if not guard.success:
				return {"success": false}
			result.risk = maxf(result.risk, reaction / link.capacity_n)
			if guard.details.failure_proposal:
				result.lost[link.shear] = true
				link.active = false
				active -= 1
		if previous == active:
			return result
	result.broken = true
	return result
