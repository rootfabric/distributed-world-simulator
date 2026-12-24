extends RefCounted
## Local cave experiment only. Never load objects or touch the product save.
const Materials = preload("res://scripts/research/surface_cave/lab_material_catalog.gd")
const FORMAT := "earth-cave-fragments-v4"
const SUPPORT := "earth-cave-support-v3"
const PREVIOUS := "earth-cave-materials-v2"
const LEGACY := "earth-cave-quarter-v1"
const MAX_BYTES := 64 * 1024 * 1024


static func read(path: String, seed_id: int, initial_units := 0) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() < 8 or file.get_length() > MAX_BYTES:
		return {}
	if file.get_32() != file.get_length() - 4:
		return {}
	file.seek(0)
	var state = file.get_var(false)
	if not state is Dictionary or state.get("format") not in [FORMAT, SUPPORT, PREVIOUS, LEGACY] or state.get("seed") != seed_id:
		return {}
	if not state.get("changes") is Dictionary or not state.get("stock") is int or not state.get("revision") is int:
		return {}
	if state.stock < 0 or state.stock > state.changes.size() + initial_units or state.revision < 0:
		return {}
	for q in state.changes:
		var d = state.changes[q]
		if not q is Vector3i or q.y < 4 or q.y > 92 or not d is float or not is_finite(d) or absf(d) > 0.5 or d == 0:
			return {}
	if state.format != FORMAT:
		state.cracks = {}
		state.flex = {}
		state.blocks = {}
		state.erase("gravity")
	elif not valid_dynamics(state):
		return {}
	if initial_units > 0:
		var loose: int = state.stock
		for piece in state.blocks.values():
			loose += piece.units
		if loose > initial_units + state.changes.size():
			return {}
	if state.format not in [FORMAT, SUPPORT]:
		state.packing = {}
	if state.format == LEGACY:
		# V1 did not record provenance. Treat its stock and deposits as stone.
		state.inventory = {Materials.ROCK: state.stock} if state.stock > 0 else {}
		state.placed = {}
		return state
	if not state.get("inventory") is Dictionary or not state.get("placed") is Dictionary:
		return {}
	var units := 0
	for id in state.inventory:
		var count = state.inventory[id]
		if not Materials.TYPES.has(id) or not count is int or count <= 0 or count > state.stock:
			return {}
		units += count
	if units != state.stock:
		return {}
	for q in state.placed:
		if not Materials.TYPES.has(state.placed[q]) or state.changes.get(q, 0.0) >= 0:
			return {}
	if not state.get("packing") is Dictionary:
		return {}
	for q in state.packing:
		var units_here = state.packing[q]
		if not state.placed.has(q) or not Materials.TYPES[state.placed[q]].get("loose", false):
			return {}
		if not units_here is int or units_here < 1 or units_here > 2:
			return {}
	return state


static func valid_dynamics(state: Dictionary) -> bool:
	if not state.get("gravity") is float or not is_finite(state.gravity) or state.gravity < 0:
		return false
	for key in ["cracks", "flex"]:
		if not state.get(key) is Dictionary:
			return false
		for q in state[key]:
			var v = state[key][q]
			if not q is Vector3i or q.y < 4 or q.y > 92 or not v is float or not is_finite(v):
				return false
			if (key == "cracks" and (v < 0 or v >= 1)) or (key == "flex" and absf(v) > 0.035):
				return false
	if not state.get("blocks") is Dictionary:
		return false
	for key in state.blocks:
		var b = state.blocks[key]
		if not key is String or key.is_empty() or not b is Dictionary or not Materials.TYPES.has(b.get("id")):
			return false
		if not b.get("cells") is Dictionary or b.cells.is_empty() or b.cells.size() > 64:
			return false
		if not b.get("pose") is Transform3D or not b.pose.is_finite() or not b.pose.basis.is_conformal() or not is_equal_approx(b.pose.basis.determinant(), 1.0):
			return false
		for name in ["v", "spin", "inertia", "center"]:
			if not b.get(name) is Vector3 or not b[name].is_finite():
				return false
		var units := 0
		var center := Vector3.ZERO
		for p in b.cells:
			if not p is Vector3i or Vector3(p).length_squared() > 27:
				return false
			var count = b.cells[p]
			if not count is int or count < 1 or count > 2:
				return false
			units += count
			center += Vector3(p)*count
		if not b.get("units") is int or not b.get("mass") is float:
			return false
		if not b.get("dense") is int or b.dense < 0 or b.dense > units or b.get("units") != units:
			return false
		if b.get("mass") != Materials.mass_kg(b.id, units, 1.0/64) or not b.center.is_equal_approx(center * 0.25 / units):
			return false
		if b.inertia[b.inertia.min_axis_index()] <= 0:
			return false
	return true


static func write(path: String, seed_id: int, revision: int, stock: int, changes: Dictionary,
		inventory := {}, placed := {}, packing := {}, dynamics := {}) -> bool:
	return stage(path, seed_id, revision, stock, changes, inventory, placed, packing, dynamics) and publish(path)


static func publish(path: String) -> bool:
	return DirAccess.rename_absolute(path + ".tmp", path) == OK


static func stage(path: String, seed_id: int, revision: int, stock: int, changes: Dictionary,
		inventory := {}, placed := {}, packing := {}, dynamics := {}) -> bool:
	var bytes := var_to_bytes({"format": FORMAT, "seed": seed_id, "revision": revision,
		"stock": stock, "changes": changes, "inventory": inventory, "placed": placed, "packing": packing,
		"cracks": dynamics.get("cracks", {}), "flex": dynamics.get("flex", {}),
		"blocks": dynamics.get("blocks", {}), "gravity": dynamics.get("gravity", 9.80665)})
	if bytes.size() > MAX_BYTES - 4:
		return false
	var temp := path + ".tmp"
	var file := FileAccess.open(temp, FileAccess.WRITE)
	if file == null:
		return false
	file.store_32(bytes.size())
	file.store_buffer(bytes)
	file.flush()
	var ok := file.get_error() == OK and file.get_length() == bytes.size() + 4
	file.close()
	return ok
