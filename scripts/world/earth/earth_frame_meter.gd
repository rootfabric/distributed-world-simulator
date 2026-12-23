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


# Client clock only. Cube pages, telemetry and command replies do not count
# as world updates and cannot conceal an interruption in the movement stream.
class Stream:
	var stamps: Array[int] = []
	var last_ms := -1

	func record(kind: String,now: int) -> void:
		if kind in ["GAMEPLAY_SNAPSHOT","COMPACT_GAMEPLAY_SNAPSHOT","GAMEPLAY_DELTA"]:
			last_ms = now
			stamps.append(now)
			if stamps.size()>128:
				stamps.pop_front()

	func read(now: int,boundary = null,peer := "") -> Dictionary:
		while not stamps.is_empty() and stamps.front()<=now-1000:
			stamps.pop_front()
		var runtime: Dictionary = boundary.get_snapshot().get("port_runtime",{}) if boundary!=null else {}
		var stats: Dictionary = runtime.get("delegate",runtime).get("peer_statistics",{}).get(peer,{})
		return {"hz":stamps.size(),"age_ms":now-last_ms if last_ms>=0 else -1,
			"rtt_ms":int(stats.get("rtt_ms",-1))}
