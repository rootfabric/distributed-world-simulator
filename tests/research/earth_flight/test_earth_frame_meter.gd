extends SceneTree

const Meter = preload("res://scripts/world/earth/earth_frame_meter.gd")
const Motion = preload("res://scripts/world/earth/earth_local_motion.gd")
var failures := 0


func check(ok: bool,label: String) -> void:
	if not ok:
		failures += 1
		print("FAIL ",label)


func pose(x: float,speed: float) -> Dictionary:
	return {"position":{"x":x,"y":1.0,"z":0.0},"velocity":{"x":speed,"z":0.0}}


func _initialize() -> void:
	var clock := Meter.new()
	check(not clock.tick(0),"first frame")
	for i in range(1,21):
		check(not clock.tick(i*20000),"partial window")
	check(clock.tick(500000) and clock.sample=={"fps":42,"peak_ms":100},"real stall")
	for i in range(1,51):
		clock.tick(500000+i*10000)
	check(clock.sample=={"fps":100,"peak_ms":100},"retain last peak")
	for i in range(1,51):
		clock.tick(1000000+i*10000)
	check(clock.sample.peak_ms==10,"expired peak")
	var buildings := {"houses":[{"moving":[{"ids":[1,2]}],"rest":[{}]}],
		"towers":{"models":[{"debris":{"active":[{}],"parked":[{},{}]}}]}}
	var report := clock.server_sample(buildings)
	check(report.moving==3 and report.parked==3,"groups vs pieces")
	var motion := Motion.new()
	var start := pose(0,2)
	check(motion.present(start,{},0)==start,"immediate start")
	var raw := pose(-0.06,2)
	var shown := motion.present(raw,{},20000)
	check(shown.position.x>0 and shown.position.x<=0.04,"jitter")
	check(raw==pose(-0.06,2) and shown.position.y==1.0,"preserve source and altitude")
	for row in [[0.2,0],[0.16,-2],[99,-2]]:
		var next := pose(row[0],row[1])
		check(motion.present(next,{},30000)==next,"stop, reverse, teleport")
	var snap := pose(99.2,-2)
	check(motion.present(snap,{"hard_corrections":1},40000)==snap,"hard correction")
	var later := pose(99.1,-2)
	check(motion.present(later,{"hard_corrections":1},340000)==later,"pause")
	print("EARTH_FRAME_METER failures=",failures)
	quit(int(failures>0))
