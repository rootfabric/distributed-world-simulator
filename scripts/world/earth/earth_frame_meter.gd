extends RefCounted
## Use real intervals between process callbacks. Engine delta may be capped
## during stalls and several physics steps can run per process frame.
const WINDOW_US := 500000
const STALE_MS := 2000
var sample := {}
var _last := -1
var _start := 0
var _frames := 0
var _worst := 0
var _previous_peak := 0
var _steps := -1


func tick(now_us: int,completed: int = -1) -> bool:
	if _last<0:
		_steps = completed
		_start = now_us
		_last = now_us
		return false
	_worst = maxi(_worst,now_us-_last)
	_last = now_us
	_frames += 1
	var elapsed := now_us-_start
	if elapsed<WINDOW_US:
		return false
	# Retain a spike for a second, so a single missed packet won't hide it.
	sample = {"fps":roundi(_frames*1000000.0/elapsed),
		"peak_ms":roundi(maxi(_worst,_previous_peak)/1000.0)}
	if _steps>=0 and completed>=_steps:
		sample["steps_hz"] = roundi((completed-_steps)*1000000.0/elapsed)
	_steps = completed
	_previous_peak = _worst
	_frames = 0
	_worst = 0
	_start = now_us
	return true


func server_sample(buildings) -> Dictionary:
	var moving := 0
	var parked := 0
	for house in buildings.houses:
		for group in house.moving:
			moving += group.ids.size()
		parked += house.rest.size()
	for tower in buildings.towers.models:
		moving += tower.debris.active.size()
		parked += tower.debris.parked.size()
	return {"fps":sample.fps,"peak_ms":sample.peak_ms,
		"active_bodies":int(Performance.get_monitor(Performance.PHYSICS_3D_ACTIVE_OBJECTS)),
		"moving":moving,"parked":parked}


# Five-second rolling maxima. Keep only samples that can still win.
class Peak:
	var rows := []

	func add(now: int,value: float) -> void:
		while not rows.is_empty() and rows.back()[1]<=value:
			rows.pop_back()
		rows.append([now,value])
		read(now)

	func read(now: int) -> float:
		while not rows.is_empty() and now-rows.front()[0]>=5000:
			rows.pop_front()
		return rows.front()[1] if not rows.is_empty() else 0.


# Sample the rendered observer once per draw, not once per network event.
# In the range, horizontal camera coordinates match the local tangent plane.
class Walk:
	var step := Peak.new()
	var alignment := Peak.new()
	var last := -1
	var previous := Vector2.ZERO
	var speed := Vector2.ZERO
	var trace := OS.get_environment("DWS_EARTH_MOTION_TRACE")=="1"

	func reset() -> void:
		if last>=0:
			step.rows.clear()
			alignment.rows.clear()
			last = -1

	func sample(now: int,dt: float,eye: Vector2,shown: Vector2,velocity: Vector2) -> void:
		# Farther away, curvature makes a tangent-plane comparison misleading.
		if shown.length_squared()>150.*150.:
			reset()
			return
		alignment.add(now,eye.distance_to(shown)*100.)
		if last>=0 and now-last<100 and dt>0. and dt<.1 and velocity.length_squared()>.01 and velocity.is_equal_approx(speed):
			step.add(now,(eye-previous-velocity*dt).length()*100.)
		if trace and not velocity.is_zero_approx():
			print("[earth-walk] ",JSON.stringify({"x":eye.x,"z":eye.y,"dt":dt,"ms":now,
				"sx":shown.x,"sz":shown.y,"vx":velocity.x,"vz":velocity.y}))
		last = now
		speed = velocity
		previous = eye

	func read(now: int) -> Dictionary:
		var peak := step.read(now)
		var gap := alignment.read(now)
		return {"step_error_cm":snappedf(peak,.1) if not step.rows.is_empty() else -1.,
			"origin_gap_cm":snappedf(gap,.01) if not alignment.rows.is_empty() else -1.}


# The server can compact inputs. Time only the exact sequence confirmed
# in the authoritative player state, never a skipped sequence or a retry.
class Movement:
	const Sequence = preload("res://scripts/network/simulation/input_sequence.gd")
	var pending := {}
	var order: Array[int] = []
	var ack_ms := -1
	var ack_at := -1
	var ack_peak := Peak.new()
	var correction := Peak.new()
	var stops := 0
	var capped := false

	func queued(seq: int,now: int) -> void:
		if pending.has(seq):
			return
		if order.size()>=256:
			pending.erase(order.pop_front())
		pending[seq] = now
		order.append(seq)

	func reconcile(seq: int,details: Dictionary,now: int) -> void:
		if details.get("stale_snapshot",false):
			return
		if details.get("correction_mode","NONE")!="NONE":
			correction.add(now,float(details.get("prediction_error_m",0.0))*100.)
		if pending.has(seq):
			ack_ms = now-int(pending[seq])
			ack_at = now
			ack_peak.add(now,ack_ms)
		while not order.is_empty() and (order.front()==seq or Sequence.is_newer(seq,order.front())):
			pending.erase(order.pop_front())

	func prediction(blocked: bool,intent: Dictionary) -> void:
		var moving: bool = intent.move_x!=0 or intent.move_z!=0 or intent.jump_pressed
		if blocked and moving and not capped:
			stops += 1
		capped = blocked and moving

	func read(now: int) -> Dictionary:
		return {"ack_ms":ack_ms if now-ack_at<2000 else -1,
			"ack_peak_ms":int(ack_peak.read(now)),
			"waiting_ms":0 if order.is_empty() else now-int(pending[order.front()]),
			"stops":stops,"capped":capped,"correction_cm":snappedf(correction.read(now),.1)}


# Client clock only. Cube pages, telemetry and command replies do not count
# as world updates and cannot conceal an interruption in the movement stream.
class Stream:
	var stamps: Array[int] = []
	var last_ms := -1
	var gaps := Peak.new()

	func record(kind: String,now: int) -> void:
		if kind in ["GAMEPLAY_SNAPSHOT","COMPACT_GAMEPLAY_SNAPSHOT","GAMEPLAY_DELTA"]:
			if last_ms>=0:
				gaps.add(now,now-last_ms)
			last_ms = now
			stamps.append(now)
			if stamps.size()>128:
				stamps.pop_front()

	func read(now: int,boundary = null,peer := "") -> Dictionary:
		while not stamps.is_empty() and stamps.front()<=now-1000:
			stamps.pop_front()
		var runtime: Dictionary = boundary.get_snapshot().get("port_runtime",{}) if boundary!=null else {}
		var stats: Dictionary = runtime.get("delegate",runtime).get("peer_statistics",{}).get(peer,{})
		var age := now-last_ms if last_ms>=0 else -1
		return {"hz":stamps.size(),"age_ms":age,
			"gap_ms":maxi(int(gaps.read(now)),age) if age>=0 else -1,
			"rtt_ms":int(stats.get("rtt_ms",-1))}
