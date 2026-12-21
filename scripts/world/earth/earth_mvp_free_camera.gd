extends Camera3D

# A separate viewport camera lives under the same floating tangent frame as
# the tape. The server and the avatar never use this transform for aim or pose.
const SPEED := 9.0
const MOUSE_SCALE := 0.0018
var _yaw := 0.0
var _pitch := 0.0


func enter(body: Node3D, eye: Camera3D) -> void:
	var frame := get_parent_node_3d()
	var forward := frame.global_basis.inverse() * -eye.global_basis.z
	_yaw = atan2(-forward.x, -forward.z)
	_pitch = -0.41
	position = frame.to_local(body.global_position) + Basis(Vector3.UP, _yaw) * Vector3(0, 3.25, 5.0)
	rotation = Vector3(_pitch, _yaw, 0)
	near = 0.10
	far = maxf(150000.0, eye.far)
	fov = eye.fov
	make_current()


func turn(relative: Vector2) -> void:
	_yaw = wrapf(_yaw - relative.x * MOUSE_SCALE, -PI, PI)
	_pitch = clampf(_pitch - relative.y * MOUSE_SCALE, -1.55, 1.55)
	rotation = Vector3(_pitch, _yaw, 0)


func fly(delta: float) -> void:
	var controls := Vector3(
		Input.get_axis("move_left", "move_right"),
		Input.get_axis("move_down", "move_up"),
		Input.get_axis("move_back", "move_forward")
	)
	var speed := SPEED * (5.0 if Input.is_action_pressed("boost") else 1.0)
	travel(controls.limit_length() * speed * minf(0.1, delta))


func travel(local: Vector3) -> void:
	position += basis.x * local.x + Vector3.UP * local.y - basis.z * local.z
