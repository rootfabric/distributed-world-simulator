extends CPUParticles3D

# The parent is the camera-relative tangent frame, with +Y pointing up.
var kind := "none"


func _init() -> void:
	emitting = false
	local_coords = true
	amount = 420
	emission_shape = EMISSION_SHAPE_BOX
	emission_box_extents = Vector3(8.0, 0.25, 8.0)
	position.y = 6.0
	direction = Vector3.DOWN
	spread = 5.0
	gravity = Vector3.ZERO
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mesh = BoxMesh.new()
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = Color(0.81, 0.89, 0.98)
	mesh.material = material


func show_weather(weather: String) -> void:
	var next := weather if weather in ["snow", "rain"] else "none"
	if next == kind:
		return
	kind = next
	visible = kind != "none"
	emitting = visible
	if not visible:
		return
	var snow := kind == "snow"
	(mesh as BoxMesh).size = Vector3.ONE * 0.035 if snow else Vector3(0.012, 0.22, 0.012)
	initial_velocity_min = 1.3 if snow else 9.0
	initial_velocity_max = 1.9 if snow else 12.0
	lifetime = 6.5 if snow else 1.0
	restart()
