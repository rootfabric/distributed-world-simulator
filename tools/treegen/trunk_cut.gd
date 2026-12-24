extends RefCounted
## Split the original ProcThreeTree surfaces in local model coordinates.
const Mark = preload("trunk_mark.gdshader")
const Timber = preload("trunk_wood.gd")


static func mark(node: MeshInstance3D, wood: Timber, height: float) -> void:
	var mat := node.get_surface_override_material(0) as ShaderMaterial
	if not mat:
		mat = ShaderMaterial.new()
		mat.shader = Mark
		mat.set_shader_parameter("bark", node.mesh.surface_get_material(0).albedo_texture)
		mat.set_shader_parameter("band", wood.step / height)
		mat.set_shader_parameter("dent", wood.law.dent / wood.law.tear)
		mat.set_shader_parameter("bend", wood.law.bend / wood.law.tear)
		node.set_surface_override_material(0, mat)
	var levels := PackedFloat32Array()
	levels.resize(24)
	for i in wood.graph.bonds.size():
		levels[i + 1] = wood.graph.bonds[i].damage
	mat.set_shader_parameter("damage", levels)


static func split(mesh: ArrayMesh, y: float) -> Array:
	var halves := [ArrayMesh.new(), ArrayMesh.new()]
	var edges := []
	for surface in mesh.get_surface_count():
		var a := mesh.surface_get_arrays(surface)
		var points: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
		var normals: PackedVector3Array = a[Mesh.ARRAY_NORMAL]
		var colors: PackedColorArray = a[Mesh.ARRAY_COLOR]
		var uv: PackedVector2Array = a[Mesh.ARRAY_TEX_UV]
		var indices: PackedInt32Array = a[Mesh.ARRAY_INDEX]
		var low := PackedInt32Array()
		var high := PackedInt32Array()
		for start in range(0, indices.size(), 3):
			var first := indices[start]
			var second := indices[start + 1]
			var third := indices[start + 2]
			var above := points[first].y >= y
			if above == (points[second].y >= y) and above == (points[third].y >= y):
				var dest := high if above else low
				dest.append(first)
				dest.append(second)
				dest.append(third)
				continue
			# Interpolate only crossing triangles, preserving UV seams.
			var polygons := [[], []]
			var segment := []
			for k in 3:
				var i := indices[start + k]
				var j := indices[start + (k + 1) % 3]
				var side := int(points[i].y >= y)
				polygons[side].append(i)
				if side != int(points[j].y >= y):
					var t := inverse_lerp(points[i].y, points[j].y, y)
					var v := points[i].lerp(points[j], t)
					for polygon in polygons:
						polygon.append(points.size())
					points.append(v)
					normals.append(normals[i].lerp(normals[j], t).normalized())
					colors.append(colors[i].lerp(colors[j], t))
					uv.append(uv[i].lerp(uv[j], t))
					segment.append(v)
			if surface == 0:
				edges.append(segment)
			for side in 2:
				var dest := high if side else low
				var poly: Array = polygons[side]
				for k in range(2, poly.size()):
					dest.append(poly[0])
					dest.append(poly[k - 1])
					dest.append(poly[k])
		for side in 2:
			var dst := high if side else low
			if dst.is_empty():
				continue
			var verts := PackedVector3Array()
			var norms := PackedVector3Array()
			var tints := PackedColorArray()
			var tex := PackedVector2Array()
			var remap := PackedInt32Array()
			remap.resize(points.size())
			remap.fill(-1)
			for i in dst.size():
				var id := dst[i]
				if remap[id] < 0:
					remap[id] = verts.size()
					verts.append(points[id])
					norms.append(normals[id])
					tints.append(colors[id])
					tex.append(uv[id])
				dst[i] = remap[id]
			var data := []
			data.resize(Mesh.ARRAY_MAX)
			data[Mesh.ARRAY_VERTEX] = verts
			data[Mesh.ARRAY_NORMAL] = norms
			data[Mesh.ARRAY_COLOR] = tints
			data[Mesh.ARRAY_TEX_UV] = tex
			data[Mesh.ARRAY_INDEX] = dst
			var output: ArrayMesh = halves[side]
			output.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, data)
			output.surface_set_material(output.get_surface_count() - 1, mesh.surface_get_material(surface))
	_caps(edges, halves)
	return halves


static func _caps(edges: Array, halves: Array) -> void:
	if edges.is_empty():
		return
	var mat := ShaderMaterial.new()
	mat.shader = preload("trunk_end.gdshader")
	var tools := [SurfaceTool.new(), SurfaceTool.new()]
	for tool in tools:
		tool.begin(Mesh.PRIMITIVE_TRIANGLES)
		tool.set_material(mat)
	# Keep separate branches separate even where the plane crosses a fork.
	while not edges.is_empty():
		var ring: Array = [edges.pop_back()]
		var center := Vector3.ZERO
		var cursor := 0
		while cursor < ring.size():
			var pair: Array = ring[cursor]
			cursor += 1
			center += pair[0] + pair[1]
			for i in range(edges.size() - 1, -1, -1):
				var other: Array = edges[i]
				if _touch(pair, other):
					ring.append(edges.pop_at(i))
		center /= 2.0 * ring.size()
		for side in 2:
			var tool: SurfaceTool = tools[side]
			for pair in ring:
				for v in [center, pair[0], pair[1]]:
					tool.set_uv(Vector2(v.x - center.x, v.z - center.z))
					tool.set_normal(Vector3.UP if side == 0 else Vector3.DOWN)
					tool.add_vertex(v)
	for side in 2:
		tools[side].commit(halves[side])


static func _touch(a: Array, b: Array) -> bool:
	for p in a:
		for q in b:
			if p.distance_squared_to(q) < 1e-10:
				return true
	return false
