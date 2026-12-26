extends Camera3D

# The parent is the polygon's tangent frame. Only the camera travels.
const SPEED := 9.0
const MIN_SPEED := 0.28125
const MAX_SPEED := 149_597_870_700.0 # one AU/s including boost
const FAST_STEP := 10.0
const FAST_SPEED := 9216.0 # 9 * 2^10
const MAX_WHEEL_STEPS := 18.0
const MIN_WHEEL_STEPS := -5.0
const CRUISE_LIMIT := 7_800_000.0
const ROLL_SPEED := 1.35
const MOUSE_SCALE := 0.0018
var clearance_m := 0.0
var _wheel_steps := 0.0
var _anchor: Transform3D
var _radius: float
var _height: Callable


func enter(body: Node3D, eye: Camera3D, anchor: Transform3D, world) -> void:
	var frame := get_parent_node_3d()
	_anchor = anchor
	_radius = world.get_planet_radius()
	_height = world.get_surface_height
	_wheel_steps = 0.0
	# Use the tangent only to start behind the body, even on the far side.
	var feet := frame.to_local(body.global_position)
	var up := anchor.basis.transposed() * (anchor * feet).normalized()
	if up.is_zero_approx():
		up = Vector3.UP
	var view := frame.global_basis.inverse() * eye.global_basis
	var forward := (-view.z).slide(up)
	if forward.is_zero_approx():
		forward = up.cross(view.x)
	var heading := Basis.looking_at(forward, up)
	position = feet + heading.z * 5.0 + up * 3.25
	basis = heading * Basis(Vector3.RIGHT, -0.41)
	_update_clearance()
	far = maxf(150000.0, eye.far)
	fov = eye.fov
	make_current()


func adjust_speed(steps: float) -> void:
	_wheel_steps = clampf(_wheel_steps + steps, MIN_WHEEL_STEPS, MAX_WHEEL_STEPS)


func set_speed_mps(value: float) -> void:
	# Inverse of the wheel curve. Reserve the last detent for exactly one AU/s.
	if value >= MAX_SPEED:
		_wheel_steps = MAX_WHEEL_STEPS
	elif value > FAST_SPEED:
		_wheel_steps = FAST_STEP + log(value / FAST_SPEED) / log(8.0)
	else:
		_wheel_steps = log(maxf(value, MIN_SPEED) / SPEED) / log(2.0)


func speed_mps() -> float:
	var boost := 5.0 if Input.is_action_pressed("boost") else 1.0
	var speed := SPEED * pow(2.0, _wheel_steps)
	if _wheel_steps > FAST_STEP:
		speed = FAST_SPEED * pow(8.0, _wheel_steps - FAST_STEP)
	return minf(MAX_SPEED, speed * boost)


func turn(relative: Vector2) -> void:
	var yaw := Basis(Vector3.UP, -relative.x * MOUSE_SCALE)
	var pitch := Basis(Vector3.RIGHT, -relative.y * MOUSE_SCALE)
	basis = (basis * yaw * pitch).orthonormalized()


func roll(angle: float) -> void:
	# Local +Z points back toward the viewer. Positive roll tilts the camera left.
	basis = (basis * Basis(Vector3.BACK, angle)).orthonormalized()


func fly(delta: float) -> void:
	var dt := minf(0.1, delta)
	# Existing Earth bindings give Q a positive angle and E a negative one.
	var bank := Input.get_axis("roll_left", "roll_right")
	if not is_zero_approx(bank):
		roll(bank * ROLL_SPEED * dt)
	var controls := Vector3(
		Input.get_axis("move_left", "move_right"),
		Input.get_axis("move_down", "move_up"),
		Input.get_axis("move_back", "move_forward")
	)
	if not controls.is_zero_approx():
		travel(controls.limit_length() * speed_mps() * dt)


func travel(local: Vector3) -> void:
	# Positive forward is the camera's -Z. No collision or orbital correction.
	position += basis * Vector3(local.x, local.y, -local.z)
	_update_clearance()


func _update_clearance() -> void:
	# Terrain only affects the readout and clipping, including below the surface.
	var absolute := _anchor * position
	var radius := absolute.length()
	var height := float(_height.call(absolute / radius)) if radius > 0.001 else 0.0
	clearance_m = radius - _radius - height
	near = clampf(0.1 + clearance_m * 0.008, 0.1, 24000.0)
