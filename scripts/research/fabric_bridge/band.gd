extends RefCounted
## Lower band of a symmetric positive definite stiffness matrix. LDLᵀ in place.
## Node ordering is chosen by the caller. Refuse wide fill or a weak pivot.
const U = preload("res://scripts/research/fabric_bake0/fabric_bake_contract_utils_v1.gd")
const WIDTH := 16
var rows := []
var ready := false


func _init(n: int) -> void:
	for i in n:
		var row := PackedFloat64Array()
		row.resize(WIDTH)
		rows.append(row)


func add(i: int, j: int, value: float) -> bool:
	if ready or absi(i - j) >= WIDTH:
		return false
	if i >= j:
		rows[i][i-j] += value
	return true


func factor() -> bool:
	if ready:
		return true
	var scale := 0.0
	for row in rows:
		scale = maxf(scale, row[0])
	for i in rows.size():
		var first := maxi(0, i - WIDTH + 1)
		for j in range(first, i + 1):
			var entry: float = rows[i][i-j]
			for p in range(first, j):
				entry -= rows[i][i-p] * rows[p][0] * rows[j][j-p]
			if not is_finite(entry):
				return false
			if j < i:
				rows[i][i-j] = entry / rows[j][0]
			elif entry <= 1.0e-11 * scale:
				return false
			else:
				rows[i][0] = entry
	ready = true
	return true


func solve(rhs: Array) -> Dictionary:
	if not ready or rhs.size() != rows.size():
		return U.failure("TRUSS_BAND_STATE")
	var x := rhs.duplicate()
	for i in rows.size():
		for j in range(maxi(0, i - WIDTH + 1), i):
			x[i] -= rows[i][i-j] * x[j]
	for i in range(rows.size() - 1, -1, -1):
		x[i] /= rows[i][0]
		for j in range(i + 1, mini(rows.size(), i + WIDTH)):
			x[i] -= rows[j][j-i] * x[j]
		if not is_finite(x[i]):
			return U.failure("TRUSS_NONFINITE")
	return U.success({"x": x})
