extends RefCounted
## Smooth only the local visual pose during steady movement. Snapshots may
## rebase several prediction ticks between two draws, even at a steady FPS.
const MAX_OFFSET_M := 0.10
const RESET_DISTANCE_M := 0.40
var _shown := Vector2.ZERO
var _speed := Vector2.ZERO
var _frame := -1
var _origin := Vector2.ZERO
var _hard := -1


func present(state: Dictionary, report: Dictionary, frame: int, dt: float) -> Dictionary:
	if not state.get("position") is Dictionary or not state.get("velocity") is Dictionary:
		_frame = -1
		return state
	var pos: Dictionary = state.position
	var vel: Dictionary = state.velocity
	var target := Vector2(pos.x,pos.z)
	var speed := Vector2(vel.x,vel.z)
	var consecutive := frame==_frame or frame==_frame+1
	if frame!=_frame:
		_origin = _shown
	var hard := int(report.get("hard_corrections",0))
	var steady := (_frame>=0 and consecutive and dt>0 and dt<0.1 and _hard==hard
		and not speed.is_zero_approx() and speed.is_equal_approx(_speed))
	_frame = frame
	_speed = speed
	_hard = hard
	# A snapshot and local input can both publish during one draw. Always
	# integrate from the previous frame, never from the intermediate pose.
	var offset := _origin+speed*dt-target
	if not steady or offset.length_squared()>RESET_DISTANCE_M*RESET_DISTANCE_M:
		_shown = target
		_origin = target-speed*dt
		return state
	if offset.length_squared()<0.000001:
		_shown = target
		return state
	_shown = target+(offset*exp(-10.0*dt)).limit_length(MAX_OFFSET_M)
	var result := state.duplicate()
	result.position = pos.duplicate()
	result.position.x = _shown.x
	result.position.z = _shown.y
	return result
