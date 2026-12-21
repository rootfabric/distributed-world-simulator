extends Node3D
## Only the signed field is editable. Rendering and collisions share each tile.
const Field = preload("res://scripts/research/surface_cave/earth_field.gd")
const Mesher = preload("res://scripts/world/matter/meshing/matter_tetrahedral_mesher.gd")
const Stone = preload("res://scripts/research/surface_cave/stone.gdshader")
var field := Field.new()
var tiles := {}
var stone := ShaderMaterial.new()


func build(seed_offset := 0) -> bool:
	if not field.generate(seed_offset):
		return false
	stone.shader = Stone
	for z in Field.CELLS.z / Field.TILE:
		for y in Field.CELLS.y / Field.TILE:
			for x in Field.CELLS.x / Field.TILE:
				rebuild(Vector3i(x, y, z))
	_horizon()
	return true


func rebuild(key: Vector3i) -> void:
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()
	var edges := {}
	var start := key * Field.TILE
	var offsets := [0, 1, Field.ROW, Field.ROW + 1, Field.PLANE, Field.PLANE + 1,
		Field.PLANE + Field.ROW, Field.PLANE + Field.ROW + 1]
	var positions := []
	var gradients := []
	var ids := []
	var distances := []
	var white := []
	for k in 8:
		white.append(Color.WHITE)
	for z in range(start.z, start.z + Field.TILE):
		for y in range(start.y, start.y + Field.TILE):
			for x in range(start.x, start.x + Field.TILE):
				var p := Vector3i(x, y, z)
				var base := Field.index(p)
				var inside := field.values[base] < 0.0
				var surface := false
				for i in range(1, 8):
					if (field.values[base + offsets[i]] < 0.0) != inside:
						surface = true
						break
				if not surface:
					continue
				positions.clear()
				gradients.clear()
				ids.clear()
				distances.clear()
				for corner in Mesher.CUBE_CORNERS:
					var q: Vector3i = p + corner
					ids.append(Field.index(q))
					distances.append(field.value(q))
					positions.append(Field.ORIGIN + Vector3(q) * Field.STEP)
					gradients.append(field.gradient(q))
				for tetra in Mesher.TETRAHEDRA:
					var first := indices.size()
					Mesher._polygonize_tetra(tetra, ids, positions, distances, gradients,
						white, 0.0, edges, vertices, normals, colors, indices)
					# Shading gradients can reverse across a sharp excavation. All six
					# tetrahedra contain p. Its sign determines the solid side of the
					# plane exactly. Godot's clockwise front points towards the void.
					for j in range(first, indices.size(), 3):
						var a := vertices[indices[j]]
						var b := vertices[indices[j + 1]]
						var c := vertices[indices[j + 2]]
						var toward_corner := (b - a).cross(c - a).dot(positions[0] - a)
						if (toward_corner > 0.0) != inside:
							var swap := indices[j + 1]
							indices[j + 1] = indices[j + 2]
							indices[j + 2] = swap
	if tiles.has(key):
		var old: Node = tiles[key]
		remove_child(old)
		old.queue_free()
		tiles.erase(key)
	if not indices.is_empty():
		tiles[key] = _surface(vertices, normals, indices, true)
		_grass(tiles[key], vertices, normals, key)


# Tufts are children of the regenerated surface, so digging also clears the grass.
func _grass(surface: MeshInstance3D, vertices: PackedVector3Array,
		normals: PackedVector3Array, key: Vector3i) -> void:
	var blades := SurfaceTool.new()
	blades.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rng := RandomNumberGenerator.new()
	rng.seed = 47 + Field.index(key)
	var any := false
	for i in vertices.size():
		var p := vertices[i]
		if normals[i].y < 0.84 or p.y < -0.45 or (p.z < 5.3 and p.y < 5.2):
			continue
		if absf(p.x + sin(p.z) * 0.45) < 1.15 + rng.randf() or rng.randf() > 0.23:
			continue
		any = true
		var green := Color("85953f").lerp(Color("d3b75c"), rng.randf())
		for blade in 7:
			var axis := Vector3.RIGHT.rotated(Vector3.UP, rng.randf() * TAU)
			var root := p + axis * rng.randf_range(0.0, 0.08) - Vector3.UP * 0.03
			blades.set_normal(Vector3.UP)
			blades.set_color(Color("48512a"))
			blades.add_vertex(root - axis * 0.022)
			blades.add_vertex(root + axis * 0.022)
			blades.set_color(green)
			blades.add_vertex(root + Vector3.UP * rng.randf_range(0.13, 0.36) + axis * 0.1)
	if any:
		var tuft := MeshInstance3D.new()
		tuft.mesh = blades.commit()
		var mat := StandardMaterial3D.new()
		mat.vertex_color_use_as_albedo = true
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		tuft.material_override = mat
		tuft.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		surface.add_child(tuft)


func _surface(vertices: PackedVector3Array, normals: PackedVector3Array,
		indices: PackedInt32Array, collide: bool) -> MeshInstance3D:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var surface := MeshInstance3D.new()
	surface.mesh = mesh
	surface.material_override = stone
	if collide:
		var body := StaticBody3D.new()
		var shape := CollisionShape3D.new()
		var concave := ConcavePolygonShape3D.new()
		concave.backface_collision = true
		concave.set_faces(mesh.get_faces())
		shape.shape = concave
		body.add_child(shape)
		surface.add_child(body)
	add_child(surface)
	return surface


# Square rings begin at the patch boundary. No planet triangles span the opening.
func _horizon() -> void:
	var vertices := PackedVector3Array()
	var indices := PackedInt32Array()
	var normals := PackedVector3Array()
	var count := Field.CELLS.x * 4
	for ring in 17:
		var r := 16.0 + 0.5 * ring * ring
		for i in count:
			var t := float(i % 64) / 32.0 - 1.0
			var q: Vector2 = [Vector2(t, -1), Vector2(1, t), Vector2(-t, 1), Vector2(-1, -t)][i / 64] * r
			var h := field.earth_height(q.x, q.y)
			if ring == 0:
				# Match the bounded interpolation of the editable outermost column.
				var f := fposmod(h, Field.STEP)
				h += Field.STEP * maxf(f, Field.MIN_DISTANCE) / (maxf(f, Field.MIN_DISTANCE) +
					maxf(Field.STEP - f, Field.MIN_DISTANCE)) - f
			else:
				h += smoothstep(19.0, 64.0, r) * (6.0 + 18.0 * field.noise.get_noise_2d(q.x * 0.12, q.y * 0.12))
			vertices.append(Vector3(q.x, h, q.y))
			normals.append(Vector3.UP)
			if ring > 0:
				var a := (ring - 1) * count + i
				var b := (ring - 1) * count + (i + 1) % count
				indices.append_array(PackedInt32Array([a, a + count, b, b, a + count, b + count]))
	_surface(vertices, normals, indices, false).name = "EarthHorizon"
