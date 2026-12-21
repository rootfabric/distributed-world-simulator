extends Node3D

const Lamp = preload("res://scripts/characters/providers/hand_lamp.gd")
const STEEL := Color("576877")
const DARK := Color("242e32")
const AMBER := Color("f2a136")

static func build(key: String) -> Node3D:
	if key == "lamp":
		return Lamp.new()
	var visual = new()
	visual.name = key.capitalize()
	match key:
		"crate": visual._crate()
		"shovel": visual._shovel()
	return visual

func _part(mesh: PrimitiveMesh, point: Vector3, color: Color) -> MeshInstance3D:
	var part := MeshInstance3D.new()
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.metallic = 0.55 if color == STEEL else 0.05
	material.roughness = 0.38 if color == STEEL else 0.68
	part.mesh = mesh
	part.material_override = material
	part.position = point
	add_child(part)
	return part

func _box(size: Vector3, point: Vector3, color: Color) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = size
	return _part(mesh, point, color)

func _rod(length_m: float, radius: float, point: Vector3, color: Color, along_z := false) -> void:
	var mesh := CylinderMesh.new()
	mesh.radial_segments = 16
	mesh.rings = 1
	mesh.height = length_m
	mesh.top_radius = radius
	mesh.bottom_radius = radius
	var part := _part(mesh, point, color)
	if along_z:
		part.rotation.x = PI / 2
	else:
		part.rotation.z = PI / 2

func _shovel() -> void:
	_rod(0.94, 0.018, Vector3(-0.105, 0, 0), Color("b77844"))
	_rod(0.30, 0.019, Vector3(-0.29, 0, 0), DARK)
	for x in [-0.445, -0.135, 0.305]:
		_rod(0.014, 0.020, Vector3(x, 0, 0), AMBER)
	_rod(0.18, 0.023, Vector3(0.407, 0, 0), STEEL)
	_rod(0.192, 0.021, Vector3(-0.627, 0, 0), DARK, true)
	for side in [-1, 1]:
		_box(Vector3(0.12, 0.027, 0.019), Vector3(-0.58, 0, side * 0.042), AMBER).rotation.y = side * 0.70
		_box(Vector3(0.245, 0.008, 0.062), Vector3(0.51, -0.003, side * 0.086), STEEL).rotation.x = -side * 0.42
	_box(Vector3(0.262, 0.009, 0.12), Vector3(0.516, -0.016, 0), STEEL)
	_box(Vector3(0.022, 0.011, 0.122), Vector3(0.639, -0.016, 0), Color("adb9be"))

func _crate() -> void:
	_box(Vector3(0.386, 0.286, 0.33), Vector3.ZERO, Color("326061"))
	_box(Vector3(0.402, 0.035, 0.346), Vector3(0, 0.139, 0), DARK)
	for side in [-1, 1]:
		_rod(0.238, 0.016, Vector3(side * 0.27, 0.05, 0), DARK, true)
		for end in [-1, 1]:
			_box(Vector3(0.093, 0.035, 0.027), Vector3(side * 0.239, 0.05, end * 0.114), AMBER)
			_box(Vector3(0.04, 0.314, 0.04), Vector3(side * 0.183, 0, end * 0.156), DARK)
			_box(Vector3(0.046, 0.059, 0.015), Vector3(side * 0.102, 0.109, end * 0.17), AMBER)
		for y in [-0.09, -0.034, 0.022]:
			_box(Vector3(0.28, 0.018, 0.015), Vector3(0, y, side * 0.165), Color("467b76"))
		_box(Vector3(0.035, 0.007, 0.31), Vector3(side * 0.12, 0.157, 0), STEEL)
