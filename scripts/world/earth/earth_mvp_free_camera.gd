extends Camera3D

# The parent is the polygon's tangent frame. Only the camera travels.
const SPEED := 9.0
const MAX_SPEED := 7800000.0
const LIMIT := 66000000.0
const MOUSE_SCALE := 0.0018
var clearance_m := 0.0
var _wheel_steps := 0.0
var _pitch := -0.41
var _manual_pitch := false
var _horizon := Basis.IDENTITY
var _anchor: Transform3D
var _radius: float
var _height: Callable


func enter(body: Node3D, eye: Camera3D, anchor: Transform3D, world) -> void:
	var frame := get_parent_node_3d()
	var forward := frame.global_basis.inverse() * -eye.global_basis.z
	_anchor = anchor
	_radius = world.get_planet_radius()
	_height = world.get_surface_height
	_wheel_steps = 0.0
	_pitch = -0.41
	_manual_pitch = false
	_horizon = Basis(Vector3.UP, atan2(-forward.x, -forward.z))
	position = frame.to_local(body.global_position) + _horizon.z * 5.0 + Vector3.UP * 3.25
	var offset := position - _center()
	_horizon = Basis(Quaternion(Vector3.UP, offset.normalized())) * _horizon
	_place(offset.length())
	far = maxf(150000.0, eye.far)
	fov = eye.fov
	make_current()


func _center() -> Vector3:
	return Vector3.DOWN * _anchor.origin.length()


func adjust_speed(steps: float) -> void:
	_wheel_steps = clampf(_wheel_steps + steps, -5.0, 20.0)


func speed_mps() -> float:
	var boost := 5.0 if Input.is_action_pressed("boost") else 1.0
	return minf(MAX_SPEED, SPEED * pow(2.0, _wheel_steps) * boost)


func turn(relative: Vector2) -> void:
	_horizon = _horizon.rotated(_horizon.y, -relative.x * MOUSE_SCALE).orthonormalized()
	if not is_zero_approx(relative.y):
		_manual_pitch = true
		_pitch = clampf(_pitch - relative.y * MOUSE_SCALE, -PI / 2, PI / 2)
	basis = _horizon * Basis(Vector3.RIGHT, _pitch)


func fly(delta: float) -> void:
	var controls := Vector3(
		Input.get_axis("move_left", "move_right"),
		Input.get_axis("move_down", "move_up"),
		Input.get_axis("move_back", "move_forward")
	)
	if not controls.is_zero_approx():
		travel(controls.limit_length() * speed_mps() * minf(0.1, delta))


func travel(local: Vector3) -> void:
	# Fade from flying along the sightline to orbiting at constant radius.
	# At orbital heights the player can look straight down and still use WASD.
	var orbit := smoothstep(150000.0, 650000.0, clearance_m)
	var forward := local.z * lerpf(cos(_pitch), 1.0, orbit)
	var rise := local.y + local.z * sin(_pitch) * (1.0 - orbit)
	var along := _horizon.x * local.x - _horizon.z * forward
	var radius := position.distance_to(_center())
	if along.length_squared() > 1e-12:
		# Parallel transport keeps heading continuous across both poles.
		var axis := _horizon.y.cross(along).normalized()
		_horizon = _horizon.rotated(axis, along.length() / radius).orthonormalized()
	_place(radius + rise)


func _place(radius: float) -> void:
	var ground := _radius + float(_height.call(_anchor.basis * _horizon.y))
	radius = clampf(radius, ground + 1.0, _radius + LIMIT)
	clearance_m = radius - ground
	position = _center() + _horizon.y * radius
	# Keep Earth in view on an unsteered climb. Manual pitch always wins.
	if not _manual_pitch:
		_pitch = lerpf(-0.41, -PI / 2, smoothstep(150000.0, 5000000.0, clearance_m))
	basis = _horizon * Basis(Vector3.RIGHT, _pitch)
	near = clampf(0.1 + clearance_m * 0.008, 0.1, 24000.0)
