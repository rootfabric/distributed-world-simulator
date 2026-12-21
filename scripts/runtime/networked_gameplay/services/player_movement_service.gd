extends RefCounted

# Registered only by the Earth range in its M3 and client processes.
static var earth_walls := {}
static var earth_floor = null


# The spatial worker computes planar movement. Prediction and M3 both
# resolve the vertical step from the same replicated cut before publishing.
func project_excavation(old: Dictionary, next: Dictionary, input: Dictionary, dt: float) -> void:
	if earth_floor == null or earth_floor.revision == 0:
		return
	var prev: Dictionary = old.position
	var pos: Dictionary = next.position
	var ground: float = earth_floor.height(prev.x, prev.z)
	var floor_y: float = earth_floor.height(pos.x, pos.z)
	if ground == 0.0 and floor_y == 0.0 and prev.y >= 0.0:
		return
	var vy := float(old.get("velocity", {}).get("y", 0.0))
	var y := float(prev.y)
	if y <= ground + PLAYGROUND_GROUND_EPSILON_M and vy <= 0.0:
		y = ground
		vy = 0.0
		if input.get("jump_pressed", false):
			# Give the player enough clearance to leave a deep shaft.
			vy = sqrt(PLAYGROUND_JUMP_SPEED_MPS ** 2 - 2.0 * _gravity_mps2 * ground)
	else:
		vy -= _gravity_mps2 * dt
	y += vy * dt
	if floor_y > y + 0.34:
		pos.x = prev.x
		pos.z = prev.z
		next.velocity.x = 0.0
		next.velocity.z = 0.0
		floor_y = ground
	if y < floor_y:
		y = floor_y
		vy = 0.0
	pos.y = _canonical_zero(y)
	next.velocity.y = _canonical_zero(vy)



static func slide_walls(before: Vector3, pos: Vector3) -> Vector3:
	for center: Vector2 in earth_walls:
		if absf(pos.x - center.x) > 6.0 or absf(pos.z - center.y) > 6.0:
			continue
		for box: AABB in earth_walls[center]:
			if pos.y + 1.78 <= box.position.y or pos.y + 0.24 >= box.end.y:
				continue
			if before.z > box.position.z and before.z < box.end.z:
				if before.x <= box.position.x and pos.x > box.position.x:
					pos.x = box.position.x
				elif before.x >= box.end.x and pos.x < box.end.x:
					pos.x = box.end.x
			if pos.x > box.position.x and pos.x < box.end.x:
				if before.z <= box.position.z and pos.z > box.position.z:
					pos.z = box.position.z
				elif before.z >= box.end.z and pos.z < box.end.z:
					pos.z = box.end.z
	return pos


const InputSequence = preload("res://scripts/network/simulation/input_sequence.gd")
const StateCodec = preload("res://scripts/runtime/listen_host/playable_state_codec.gd")
const SCHEMA := "planet_simulator.player_movement_service.v1"
const MAX_MOVEMENT_DELTA_SECONDS := 0.25
const MAX_PLAYER_SPEED_MPS := 250.0
const MOVEMENT_DISTANCE_ALLOWANCE_M := 2.0
const PLAYGROUND_WALK_SPEED_MPS := 6.0
const PLAYGROUND_RUN_SPEED_MPS := 12.0
const PLAYGROUND_GRAVITY_MPS2 := 1.62
# Vertical displacement is relative to the local Earth surface on both prediction and authority.
var _gravity_mps2 := 9.80665 if OS.get_environment("DWS_EARTH_MVP") == "1" else PLAYGROUND_GRAVITY_MPS2
const PLAYGROUND_JUMP_SPEED_MPS := 3.6
const PLAYGROUND_GROUND_HEIGHT_M := 0.0
const PLAYGROUND_GROUND_EPSILON_M := 0.05
const MAX_LOOK_PITCH_RAD := 1.45
# Trigonometric cardinal directions can leave sub-picometer residuals (for
# example cos(PI/2)). Godot 4.7.1.double JSON can alternate between two
# decimal spellings for some of those values across parse/stringify cycles,
# which makes an otherwise valid ProtocolFrame fail its payload checksum.
# Canonical authoritative movement never needs precision at this scale.
const NUMERICAL_ZERO_EPSILON := 1.0e-12

func apply_delta(record: Dictionary, input_sequence: int, delta_x: float, delta_z: float) -> Dictionary:
	if not _is_new_input_sequence(input_sequence, int(record.get("last_input_sequence", 0))):
		return _failure("STALE_OR_DUPLICATE_INPUT_SEQUENCE")
	if is_nan(delta_x) or is_inf(delta_x) or is_nan(delta_z) or is_inf(delta_z) or absf(delta_x) > 10.0 or absf(delta_z) > 10.0:
		return _failure("INVALID_MOVEMENT_DELTA")
	var next := record.duplicate(true)
	var position: Dictionary = next.get("position", {}).duplicate(true)
	position["x"] = float(position.get("x", 0.0)) + delta_x
	position["z"] = float(position.get("z", 0.0)) + delta_z
	next["position"] = position
	next["velocity"] = {"x": delta_x, "y": 0.0, "z": delta_z}
	if absf(delta_x) + absf(delta_z) > 0.000001:
		next["orientation_yaw"] = atan2(delta_x, delta_z)
	next["last_input_sequence"] = input_sequence
	next["state_revision"] = int(next.get("state_revision", 0)) + 1
	return _success({"player": next})

func apply_movement_intent(record: Dictionary, input_sequence: int, payload: Dictionary) -> Dictionary:
	if not _is_new_input_sequence(input_sequence, int(record.get("last_input_sequence", 0))):
		return _failure("STALE_OR_DUPLICATE_INPUT_SEQUENCE")
	var delta_seconds: float = float(payload.get("delta_seconds", 0.0))
	return _apply_movement(record, input_sequence, payload, delta_seconds, true)

func apply_fixed_tick(
	record: Dictionary,
	input_sequence: int,
	payload: Dictionary,
	fixed_delta_seconds: float
) -> Dictionary:
	var last_sequence: int = int(record.get("last_input_sequence", 0))
	if not InputSequence.is_valid(input_sequence):
		return _failure("STALE_INPUT_SEQUENCE")
	if input_sequence != last_sequence and not InputSequence.is_newer(input_sequence, last_sequence):
		return _failure("STALE_INPUT_SEQUENCE")
	if not is_equal_approx(fixed_delta_seconds, 1.0 / 60.0):
		return _failure("INVALID_FIXED_TICK_DELTA")
	return _apply_movement(record, input_sequence, payload, fixed_delta_seconds, false)

func _apply_movement(
	record: Dictionary,
	input_sequence: int,
	payload: Dictionary,
	delta_seconds: float,
	require_new_sequence: bool
) -> Dictionary:
	var move_x := _canonical_zero(float(payload.get("move_x", 0.0)))
	var move_z := _canonical_zero(float(payload.get("move_z", 0.0)))
	var look_yaw := _canonical_zero(float(payload.get("look_yaw", 0.0)))
	var look_pitch := _canonical_zero(float(payload.get("look_pitch", 0.0)))
	if (
		delta_seconds <= 0.0
		or delta_seconds > MAX_MOVEMENT_DELTA_SECONDS
		or not _finite(delta_seconds)
		or not _finite(move_x)
		or not _finite(move_z)
		or not _finite(look_yaw)
		or not _finite(look_pitch)
	):
		return _failure("INVALID_MOVEMENT_INTENT")
	var input_vector := Vector2(move_x, move_z)
	if input_vector.length() > 1.0001:
		return _failure("MOVEMENT_INTENT_OUT_OF_RANGE")
	if absf(look_yaw) > PI or absf(look_pitch) > MAX_LOOK_PITCH_RAD:
		return _failure("MOVEMENT_LOOK_OUT_OF_RANGE")
	if typeof(payload.get("jump_pressed")) != TYPE_BOOL or typeof(payload.get("sprint")) != TYPE_BOOL:
		return _failure("INVALID_MOVEMENT_INTENT_FLAGS")
	if require_new_sequence and not _is_new_input_sequence(
		input_sequence, int(record.get("last_input_sequence", 0))
	):
		return _failure("STALE_OR_DUPLICATE_INPUT_SEQUENCE")

	var next := record.duplicate(true)
	var position_value: Dictionary = Dictionary(next.get("position", {}))
	var velocity_value: Dictionary = Dictionary(next.get("velocity", {}))
	var position := Vector3(
		_canonical_zero(float(position_value.get("x", 0.0))),
		_canonical_zero(float(position_value.get("y", PLAYGROUND_GROUND_HEIGHT_M))),
		_canonical_zero(float(position_value.get("z", 0.0)))
	)
	var velocity := Vector3(
		_canonical_zero(float(velocity_value.get("x", 0.0))),
		_canonical_zero(float(velocity_value.get("y", 0.0))),
		_canonical_zero(float(velocity_value.get("z", 0.0)))
	)
	var previous_position: Vector3 = position
	var previous_velocity: Vector3 = velocity
	var previous_yaw: float = float(next.get("orientation_yaw", 0.0))
	var previous_sequence: int = int(next.get("last_input_sequence", 0))
	var basis := Basis(Vector3.UP, look_yaw)
	var right := basis.x.normalized()
	var forward := (-basis.z).normalized()
	var direction := right * move_x + forward * move_z
	if direction.length_squared() > 1.0:
		direction = direction.normalized()
	# Remove meaningless trigonometric residue before it becomes canonical state.
	# Keep this at the movement boundary rather than weakening transport checksums.
	direction.x = _canonical_zero(direction.x)
	direction.z = _canonical_zero(direction.z)
	var speed := PLAYGROUND_RUN_SPEED_MPS if bool(payload.get("sprint", false)) else PLAYGROUND_WALK_SPEED_MPS
	velocity.x = _canonical_zero(direction.x * speed)
	velocity.z = _canonical_zero(direction.z * speed)
	var grounded := position.y <= PLAYGROUND_GROUND_HEIGHT_M + PLAYGROUND_GROUND_EPSILON_M and velocity.y <= 0.0
	if grounded:
		position.y = PLAYGROUND_GROUND_HEIGHT_M
		velocity.y = PLAYGROUND_JUMP_SPEED_MPS if bool(payload.get("jump_pressed", false)) else 0.0
	else:
		velocity.y -= _gravity_mps2 * delta_seconds
	position += velocity * delta_seconds
	if not earth_walls.is_empty():
		var allowed := slide_walls(previous_position, position)
		if position.x != allowed.x:
			velocity.x = 0
		if position.z != allowed.z:
			velocity.z = 0
		position = allowed
	if position.y < PLAYGROUND_GROUND_HEIGHT_M:
		position.y = PLAYGROUND_GROUND_HEIGHT_M
		velocity.y = 0.0

	next["position"] = {"x": position.x, "y": position.y, "z": position.z}
	next["velocity"] = {"x": velocity.x, "y": velocity.y, "z": velocity.z}
	if earth_floor != null:
		project_excavation(record, next, payload, delta_seconds)
		position = Vector3(next.position.x, next.position.y, next.position.z)
		velocity = Vector3(next.velocity.x, next.velocity.y, next.velocity.z)
	next["orientation_yaw"] = look_yaw
	next["last_input_sequence"] = input_sequence
	var changed: bool = (
		not position.is_equal_approx(previous_position)
		or not velocity.is_equal_approx(previous_velocity)
		or not is_equal_approx(look_yaw, previous_yaw)
		or int(next.get("last_input_sequence", 0)) != previous_sequence
	)
	if changed:
		next["state_revision"] = int(next.get("state_revision", 0)) + 1
	return _success({
		"player": next,
		"changed": changed,
		"server_simulation": {
			"delta_seconds": delta_seconds,
			"look_pitch": look_pitch,
			"grounded": position.y <= PLAYGROUND_GROUND_HEIGHT_M + PLAYGROUND_GROUND_EPSILON_M and (earth_floor == null or is_zero_approx(velocity.y)),
			"fixed_tick": not require_new_sequence,
		},
	})

func apply_authoritative_state(previous_state: Dictionary, candidate_state: Dictionary, delta_seconds: float) -> Dictionary:
	if delta_seconds <= 0.0 or delta_seconds > MAX_MOVEMENT_DELTA_SECONDS or is_nan(delta_seconds) or is_inf(delta_seconds):
		return _failure("INVALID_MOVEMENT_DELTA")
	var validation := StateCodec.validate_player_state(candidate_state)
	if not bool(validation.get("success", false)):
		return _failure(String(validation.get("error_code", "INVALID_PLAYER_STATE")))
	var candidate := StateCodec.normalize_player_state(candidate_state)
	if not _is_new_input_sequence(
		int(candidate.get("last_input_sequence", 0)),
		int(previous_state.get("last_input_sequence", 0))
	):
		return _failure("DUPLICATE_INPUT_SEQUENCE")
	var velocity := StateCodec.player_velocity(candidate)
	if velocity.length() > MAX_PLAYER_SPEED_MPS:
		return _failure("PLAYER_SPEED_LIMIT_EXCEEDED")
	var maximum_displacement := MAX_PLAYER_SPEED_MPS * delta_seconds + MOVEMENT_DISTANCE_ALLOWANCE_M
	if StateCodec.player_position(candidate).distance_to(StateCodec.player_position(previous_state)) > maximum_displacement:
		return _failure("PLAYER_MOVEMENT_LIMIT_EXCEEDED")
	if StateCodec.player_interaction_position(candidate).distance_to(StateCodec.player_interaction_position(previous_state)) > maximum_displacement:
		return _failure("PLAYER_MOVEMENT_LIMIT_EXCEEDED")
	return _success({"player_state": candidate})

func get_report() -> Dictionary:
	return {
		"schema": SCHEMA,
		"playground_authority": "SERVER_SIMULATED_INPUT_INTENT",
		"walk_speed_mps": PLAYGROUND_WALK_SPEED_MPS,
		"run_speed_mps": PLAYGROUND_RUN_SPEED_MPS,
		"gravity_mps2": _gravity_mps2,
		"jump_speed_mps": PLAYGROUND_JUMP_SPEED_MPS,
	}

func _is_new_input_sequence(candidate: int, reference: int) -> bool:
	return InputSequence.is_valid(candidate) and InputSequence.is_newer(candidate, reference)

func _canonical_zero(value: float) -> float:
	return 0.0 if absf(value) < NUMERICAL_ZERO_EPSILON else value


func _finite(value: float) -> bool:
	return not is_nan(value) and not is_inf(value)

func _success(details: Dictionary = {}) -> Dictionary:
	return {"success": true, "error_code": "", "details": details.duplicate(true)}

func _failure(error_code: String) -> Dictionary:
	return {"success": false, "error_code": error_code, "details": {}}
