extends RefCounted
## One equivalent Euler-Bernoulli beam per hanging component. Section DOFs
## are settlement and rotation. R3's axial compiler cannot encode rotations.
const Graph = preload("res://scripts/research/fabric_bake0/fabric_composition_r3_general_graph_v1.gd")
const R2 = preload("res://scripts/research/fabric_bake0/fabric_physics_r2_compiler_v1.gd")
const M = preload("res://scripts/research/surface_cave/lab_material_catalog.gd")
const MAX_STATIONS := 14
const PULSE_N := 26000.0


static func element(ei: float, length: float) -> Array:
	var l := length
	var k := ei / (l*l*l)
	return [
		[12*k, 6*l*k, -12*k, 6*l*k],
		[6*l*k, 4*l*l*k, -6*l*k, 2*l*l*k],
		[-12*k, -6*l*k, 12*k, -6*l*k],
		[6*l*k, 2*l*l*k, -6*l*k, 4*l*l*k]]


static func compile_span(field, sites: Dictionary, ties: Array, impact) -> Dictionary:
	var result := {"success": true, "failed": false, "risk": 0.0, "deflection": 0.0,
		"moment": 0.0, "damage": {}, "offset": {}, "energy": 0.0}
	if ties.is_empty() or sites.size() < 2:
		return result
	var lo: Vector3i = sites.keys()[0]
	var hi := lo
	for q in sites:
		lo = lo.min(q)
		hi = hi.max(q)
	var axis := 0 if hi.x - lo.x >= hi.z - lo.z else 2
	var width := hi[axis] - lo[axis] + 1
	if width < 2:
		return result
	var stride := ceili(float(width) / MAX_STATIONS)
	var n := ceili(float(width) / stride)
	var h: float = field.FINE
	var length := stride * h
	var matrix := Graph._zero_matrix(2*n)
	var load := Graph._zero_vector(2*n)
	var rows := []
	for i in n:
		rows.append({"sites": [], "depths": {}, "strength": INF, "damage": 0.0, "inertia": 0.0})
	var nearest := INF
	var strike := -1
	for q in sites:
		var i := floori(float(q[axis] - lo[axis]) / stride)
		var row: Dictionary = rows[i]
		row.sites.append(q)
		var column := Vector2i(q.x, q.z)
		row.depths[column] = row.depths.get(column, 0) + 1
		row.damage = maxf(row.damage, field.cracks.get(q, 0.0))
		row.strength = minf(row.strength, M.TYPES[sites[q]].cohesion_pa)
		load[2*i] += M.mass_kg(sites[q], field.packing.get(q, 1), field.CELL_VOLUME) * field.gravity
		if impact != null:
			var d := Vector3(q - impact).length_squared()
			if d < nearest:
				nearest = d
				strike = i
	if strike >= 0:
		load[2*strike] += PULSE_N
	for tie in ties:
		var i := floori(float(tie[0][axis] - lo[axis]) / stride)
		var k: float = h*h * sqrt(tie[1] * 100000.0) / 0.003
		matrix[2*i][2*i] += k
		matrix[2*i+1][2*i+1] += k*h*h/12.0
	for row in rows:
		# Sum parallel strips. A deep local rib stiffens only its own strip.
		var depth := 0.0
		for count in row.depths.values():
			var thick: float = count*h
			row.inertia += h * thick*thick*thick / (12.0*stride)
			depth = maxf(depth, thick)
		row.modulus = 2.0 * row.inertia / depth
		row.ei = row.inertia * row.strength * 450.0 * (1.0 - row.damage)
	var elements := []
	for i in n-1:
		var a: float = rows[i].ei
		var b: float = rows[i+1].ei
		var block := element(2*a*b/(a+b), length)
		elements.append(block)
		for j in 4:
			for k in 4:
				matrix[2*i+j][2*i+k] += block[j][k]
	var response := Graph.solve_dense(matrix, load)
	if not response.success:
		return {"success": false}
	var x: Array = response.details.x
	for i in n:
		var row: Dictionary = rows[i]
		var moment := 0.0
		for e in [i-1, i]:
			if e < 0 or e >= n-1:
				continue
			var m := 0.0
			for j in 4:
				m += elements[e][1 + 2*(i-e)][j] * x[2*e+j]
			moment = maxf(moment, absf(m))
		var capacity: float = row.strength * 6.0 * row.modulus * (1.0-row.damage)
		# R2 compares equivalent forces at a common lever arm.
		var guard := R2.evaluate_guard({"capacity_n": capacity/h}, moment/h, 0.8)
		if not guard.success:
			return {"success": false}
		var ratio := moment / capacity
		var damage: float = row.damage
		if ratio > 0.42:
			damage += 0.22 * ratio * ratio
		if strike == i:
			# Repeated blows also crush a local ligament in microgravity.
			damage += 0.08 * PULSE_N / (row.strength*h*h)
		result.failed = result.failed or guard.details.failure_proposal or damage >= 0.95
		result.moment = maxf(result.moment, moment)
		result.risk = maxf(result.risk, ratio)
		result.deflection = maxf(result.deflection, absf(x[2*i]))
		result.energy += 0.5 * load[2*i] * x[2*i]
		for q in row.sites:
			if damage > row.damage:
				result.damage[q] = minf(damage, 0.95)
			result.offset[q] = clampf(x[2*i], -0.035, 0.035)
	return result
