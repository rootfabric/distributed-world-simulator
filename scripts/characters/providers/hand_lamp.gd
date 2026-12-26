extends Node3D

# +Z is the tool's working axis. The mount is the centre of the grip.
var beam := SpotLight3D.new()
var lens := StandardMaterial3D.new()

func _init() -> void:
	name = "HandLamp"
	var metal := StandardMaterial3D.new()
	metal.albedo_color = Color("344553")
	metal.metallic = 0.52
	metal.roughness = 0.33
	var rubber := StandardMaterial3D.new()
	rubber.albedo_color = Color("181f24")
	var band := StandardMaterial3D.new()
	band.albedo_color = Color("ed9828")
	_ring(-0.018, 0.183, 0.026, rubber)
	for i in 8:
		_ring(-0.098 + i * 0.020, 0.006, 0.028, metal)
	_ring(-0.106, 0.006, 0.03, band)
	_ring(-0.115, 0.012, 0.0305, rubber)
	_ring(-0.122, 0.003, 0.018, metal)
	_ring(0.075, 0.04, 0.037, metal)
	_ring(0.096, 0.009, 0.042, band)
	_ring(0.13, 0.06, 0.048, metal)
	lens.albedo_color = Color("b2d9db")
	lens.emission = Color("ffe4b6")
	# Keep the lens shader variant stable across switches.
	lens.emission_enabled = true
	lens.emission_energy_multiplier = 0.0
	_ring(0.162, 0.006, 0.043, lens)
	beam.name = "LampBeam"
	beam.position.z = 0.17
	beam.rotation.y = PI
	beam.spot_range = 18.0
	beam.spot_angle = 24.0
	beam.spot_attenuation = 1.6
	beam.light_color = Color("fff1d5")
	beam.light_energy = 9.0
	beam.shadow_enabled = true
	add_child(beam)
	set_lit(false)

func set_lit(enabled: bool) -> void:
	beam.visible = enabled
	lens.emission_energy_multiplier = 4.0 if enabled else 0.0

func _ring(z: float, length_m: float, radius: float, material: Material) -> void:
	var part := MeshInstance3D.new()
	var cylinder := CylinderMesh.new()
	cylinder.height = length_m
	cylinder.top_radius = radius
	cylinder.bottom_radius = radius
	cylinder.radial_segments = 20
	cylinder.rings = 1
	part.mesh = cylinder
	part.rotation.x = PI / 2.0
	part.material_override = material
	part.position.z = z
	add_child(part)
