extends CharacterBody3D
## The terrain edit guard uses the same capsule and nominal eye height.
const EYE_M := 1.55
const STEP_M := 0.53
const WALK_MPS := 4.6
const RUN_MPS := 7.0
const SKIN_M := 0.008
var eye := Camera3D.new()
var probe := KinematicCollision3D.new()


func _init() -> void:
	name = "Explorer"
	var collider := CollisionShape3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.34
	capsule.height = 1.8
	collider.shape = capsule
	collider.position.y = 0.9
	add_child(collider)
	floor_snap_length = STEP_M
	floor_max_angle = deg_to_rad(51)
	collision_layer = 2
	collision_mask = 1
	eye.position.y = EYE_M
	eye.near = 0.035
	eye.fov = 70.0
	add_child(eye)


func reset_motion() -> void:
	velocity = Vector3.ZERO
	eye.position = Vector3.UP * EYE_M
	reset_physics_interpolation()


func walk(input: Vector2, delta: float, gravity: float, jump: bool, sprint: bool, captured: bool) -> void:
	var direction := basis * Vector3(input.x, 0.0, input.y).limit_length()
	var grounded := is_on_floor() and gravity >= 0.01
	var old_y := global_position.y
	velocity.y -= gravity * delta
	if gravity < 0.01:
		floor_snap_length = 0
		if captured:
			var thrust := int(Input.is_physical_key_pressed(KEY_SPACE)) - int(Input.is_physical_key_pressed(KEY_CTRL))
			velocity += (direction + Vector3.UP * thrust).limit_length() * 3.0 * delta
			velocity = velocity.limit_length(4.1)
			if sprint:
				velocity = velocity.move_toward(Vector3.ZERO, 6.0 * delta)
	else:
		var horizontal := direction * (RUN_MPS if sprint else WALK_MPS)
		velocity.x = horizontal.x
		velocity.z = horizontal.z
		floor_snap_length = STEP_M
		if grounded and jump:
			velocity.y = 5.1
		elif grounded and not horizontal.is_zero_approx():
			_step_up(horizontal * delta)
	move_and_slide()
	# Only smooth ground motion. The eye and its entire near plane stay
	# inside the capsule even when aiming vertically beneath an overhang.
	var lag := eye.position.y - EYE_M
	if grounded and not jump:
		lag += old_y - global_position.y
	eye.position = Vector3.UP * (EYE_M + clampf(lag * exp(-15.0 * delta), -STEP_M, 0.08))


func _step_up(motion: Vector3) -> void:
	if not test_move(global_transform, motion, probe):
		return
	var normal := probe.get_normal()
	if normal.y >= cos(floor_max_angle) or normal.y < -0.1:
		return
	# Sample immediately behind the blocking edge, including oblique
	# encounters. A steep face or an unsupported lip is not a tread.
	var top := probe.get_position() - normal * 0.045
	top.y = global_position.y + STEP_M + SKIN_M
	var query := PhysicsRayQueryParameters3D.create(top, top - Vector3.UP * STEP_M, collision_mask)
	query.hit_from_inside = true
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty() or hit.normal.y < cos(floor_max_angle):
		return
	var rise: float = hit.position.y - global_position.y
	if rise > STEP_M or rise <= SKIN_M:
		return
	var lift := Vector3.UP * (rise + SKIN_M)
	if test_move(global_transform, lift) or test_move(global_transform.translated(lift), motion):
		return
	# move_and_slide owns horizontal travel. Never add a probe length
	# to the distance covered in this tick.
	global_position += lift
