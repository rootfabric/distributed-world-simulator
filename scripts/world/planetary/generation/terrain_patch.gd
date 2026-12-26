extends RefCounted
## Shared CPU tessellation for local rendering and static collision.
## Body-frame coordinates relative to origin, metres. Edge flags mean a 2:1 neighbour.
const Body = preload("body_generator.gd")
const LEFT := 1
const RIGHT := 2
const TOP := 4
const BOTTOM := 8


static func build(body: Body, cell: Vector3i, level: int, segments: int, stitch := 0, overlay := false) -> Dictionary:
	var up := Body.center(cell, level)
	if up == Vector3.ZERO or body.terrain == null or segments < 2 or segments > 256:
		return {}
	if segments & (segments - 1) or stitch < 0 or stitch > 15:
		return {}
	var origin := up * (body.radius_m() + body.terrain.height(up))
	var side := segments + 1
	var axis := cell.x >> 1
	var size := (1 << level) * segments
	var vertices := PackedVector3Array()
	var indices := PackedInt32Array()
	var offsets := PackedFloat32Array()
	vertices.resize(side * side)
	for j in side:
		for i in side:
			var n := Vector3.ZERO
			n[axis] = 1.0 if cell.x % 2 == 0 else -1.0
			n[(axis + 1) % 3] = 2.0 * (cell.y * segments + i) / size - 1.0
			n[(axis + 2) % 3] = 2.0 * (cell.z * segments + j) / size - 1.0
			n = n.normalized()
			if overlay:
				offsets.append(body.terrain.displacement(n))
			else:
				vertices[j * side + i] = n * (body.radius_m() + body.terrain.height(n)) - origin
	if overlay:
		return {"origin": origin, "offsets": offsets}
	for i in range(1, segments, 2):
		for edge in [LEFT, RIGHT, TOP, BOTTOM]:
			if not (stitch & edge):
				continue
			var stride := side if edge in [LEFT, RIGHT] else 1
			var start := 0
			if edge == RIGHT:
				start = segments
			if edge == BOTTOM:
				start = segments * side
			var index := start + i * stride
			vertices[index] = (vertices[index - stride] + vertices[index + stride]) * 0.5
	for j in segments:
		for i in segments:
			var a := j * side + i
			var b := a + 1
			var c := a + side
			var d := c + 1
			if cell.x % 2 == 0:
				indices.append_array(PackedInt32Array([a, c, b, b, c, d]))
			else:
				indices.append_array(PackedInt32Array([a, b, c, b, d, c]))
	return {"origin": origin, "vertices": vertices, "indices": indices}


static func vertex_normals(patch: Dictionary) -> PackedVector3Array:
	var normals := PackedVector3Array()
	normals.resize(patch.vertices.size())
	for i in range(0, patch.indices.size(), 3):
		var a: int = patch.indices[i]
		var b: int = patch.indices[i + 1]
		var c: int = patch.indices[i + 2]
		var normal: Vector3 = (patch.vertices[c] - patch.vertices[a]).cross(patch.vertices[b] - patch.vertices[a])
		for k in [a, b, c]:
			normals[k] += normal
	for i in normals.size():
		normals[i] = normals[i].normalized()
	return normals


static func mesh(patch: Dictionary) -> ArrayMesh:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = patch.vertices
	arrays[Mesh.ARRAY_INDEX] = patch.indices
	arrays[Mesh.ARRAY_NORMAL] = vertex_normals(patch)
	var result := ArrayMesh.new()
	result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return result


static func collider(patch: Dictionary) -> ConcavePolygonShape3D:
	var faces := PackedVector3Array()
	faces.resize(patch.indices.size())
	for i in faces.size():
		faces[i] = patch.vertices[patch.indices[i]]
	var result := ConcavePolygonShape3D.new()
	result.set_faces(faces)
	return result
