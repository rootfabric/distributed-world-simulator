extends RigidBody3D
## The engine supplies rigid contacts, not the gravity of this local frame.
const M = preload("res://scripts/research/surface_cave/material_catalog.gd")
var key: String
var acceleration := 0.0
var contacts := 0
var rock_contacts := 0


func setup(handle: String, piece: Dictionary, g: float, stone: ShaderMaterial) -> void:
	key = handle
	mass = piece.mass
	center_of_mass_mode = CENTER_OF_MASS_MODE_CUSTOM
	center_of_mass = Vector3.ZERO
	inertia = piece.inertia
	gravity_scale = 0.0
	linear_damp_mode = DAMP_MODE_REPLACE
	angular_damp_mode = DAMP_MODE_REPLACE
	linear_damp = 0.0
	angular_damp = 0.0
	set_gravity(g)
	continuous_cd = true
	collision_layer = 1
	collision_mask = 3
	physics_material_override = PhysicsMaterial.new()
	physics_material_override.friction = 0.76
	physics_material_override.bounce = 0.14
	max_contacts_reported = 12
	contact_monitor = true
	body_entered.connect(_touch)
	transform = piece.pose
	linear_velocity = piece.v
	angular_velocity = piece.spin
	# Merge rectangular runs within this connected fragment. Empty corners
	# stay empty, unlike a single convex hull over the whole assembly.
	var remaining: Dictionary = piece.cells.duplicate()
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	while not remaining.is_empty():
		var start: Vector3i = remaining.keys().min()
		var size := Vector3i.ONE
		for axis in [0, 2, 1]:
			var step := Vector3i.ZERO
			step[axis] = 1
			while _full(remaining, start, size + step):
				size += step
		for x in size.x:
			for y in size.y:
				for z in size.z:
					remaining.erase(start + Vector3i(x,y,z))
		var local: Vector3 = (Vector3(start) + Vector3(size - Vector3i.ONE)*0.5)*0.25 - piece.center
		var extent := Vector3(size)*0.125 - Vector3.ONE*0.009
		var collider := CollisionShape3D.new()
		var shape := ConvexPolygonShape3D.new()
		shape.margin = 0.002
		shape.points = _rock(surface, local, extent, M.TYPES[piece.id].tint)
		collider.shape = shape
		add_child(collider)
	surface.generate_normals()
	var mesh := MeshInstance3D.new()
	mesh.mesh = surface.commit()
	mesh.material_override = stone
	add_child(mesh)


static func _full(cells: Dictionary, start: Vector3i, size: Vector3i) -> bool:
	for x in size.x:
		for y in size.y:
			for z in size.z:
				if not cells.has(start + Vector3i(x,y,z)):
					return false
	return true


# Cut each corner at three edge points. The polygon fan uses the same
# vertices as the physical hull, with a deterministic rough fracture edge.
static func _rock(surface: SurfaceTool, center: Vector3, extent: Vector3, tint: Color) -> PackedVector3Array:
	var points := PackedVector3Array()
	var faces := [[], [], [], [], [], []]
	surface.set_color(tint)
	for i in 8:
		var corner := Vector3(1 if i&1 else -1, 1 if i&2 else -1, 1 if i&4 else -1)
		var triangle := []
		for axis in 3:
			var p := corner * extent
			p[axis] -= corner[axis] * (0.04 + 0.026*sin(74.0*i + axis*17 + extent.length()*31))
			points.append(p + center)
			triangle.append(p)
			for k in 3:
				if k != axis:
					faces[2*k + int(corner[k]>0)].append(p)
		_face(surface, triangle, corner.normalized(), center)
	for i in 6:
		var normal := Vector3.ZERO
		normal[i >> 1] = 1.0 if i&1 else -1.0
		_face(surface, faces[i], normal, center)
	return points


static func _face(surface: SurfaceTool, face: Array, normal: Vector3, center: Vector3) -> void:
	var mid := Vector3.ZERO
	for point in face:
		mid += point
	mid /= face.size()
	var u: Vector3 = (face[0]-mid).normalized()
	var v := u.cross(normal)
	face.sort_custom(func(a, b): return atan2((a-mid).dot(v), (a-mid).dot(u)) < atan2((b-mid).dot(v), (b-mid).dot(u)))
	for j in range(1, face.size()-1):
		for p in [face[0], face[j], face[j+1]]:
			surface.add_vertex(p + center)


func set_gravity(g: float) -> void:
	acceleration = g
	can_sleep = g > 0.01
	sleeping = false


func _integrate_forces(state: PhysicsDirectBodyState3D) -> void:
	state.linear_velocity += Vector3.DOWN * (acceleration * state.step)


func _touch(other: Node) -> void:
	contacts += 1
	if other.get_script() == get_script():
		rock_contacts += 1


func record(piece: Dictionary) -> void:
	piece.pose = transform
	piece.v = linear_velocity
	piece.spin = angular_velocity
