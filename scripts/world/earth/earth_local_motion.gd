extends RefCounted
## The last published pose in a frame wins. Each publication uses the same
## previous draw, including snapshots arriving before a change of input.
const MAX_OFFSET_M := 0.24
const RESET_DISTANCE_M := 0.40
const MOVING_RESPONSE := 4.0
const STOP_RESPONSE := 10.0
var _shown := Vector2.ZERO
var _frame := -1
var _origin := Vector2.ZERO
var _hard := -1
var _reset_frame := false
var _stop_tick := -1
var _stop_frame := -1


func present(state: Dictionary, report: Dictionary, frame: int, dt: float, metres_per_x := 1.0) -> Dictionary:
	if not state.get("position") is Dictionary or not state.get("velocity") is Dictionary:
		_frame = -1
		return state
	var pos: Dictionary = state.position
	var vel: Dictionary = state.velocity
	var target := Vector2(pos.x, pos.z)
	var velocity := Vector2(vel.x, vel.z)
	# M3 velocities are tangent metres/sec, while the chart measures X on
	# a fixed parallel. Blend in physical metres, including reflected latitudes.
	if absf(metres_per_x) < .00001:
		_frame = -1
		return state
	var scale := Vector2(metres_per_x,1.)
	var hard := int(report.get("hard_corrections", 0))
	if frame != _frame:
		_origin = _shown
		_reset_frame = _frame < 0 or frame != _frame + 1
		_frame = frame
	_reset_frame = _reset_frame or _hard != hard or dt <= 0.0 or dt >= 0.1
	_hard = hard

	# The last movement tick may still be in flight. Wait for the stop
	# snapshot before consuming the small reserve, or the camera advances
	# into the unconfirmed step and then slides back as the offset decays.
	if _reset_frame or not velocity.is_zero_approx():
		_stop_tick = -1
	elif _stop_tick < 0:
		_stop_tick = int(report.get("prediction_tick", -1))
		_stop_frame = frame

	# Follow the new heading immediately. Damp only the discrepancy between
	# that step and the network pose, including the residual at zero speed.
	if report.get("prediction_capped", false) and dt > 0.0:
		# Consume any remaining fraction of a step, but do not advance
		# past the last predicted pose if the next snapshot is late.
		var ahead := ((target - _origin)*scale).dot(velocity.normalized())
		velocity = velocity.limit_length(maxf(ahead, 0.0) / dt)
	var offset := (_origin - target)*scale + velocity * dt
	if _reset_frame or offset.length_squared() > RESET_DISTANCE_M * RESET_DISTANCE_M:
		_shown = target
		return state
	var response := STOP_RESPONSE if velocity.is_zero_approx() else MOVING_RESPONSE
	# Leave one simulation step for a late stop acknowledgement. Blend it
	# in instead of delaying the response to the first movement input.
	var reserve := -velocity * float(report.get("fixed_delta_seconds", 0.0))
	var waiting := _stop_tick >= 0 and _stop_frame >= 0 and frame - _stop_frame < 10 and (
		int(report.get("last_authoritative_tick", _stop_tick)) < _stop_tick
		or float(report.get("visual_offset_m", 0.0)) > 0.005)
	if not waiting or offset.length_squared() > 0.12 * 0.12:
		_stop_frame = -1
		offset = reserve.lerp(offset, exp(-response * dt)).limit_length(MAX_OFFSET_M)
	if offset.length_squared() < 0.00000025:
		_shown = target
		return state
	_shown = target + offset/scale
	var result := state.duplicate()
	result.position = pos.duplicate()
	result.position.x = _shown.x
	result.position.z = _shown.y
	return result
