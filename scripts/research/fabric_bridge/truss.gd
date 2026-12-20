extends RefCounted
## Small-displacement, pin-jointed XY truss. Positive axial force means tension.
const R2 = preload("res://scripts/research/fabric_bake0/fabric_physics_r2_compiler_v1.gd")
const Linear = preload("res://scripts/research/fabric_bake0/fabric_composition_r3_general_graph_v1.gd")
const U = preload("res://scripts/research/fabric_bake0/fabric_bake_contract_utils_v1.gd")
const MAX_DOF := 128
const Band = preload("res://scripts/research/fabric_bridge/band.gd")
var band

var source := ""
var nodes := {}
var members := []
var free := []
var mass := []
var k := []
var basis := {}
var gravity := 0.0


static func compile(snapshot: Dictionary, batch: Dictionary, g: float, narrow := false) -> Dictionary:
	if not is_finite(g) or g < 0.0 or snapshot.get("parts", []).size() > 10000 or snapshot.get("bonds", []).size() > 30000:
		return U.failure("TRUSS_INPUT_LIMIT")
	var compiled := R2.compile_mechanical(snapshot, batch)
	if not compiled.success:
		return compiled
	var truss = new()
	var assembled: Dictionary = truss._assemble(snapshot, compiled.details.model, g, narrow)
	if not assembled.success:
		return assembled
	truss.source = snapshot.checksum
	return U.success({"truss": truss})


func _assemble(snapshot: Dictionary, model: Dictionary, g: float, narrow: bool) -> Dictionary:
	gravity = g
	var ordered: Array = snapshot.parts.duplicate()
	ordered.sort_custom(func(a, b):
		if a.local_position_m[0] == b.local_position_m[0]:
			return a.part_id < b.part_id
		return a.local_position_m[0] < b.local_position_m[0])
	for part in ordered:
		var id: String = part.part_id
		var xyz: Array = part.local_position_m
		var support: String = part.metadata.get("support", "FREE")
		if xyz[2] != 0.0 or support not in ["PIN", "ROLLER", "FREE"] or part.mass_kg <= 0:
			return U.failure("TRUSS_BOUNDARY")
		var index := [-1, -1]
		for axis in 2:
			if support == "PIN" or (support == "ROLLER" and axis == 1):
				continue
			index[axis] = free.size()
			free.append([id, axis])
			mass.append(float(part.mass_kg))
		nodes[id] = {"p": Vector2(xyz[0], xyz[1]), "dof": index, "kg": part.mass_kg}
	if free.is_empty():
		return U.failure("TRUSS_DOF_LIMIT")
	if narrow or free.size() > MAX_DOF:
		band = Band.new(free.size())
	else:
		k = Linear._zero_matrix(free.size())
	for element in model.elements:
		if not element.active:
			continue
		var a: Dictionary = nodes[element.node_a]
		var b: Dictionary = nodes[element.node_b]
		var n: Vector2 = (b.p - a.p).normalized()
		var dofs: Array = a.dof + b.dof
		var projection := [-n.x, -n.y, n.x, n.y]
		for i in 4:
			if dofs[i] < 0:
				continue
			for j in 4:
				if dofs[j] >= 0:
					var term: float = element.stiffness_n_per_m * projection[i] * projection[j]
					if band == null:
						k[dofs[i]][dofs[j]] += term
					elif not band.add(dofs[i], dofs[j], term):
						return U.failure("TRUSS_BAND_WIDTH")
		members.append({"e": element, "axis": n})
	# An unrestrained mechanism is an error, never a physical break event.
	if band != null:
		return U.success({}) if band.factor() else U.failure("TRUSS_UNSTABLE")
	var probe := Linear.solve_dense(k, Linear._zero_vector(free.size()))
	if not probe.success or probe.details.pivot_condition_estimate > 1.0e10:
		return U.failure("TRUSS_UNSTABLE")
	return U.success({})


func _loads(applied: Dictionary) -> Dictionary:
	var forces := {}
	var rhs := Linear._zero_vector(free.size())
	for id in nodes:
		var f := Vector2(0.0, -nodes[id].kg * gravity)
		forces[id] = f
	for id in applied:
		if not nodes.has(id) or not applied[id] is Vector2 or not applied[id].is_finite():
			return U.failure("TRUSS_LOAD")
		forces[id] += applied[id]
	for i in free.size():
		rhs[i] = forces[free[i][0]][free[i][1]]
	return U.success({"forces": forces, "rhs": rhs})


# Exact static influence vectors. Coordinates are dead weight and vertical
# deck loads. No time-dependent or non-linear response is inferred from them.
func bake(deck: Array) -> Dictionary:
	if band != null:
		return U.failure("TRUSS_FULL_ONLY")
	var next := {}
	if deck.is_empty() or deck.size() >= free.size():
		return U.failure("TRUSS_BASIS_SIZE")
	var dead := _loads({}).details.rhs as Array
	var solution := Linear.solve_dense(k, dead)
	if not solution.success:
		return solution
	next["dead"] = solution.details.x
	for id in deck:
		if not nodes.has(id) or next.has(id):
			return U.failure("TRUSS_BASIS_NODE")
		var rhs := Linear._zero_vector(free.size())
		var y: int = nodes[id].dof[1]
		if y >= 0:
			rhs[y] = 1.0
		solution = Linear.solve_dense(k, rhs)
		if not solution.success:
			return solution
		next[id] = solution.details.x
	basis = next
	return U.success({"basis_size": basis.size(), "free_dof": free.size()})


func evaluate(checksum: String, applied: Dictionary, reduced := true) -> Dictionary:
	if checksum != source:
		return U.failure("TRUSS_STALE")
	var loads := _loads(applied)
	if not loads.success:
		return loads
	if reduced and not basis.is_empty():
		var x: Array = basis.dead.duplicate()
		var eligible := true
		for id in applied:
			if not basis.has(id) or applied[id].x != 0.0:
				eligible = false
				break
			for i in x.size():
				x[i] += basis[id][i] * applied[id].y
		if eligible:
			var trial := _recover(x, loads.details.forces, "BAKE")
			if trial.success and trial.details.utilization < 0.85:
				return trial
	var full: Dictionary = band.solve(loads.details.rhs) if band != null else Linear.solve_dense(k, loads.details.rhs)
	if not full.success:
		return full
	return _recover(full.details.x, loads.details.forces, "FULL")


func _recover(x: Array, applied: Dictionary, mode: String) -> Dictionary:
	var u := {}
	var reactions := {}
	var scale := 1.0
	for id in nodes:
		var d: Array = nodes[id].dof
		u[id] = Vector2(x[d[0]] if d[0] >= 0 else 0.0, x[d[1]] if d[1] >= 0 else 0.0)
		reactions[id] = -applied[id]
		scale += applied[id].length()
	var axial := {}
	var energy := 0.0
	var peak := 0.0
	var critical := ""
	for bar in members:
		var e: Dictionary = bar.e
		var elongation: float = (u[e.node_b] - u[e.node_a]).dot(bar.axis)
		var force: float = e.stiffness_n_per_m * elongation
		if not is_finite(force):
			return U.failure("TRUSS_NONFINITE")
		axial[e.element_id] = force
		energy += 0.5 * force * elongation
		reactions[e.node_a] -= force * bar.axis
		reactions[e.node_b] += force * bar.axis
		var utilization: float = absf(force) / e.capacity_n
		if utilization > peak:
			peak = utilization
			critical = e.element_id
	for d in free:
		if not reactions[d[0]].is_finite() or absf(reactions[d[0]][d[1]]) > 1.0e-7 * scale:
			return U.failure("TRUSS_RESIDUAL")
	return U.success({"mode": mode, "source": source, "u": u, "axial": axial,
		"reactions": reactions, "energy": energy, "utilization": peak, "critical": critical,
		"proposal": critical if peak > 1.0 else ""})


# Implicit midpoint on the linear system M a + c M v + K u = f.
# The force argument is evaluated at mid-step. No fracture inside this step.
func advance(checksum: String, state: Dictionary, applied: Dictionary, dt: float, c: float) -> Dictionary:
	if band != null:
		return U.failure("TRUSS_STATIC_ONLY")
	if checksum != source:
		return U.failure("TRUSS_STALE")
	if not is_finite(dt) or dt <= 0.0 or dt > 0.1 or not is_finite(c) or c < 0:
		return U.failure("TRUSS_STEP")
	var loads := _loads(applied)
	if not loads.success:
		return loads
	var n := free.size()
	var u: Array = state.get("u", [])
	var v: Array = state.get("v", [])
	if u.size() != n or v.size() != n or state.get("source") != source:
		return U.failure("TRUSS_STATE")
	var lhs := Linear._zero_matrix(n)
	var rhs := Linear._zero_vector(n)
	for i in n:
		if not U.is_finite_number(u[i]) or not U.is_finite_number(v[i]):
			return U.failure("TRUSS_STATE")
	for i in n:
		rhs[i] = mass[i] * v[i] + dt * loads.details.rhs[i] / 2.0
		for j in n:
			lhs[i][j] = dt * dt * k[i][j] / 4.0
			rhs[i] -= dt * k[i][j] * u[j] / 2.0
		lhs[i][i] += mass[i] * (1.0 + c * dt / 2.0)
	var middle := Linear.solve_dense(lhs, rhs)
	if not middle.success:
		return middle
	var next_u := []
	var next_v := []
	var work := 0.0
	var loss := 0.0
	for i in n:
		var speed: float = middle.details.x[i]
		next_u.append(u[i] + dt * speed)
		next_v.append(2.0 * speed - v[i])
		work += dt * speed * loads.details.rhs[i]
		loss += dt * c * mass[i] * speed * speed
		if not is_finite(next_u[i]) or not is_finite(next_v[i]):
			return U.failure("TRUSS_NONFINITE")
	var energy := 0.0
	for i in n:
		energy += 0.5 * mass[i] * next_v[i] * next_v[i]
		for j in n:
			energy += 0.5 * next_u[i] * k[i][j] * next_u[j]
	if not is_finite(energy) or not is_finite(work) or not is_finite(loss):
		return U.failure("TRUSS_NONFINITE")
	return U.success({"u": next_u, "v": next_v, "source": source,
		"energy": energy, "work": work, "loss": loss})
