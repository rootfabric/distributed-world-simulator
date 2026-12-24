extends RefCounted
## Conforming bisections of Matter's six tetrahedra. Every shared triangular
## face sees the same order: diagonal first, then increasing lattice corners.
const Field = preload("res://scripts/research/surface_cave/lab_earth_field.gd")
const Mesher = preload("res://scripts/world/matter/meshing/matter_tetrahedral_mesher.gd")
const ORDER := [[0, 3], [0, 2], [1, 3], [0, 1], [1, 2], [2, 3]]
var field: Field
var sample_ids := {}
var ids := []
var positions := []
var gradients := []
var distances := []
var tags := []
var edges := {}
var vertices := PackedVector3Array()
var normals := PackedVector3Array()
var fracture := PackedVector2Array()
var colors := PackedColorArray()
var indices := PackedInt32Array()
var splits := {}


func _init(source: Field) -> void:
	field = source


func release_scratch() -> void:
	# Drop lookup tables on the worker; the main thread uses only the buffers.
	sample_ids.clear()
	ids.clear()
	positions.clear()
	gradients.clear()
	distances.clear()
	tags.clear()
	edges.clear()
	# Only the solid end contributes a palette index. Divide out the
	# interpolation weight so air cannot tint exposed ore at cut edges.
	for i in colors.size():
		var tag := colors[i]
		colors[i] = Field.Materials.TYPES[field.palette[roundi(tag.r / tag.a)]].tint
		if tag.g > 0.0:
			if fracture.is_empty():
				fracture.resize(colors.size())
			fracture[i] = Vector2(tag.g / tag.a, 0.0)
	splits.clear()


func sample(q: Vector3i) -> int:
	if sample_ids.has(q):
		return sample_ids[q]
	var id := ids.size()
	sample_ids[q] = id
	ids.append(id)
	positions.append(Field.ORIGIN + Vector3(q) * Field.FINE - Vector3.UP * field.flex.get(q, 0.0))
	distances.append(field.fine_value(q))
	gradients.append(field.fine_normal(q))
	if distances[id] < 0.0:
		tags.append(Color(field.palette.find(field.material_at(q)), field.cracks.get(q, 0.0), 0, 1))
	else:
		tags.append(Color(0, 0, 0, 0))
	return id


func cube(p: Vector3i, refined: bool) -> void:
	var corners := []
	for offset in Mesher.CUBE_CORNERS:
		corners.append(sample((p + offset) * 2))
	for tetra in Mesher.TETRAHEDRA:
		var local := [corners[tetra[0]], corners[tetra[1]], corners[tetra[2]], corners[tetra[3]]]
		if not refined:
			_emit(local)
			continue
		var mask := 0
		for i in ORDER.size():
			var edge: Array = ORDER[i]
			var q: Vector3i = p * 2 + Mesher.CUBE_CORNERS[tetra[edge[0]]] + Mesher.CUBE_CORNERS[tetra[edge[1]]]
			if field.nodes.has(q):
				mask |= 1 << i
				local.append(sample(q))
			else:
				local.append(-1)
		if not splits.has(mask):
			splits[mask] = _pattern(mask)
		for t in splits[mask]:
			_emit([local[t[0]], local[t[1]], local[t[2]], local[t[3]]])


static func _pattern(mask: int) -> Array:
	var parts := [[0, 1, 2, 3]]
	for i in ORDER.size():
		if not (mask & (1 << i)):
			continue
		for j in parts.size():
			var part: Array = parts[j]
			var a := part.find(ORDER[i][0])
			var b := part.find(ORDER[i][1])
			if a >= 0 and b >= 0:
				var other := part.duplicate()
				part[a] = 4 + i
				other[b] = 4 + i
				parts.append(other)
	return parts


func _emit(tetra: Array) -> void:
	var first := indices.size()
	Mesher._polygonize_tetra(tetra, ids, positions, distances, gradients,
		tags, 0.0, edges, vertices, normals, colors, indices)
	# An actual tetrahedron corner fixes winding even on sharp excavations.
	for j in range(first, indices.size(), 3):
		var a := vertices[indices[j]]
		var b := vertices[indices[j + 1]]
		var c := vertices[indices[j + 2]]
		var toward_corner := (b - a).cross(c - a).dot(positions[tetra[0]] - a)
		if (toward_corner > 0.0) != (distances[tetra[0]] < 0):
			var swap := indices[j + 1]
			indices[j + 1] = indices[j + 2]
			indices[j + 2] = swap
