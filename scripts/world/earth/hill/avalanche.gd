extends RefCounted
## Only deposited grains are mobile. Natural strata remain bonded until mined.
## One downhill step always lowers the grain by one site, so no cycles are
## possible. The working map is private to the edit, never a second inventory.
const Materials = preload("res://scripts/research/surface_cave/material_catalog.gd")
const SIDES := [Vector3i.LEFT, Vector3i.FORWARD, Vector3i.RIGHT, Vector3i.BACK]
var field
var feet: Vector3
var queue: Array[Vector3i] = []
var queued := {}
var vacant := {}
var tracks := {}
var broken := {}
var paths := []


func _enqueue(q: Vector3i) -> void:
	if not field.placed.has(q) or queued.has(q):
		return
	var loose: bool = Materials.TYPES[field.placed[q]].get("loose", false) and not field.packing.has(q)
	if (loose or broken.has(q)) and field._inside(q, 0.5):
		queued[q] = true
		queue.append(q)


func _wake(q: Vector3i) -> void:
	_enqueue(q + Vector3i.UP)
	for side in SIDES:
		_enqueue(q + side)
		_enqueue(q + side + Vector3i.UP)


func _free(q: Vector3i) -> bool:
	return vacant.has(q) or (not field.placed.has(q) and field.fine_value(q) >= 0 and field.planet_void(q) < 0)


func _position(q: Vector3i) -> Vector3:
	return field.ORIGIN + Vector3(q) * field.FINE


func _allowed(q: Vector3i) -> bool:
	if q.y < 4 or not field._inside(q, 0.5):
		return false
	var p := _position(q)
	return Vector2(p.x - field.SPAWN.x, p.z - field.SPAWN.z).length() >= 1.25 and not field.near_player(p, feet)


func _next(q: Vector3i) -> Vector3i:
	var below := q + Vector3i.DOWN
	if _free(below):
		# A player is not a permanent support. The transaction rejects
		# trajectories through the capsule before publication.
		return below if below.y >= 4 else q
	# A neighbouring column must be at least two samples lower. Never
	# squeeze diagonally through solid corners. Rotate ties in world space.
	var start := (q.x * 13 + q.z * 7 + q.y * 3) & 3
	for i in 4:
		var side: Vector3i = SIDES[(start + i) & 3]
		if _free(below + side) and _free(q + side) and _allowed(below + side) and _allowed(q + side):
			return below + side
	return q


func settle(source, disturbed: Dictionary, fill: bool, player: Vector3,
		tiles: Dictionary, added: PackedVector3Array, failed := {}) -> Dictionary:
	var result := {"paths": paths, "duration_s": 0.0, "potential_loss_j": 0.0}
	if source.gravity <= 0 or (source.placed.is_empty() and failed.is_empty()):
		return result
	field = source
	feet = player
	for q in failed:
		if not field.changes.has(q):
			field.changes[q] = field.fine_value(q)
			field._mark(q, tiles)
		field.placed[q] = failed[q]
		broken[q] = true
		_enqueue(q)
	for q in disturbed:
		if fill:
			_enqueue(q)
		else:
			_wake(q)
	var cursor := 0
	while cursor < queue.size():
		var q := queue[cursor]
		cursor += 1
		queued.erase(q)
		var dest := _next(q)
		if dest == q:
			continue
		var id: String = field.placed[q]
		if field.gravity < 0.01:
			# A minute of free flight must not hold the terrain transaction.
			# Transfer airborne grains to the same live contact backend.
			if dest == q + Vector3i.DOWN:
				var piece: Dictionary = field.Fragments.compile_piece(field, [q], id)
				field.blocks["grain/%d/%s" % [field.revision+1, q]] = piece
				field.placed.erase(q)
				field.packing.erase(q)
				field.flex.erase(q)
				field.cracks.erase(q)
				vacant[q] = true
				_wake(q)
			continue
		field.flex.erase(q)
		field.cracks.erase(q)
		var index: int = tracks.get(q, paths.size())
		if index == paths.size():
			paths.append({"id": id, "points": PackedVector3Array([_position(q)]),
				"units": field.packing.get(q, 1), "fracture": broken.has(q)})
		paths[index].points.append(_position(dest))
		tracks.erase(q)
		tracks[dest] = index
		if broken.erase(q):
			broken[dest] = true
		if field.packing.has(q):
			field.packing[dest] = field.packing[q]
			field.packing.erase(q)
		field.placed.erase(q)
		field.placed[dest] = id
		vacant[q] = true
		vacant.erase(dest)
		_wake(q)
		_enqueue(dest)

	# Only endpoints change the signed field. Intermediate air must remain
	# untouched, even when a grain falls through an entire cave.
	for q in vacant:
		if fill and disturbed.has(q):
			if disturbed[q] == null:
				field.changes.erase(q)
			else:
				field.changes[q] = disturbed[q]
		elif field.fine_value(q) < 0:
			field.changes[q] = field.FINE * 0.5
			field._mark(q, tiles)
	for q in tracks:
		if field.fine_value(q) >= 0:
			field.changes[q] = -field.FINE * 0.5
		field._mark(q, tiles)
		added.append(_position(q))
	# Release the lower part first. The delay scales with the time to
	# fall one lattice spacing, including in weak gravity.
	var bottom := INF
	for path in paths:
		bottom = minf(bottom, path.points[0].y)
	for path in paths:
		var drop: float = (path.points.size() - 1) * field.FINE
		path.duration_s = sqrt(2.0 * drop / field.gravity)
		path.release_s = minf(1.0, path.points[0].y - bottom) * sqrt(2.0 * field.FINE / field.gravity)
		result.duration_s = maxf(result.duration_s, path.release_s + path.duration_s)
		result.potential_loss_j += Materials.mass_kg(path.id, path.units, field.CELL_VOLUME) * field.gravity * drop
	return result
