extends RefCounted
## One local render/collision resource. Coordinates stay in the panel frame.
var origin: Vector2i
var model := MeshInstance3D.new()
var physical := false
var collider := CollisionShape3D.new()
var lines := MeshInstance3D.new()
var mirror: MeshInstance3D
var mirror_lines: MeshInstance3D
var faces := PackedVector3Array()
var segments := PackedVector2Array()
var bounds := AABB()
var peak := 0.0
var chipped := 0.0
var revisions := 0


func _init(body: Node3D,at: Vector2i,paint: ShaderMaterial) -> void:
	origin = at
	model.material_override = paint
	physical = body is CollisionObject3D
	body.add_child(model)
	body.add_child(collider)
	body.add_child(lines)


func preview(parent: Node3D) -> void:
	mirror = MeshInstance3D.new()
	mirror_lines = MeshInstance3D.new()
	parent.add_child(mirror)
	parent.add_child(mirror_lines)
	mirror.material_override = model.material_override
	mirror.mesh = model.mesh
	mirror_lines.mesh = lines.mesh
	mirror_lines.material_override = lines.material_override


func publish(points: PackedVector3Array,normals: PackedVector3Array,colors: PackedColorArray,indices: PackedInt32Array) -> void:
	revisions += 1
	# Recoloring a flat brittle panel need not replace the physics shape.
	var next := PackedVector3Array()
	next.resize(indices.size())
	peak = 0.0
	for n in indices.size():
		var p := points[indices[n]]
		next[n] = p
		peak = maxf(peak,-p.z)
	if indices.is_empty():
		model.mesh = null
	else:
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = points
		arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_COLOR] = colors
		arrays[Mesh.ARRAY_INDEX] = indices
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
		model.mesh = mesh
	if mirror:
		mirror.mesh = model.mesh
	if next==faces:
		return
	faces = next
	if faces.is_empty():
		collider.shape = null
		return
	bounds = model.mesh.get_aabb().grow(0.0001)
	if not physical:
		return
	var shape := ConcavePolygonShape3D.new()
	shape.backface_collision = true
	shape.set_faces(faces)
	collider.shape = shape


func publish_lines(vertices: PackedVector3Array,mat: StandardMaterial3D) -> void:
	if vertices.is_empty():
		lines.mesh = null
	else:
		var mesh := ArrayMesh.new()
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = vertices
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_LINES,arrays)
		lines.material_override = mat
		lines.mesh = mesh
	if mirror_lines:
		mirror_lines.material_override = mat
		mirror_lines.mesh = lines.mesh
