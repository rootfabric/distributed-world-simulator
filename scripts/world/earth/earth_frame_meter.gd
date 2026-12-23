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


func tick(now_us: int) -> bool:
	if _last<0:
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
