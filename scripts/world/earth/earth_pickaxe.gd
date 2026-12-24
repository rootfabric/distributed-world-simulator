extends Node3D

# Visual only. Input, occupancy of the hands and damage belong to the caller.
const Arm = preload("res://scripts/characters/providers/quaternius_body_pose.gd")
const IMPACT := 0.15
const CYCLE := 0.58
const SHAFT := 0.51
const TIP := Vector3(0, SHAFT - 0.075, 0.282)
const RADIUS := 0.019
const STEEL := Color("596a75")
const EDGE := Color("bacbd1")
const LEATHER := Color("49302c")
const BRASS := Color("cb9049")

var _first_person := false
var _elapsed := CYCLE
var _host: Node3D
var _arm := Arm.new()
var _model := Node3D.new()


func setup(first_person: bool, presenter: Node3D = null) -> void:
	_first_person = first_person
	# The provider copies a fresh locomotion pose each frame before the grip.
	process_priority = 5
	if not first_person:
		presenter = get_parent()
	if presenter != null:
		_host = presenter.get_node_or_null("PlayerAvatarHost")
		if _host == null:
			_host = presenter.get_node_or_null("RemoteAvatarHost")
	add_child(_model)
	_build()
	_process(0.0)


func setup_loose() -> void:
	set_process(false)
	add_child(_model)
	_build()
	rotation.z = -PI/2
	position = Vector3(-0.21,0,-0.032)


func swing() -> void:
	_elapsed = 0.0


func _process(delta: float) -> void:
	_elapsed = minf(CYCLE, _elapsed + delta)
	if not is_visible_in_tree():
		return
	# Short lift, accelerating downstroke, rebound, then ease back to ready.
	var lift := smoothstep(0.0, 0.065, _elapsed)
	var strike := pow(clampf((_elapsed - 0.065) / (IMPACT - 0.065), 0.0, 1.0), 2)
	lift *= 1.0 - strike
	strike *= 1.0 - smoothstep(IMPACT, CYCLE, _elapsed)
	var rebound := smoothstep(IMPACT, 0.21, _elapsed) * (1.0 - smoothstep(0.21, 0.32, _elapsed))
	var pitch := 0.57 - lift * 0.40 + strike * 0.11 - rebound * 0.14
	var yaw := 0.28 + lift * 0.10 + strike * 0.15
	var blade := 0.87 + lift * 0.05 - strike * 0.87
	var facing := Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, pitch)
	var rig: Skeleton3D
	var hand: Node3D
	if is_instance_valid(_host):
		hand = _host.get_socket(&"hand_right")
		if hand != null:
			rig = hand.get_parent() as Skeleton3D
	_model.visible = _first_person or hand != null
	var pose: Transform3D
	if _first_person:
		var grip := Vector3(0.45, -0.47, -0.50).lerp(Vector3(0.385, -0.40, -0.34), lift + strike)
		grip += Vector3(0.015, 0.125, -0.08) * lift + Vector3(-0.17, 0.298, -0.06) * strike
		pose = get_parent().global_transform * Transform3D(Basis(Vector3.UP, PI) * facing, grip)
	elif rig != null:
		var shoulder := rig.get_bone_global_pose(rig.find_bone("upperarm_r")).origin
		var grip := shoulder + Vector3(-0.14, -0.20, 0.47)
		grip += Vector3(-0.03, 0.36, -0.15) * lift + Vector3(0.15, 0.13, 0.18) * strike
		pose = rig.global_transform * Transform3D(facing, grip)
	elif hand != null:
		pose = Transform3D(_host.global_basis * facing, hand.global_position)
	else:
		return
	if rig != null:
		pose = _fit_hand(rig, pose, strike if _first_person else 0.0)
	global_transform = pose * Transform3D(Basis(Vector3.UP, blade), Vector3.ZERO)


func _fit_hand(rig: Skeleton3D, world_pose: Transform3D, strike: float) -> Transform3D:
	if _arm.skeleton != rig:
		_arm.bind(rig)
		_arm.draw_weight = 1.0
	# Reuse the provider's two-bone and finger solvers without registering an
	# inventory item. Respect arm reach even at steep camera angles.
	var local := rig.global_transform.affine_inverse() * world_pose
	var normal := -local.basis.x
	var reach := local.basis.z
	var wrist := local.origin - reach * 0.098 - normal * (RADIUS + 0.018)
	_arm._reach_hand("r", wrist, reach, local.basis.y)
	var palm := _arm._joint("hand_r")
	local.origin += palm - wrist
	if strike > 0.0:
		# The actual reach varies with camera pitch. Rotate around the wrist,
		# keeping the grip closed while bringing the point onto the sight line.
		var camera: Transform3D = rig.global_transform.affine_inverse() * get_parent().global_transform
		var along := -camera.basis.z
		var offset := camera.origin - palm
		var point := local * TIP - palm
		var across := offset.slide(along)
		var aim := across + along * sqrt(maxf(0.0, point.length_squared() - across.length_squared()))
		var turn := Quaternion.IDENTITY.slerp(Quaternion(point.normalized(), aim.normalized()), strike)
		_arm._rotate("hand_r", turn.get_axis(), turn.get_angle())
		local.origin = palm + turn * (local.origin - palm)
		local.basis = Basis(turn) * local.basis
	_arm._wrap_fingers("r", local.origin, local.basis.z, -local.basis.x, local.basis.y, RADIUS)
	return rig.global_transform * local


var axe := false


func set_axe(enabled: bool) -> void:
	if enabled == axe:
		return
	axe = enabled
	for child in _model.get_children():
		child.queue_free()
	_build()


func _build() -> void:
	_rod(-0.145, SHAFT + 0.052, RADIUS, Color("ae6937"))
	_rod(-0.13, 0.087, 0.020, LEATHER)
	_rod(0.397, SHAFT, 0.024, STEEL)
	for y in [-0.13, 0.08, 0.397]:
		_rod(y, y + 0.009, 0.025, BRASS)
	_rod(SHAFT + 0.045, SHAFT + 0.056, 0.023, EDGE)
	# Forged head. Each cross-section gives distance along the head, drop,
	# half-width and half-height. A broad adze opposes the curved point.
	var sections := [
		[-0.218, 0.058, 0.054, 0.002], [-0.193, 0.046, 0.050, 0.010],
		[-0.102, 0.014, 0.024, 0.021], [-0.055, 0.004, 0.032, 0.031],
		[-0.043, 0.0, 0.038, 0.043], [0.043, 0.0, 0.038, 0.043],
		[0.059, 0.004, 0.030, 0.031], [0.145, 0.017, 0.020, 0.024],
		[0.237, 0.049, 0.010, 0.012], [0.282, 0.075, 0.002, 0.002],
	]
	if axe:
		sections = [[-0.083,0,0.028,0.036],[-0.045,0,0.039,0.045],
			[0.045,0,0.039,0.044],[0.17,0.016,0.018,0.083],
			[0.195,0.021,0.010,0.096],[0.212,0.021,0.002,0.1]]
	var head := SurfaceTool.new()
	head.begin(Mesh.PRIMITIVE_TRIANGLES)
	head.set_smooth_group(-1)
	var previous := PackedVector3Array()
	for i in sections.size():
		var s: Array = sections[i]
		var ring := PackedVector3Array()
		for j in 8:
			var a := (j + 0.5) * PI / 4.0
			ring.append(Vector3(cos(a) * s[2], SHAFT - s[1] + sin(a) * s[3], s[0]))
		if i > 0:
			head.set_color(EDGE if i == 1 or i == sections.size() - 1 else STEEL)
			for j in 8:
				var k := (j + 1) % 8
				for v in [previous[j], ring[j], ring[k], previous[j], ring[k], previous[k]]:
					head.add_vertex(v)
		if i == 0 or i == sections.size() - 1:
			head.set_color(EDGE)
			for j in range(1, 7):
				head.add_vertex(ring[0])
				head.add_vertex(ring[j if i == 0 else j + 1])
				head.add_vertex(ring[j + 1 if i == 0 else j])
		previous = ring
	head.generate_normals()
	_part(head.commit(), 0.0, Color.WHITE, true)


func _rod(bottom: float, top: float, radius: float, color: Color) -> void:
	var mesh := CylinderMesh.new()
	mesh.radial_segments = 16
	mesh.rings = 1
	mesh.top_radius = radius
	mesh.bottom_radius = radius
	mesh.height = top - bottom
	_part(mesh, (bottom + top) * 0.5, color, color in [BRASS, STEEL, EDGE])


func _part(mesh: Mesh, height: float, color: Color, metal: bool) -> void:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.vertex_color_use_as_albedo = mesh is ArrayMesh
	material.vertex_color_is_srgb = true
	material.metallic = 0.58 if metal else 0.0
	material.roughness = 0.34 if metal else 0.67
	var part := MeshInstance3D.new()
	part.mesh = mesh
	part.position.y = height
	part.material_override = material
	if _first_person:
		part.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_model.add_child(part)
