extends RefCounted

# Only stable names cross the wire. All participants load the same baked
# geometry. A network command cannot supply a file path or mesh payload.
const SOURCE := "res://assets/workshop/shapes.json"
const NAMES := ["digit_0","digit_1","digit_2","digit_3","digit_4","digit_5",
	"digit_6","digit_7","digit_8","digit_9","gear","star"]
static var source := {}
static var meshes := {}
static var pickers := {}


static func _data(kind: String) -> Dictionary:
	if source.is_empty():
		source = JSON.parse_string(FileAccess.get_file_as_string(SOURCE))
	return source[kind]


static func dimensions(kind: String) -> Vector3i:
	var s: Array = _data(kind).cm
	return Vector3i(s[0],s[1],s[2])


# Each shared mesh is centred in a unit box. The same axis convention is used
# for the preview, the scene, the triangle picker and static collision.
static func mesh(kind: String) -> ArrayMesh:
	if meshes.has(kind):
		return meshes[kind]
	var data := _data(kind)
	var vertices := PackedVector3Array()
	for p in data.points:
		vertices.append(Vector3(p[0],p[1],p[2])/100000.0-Vector3.ONE*.5)
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	surface.set_smooth_group(-1)
	for i in data.indices:
		surface.add_vertex(vertices[int(i)])
	surface.generate_normals()
	meshes[kind] = surface.commit()
	return meshes[kind]


static func collider(kind: String,size: Vector3) -> ConcavePolygonShape3D:
	var faces := mesh(kind).get_faces()
	var shape := ConcavePolygonShape3D.new()
	shape.set_faces(Transform3D(Basis.from_scale(size),Vector3.ZERO)*faces)
	return shape


static func hit(kind: String,box: AABB,axes: Basis,eye: Vector3,ray: Vector3):
	if not pickers.has(kind):
		var picker := TriangleMesh.new()
		picker.create_from_faces(mesh(kind).get_faces())
		pickers[kind] = picker
	var tr := Transform3D(Basis.from_scale(box.size)*axes,box.get_center())
	var inv := tr.affine_inverse()
	var result: Dictionary = pickers[kind].intersect_ray(inv*eye,(inv.basis*ray).normalized())
	if result.is_empty():
		return null
	return tr*result.position
