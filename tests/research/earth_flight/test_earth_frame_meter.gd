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
	var server := Meter.new()
	server.tick(0,100)
	server.tick(250000,102)
	server.tick(500000,104)
	check(server.sample.fps==4 and server.sample.steps_hz==8,"catch-up steps vs frames")
	var stream := Meter.Stream.new()
	check(stream.read(0).age_ms==-1,"no world frame yet")
	stream.record("GAMEPLAY_SNAPSHOT",20)
	stream.record("COMPACT_GAMEPLAY_SNAPSHOT",70)
	stream.record("GAMEPLAY_DELTA",120)
	stream.record("EARTH_LOOSE",180)
	check(stream.read(200).hz==3 and stream.read(200).age_ms==80,"world only")
	check(stream.read(1120).hz==0 and stream.read(1120).age_ms==1000,"stalled stream")
	check(stream.read(1120).gap_ms==1000,"live gap includes wait")
	stream.record("GAMEPLAY_DELTA",1130)
	check(stream.read(1140).gap_ms==1010,"retain maximum gap")
	stream.record("GAMEPLAY_DELTA",6100)
	stream.record("GAMEPLAY_DELTA",6200)
	for i in range(1,51):
		stream.record("GAMEPLAY_DELTA",6200+i*100)
	check(stream.read(11200).gap_ms==100,"old gap expires")
	_check_movement()
	_check_camera()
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
	check(motion.present(start,{},1,0.02)==start,"immediate start")
	var raw := pose(-0.06,2)
	var shown := motion.present(raw,{},2,0.02)
	check(shown.position.x>0 and shown.position.x<=0.04,"jitter")
	check(raw==pose(-0.06,2) and shown.position.y==1.0,"preserve source and altitude")
	# Stopping or turning used to snap to an out-of-date network pose.
	var stopped := motion.present(pose(0.2,0),{},3,0.01)
	check(stopped.position.x > shown.position.x and stopped.position.x < 0.06,"soft stop")
	var reverse := motion.present(pose(0.16,-2),{},3,0.01)
	check(reverse.position.x < shown.position.x,"reverse follows input in the same draw")
	var jump := pose(99,-2)
	check(motion.present(jump,{},3,0.01)==jump,"teleport")
	var snap := pose(99.2,-2)
	check(motion.present(snap,{"hard_corrections":1},4,0.01)==snap,"hard correction")
	var later := pose(99.1,-2)
	check(motion.present(later,{"hard_corrections":1},5,0.3)==later,"pause")
	var straight := Motion.new()
	for i in range(100):
		var p := pose(0.04*i,2)
		if i>0:
			straight.present(pose(0.04*(i-1),2),{},i,0.02)
		check(straight.present(p,{},i,0.02)==p,"duplicate snapshot before regular step")
	var turn := Motion.new()
	var timing := {"fixed_delta_seconds":1.0/60}
	var initial := pose(1,6)
	turn.present(initial,timing,0,1.0/60)
	var bent := pose(0.91,5.9)
	bent.velocity.z = -1.0
	bent.position.y = 1.2
	var step := turn.present(bent,timing,1,1.0/60)
	check(step.position.x > 1.06 and step.position.z < 0,"move through negative rebase on turn")
	check(step.position.y == 1.2 and bent.position.x == 0.91,"vertical channel and input unchanged")
	var rest := pose(1.02,0)
	for frame in range(2,62):
		var next := turn.present(rest,timing,frame,1.0/60)
		check(next.position.x <= step.position.x and next.position.x >= rest.position.x,"no stop oscillation")
		step = next
	check(step == rest,"settles exactly")
	check(turn.present(initial,timing,66,1.0/60) == initial,"gap in presentation")
	var capped := Motion.new()
	var moving := pose(1,6)
	capped.present(moving,{},1,1.0/60)
	for frame in range(2,42):
		check(capped.present(moving,{"prediction_capped":true},frame,1.0/60) == moving,
			"no camera drift while waiting for server")
	var remaining := pose(1.06,6)
	var finish := capped.present(remaining,{"prediction_capped":true},42,1.0/60)
	check(finish.position.x > 1.05 and finish.position.x <= 1.06,"finish remaining partial step")
	var brake := Motion.new()
	brake.present(moving,{},1,1.0/60)
	var pending := {"prediction_tick":88,"last_authoritative_tick":82}
	for frame in range(2,7):
		pending.prediction_tick += 1
		var held := brake.present(pose(1.1,0),pending,frame,1.0/60)
		check(is_equal_approx(held.position.x,1.0),"do not spend unconfirmed stop step")
	pending.last_authoritative_tick = 90
	pending.visual_offset_m = 0.06
	check(brake.present(pose(1.06,0),pending,7,1.0/60).position.x == 1.0,"wait for residual decay")
	pending.visual_offset_m = 0.0
	check(brake.present(pose(1.0,0),pending,8,1.0/60).position.x == 1.0,"no backward stop step")
	check(brake.present(pose(1.1,0),pending,9,1.0/60).position.x > 1.0,"confirmed stop correction")
	print("EARTH_FRAME_METER failures=",failures)
	quit(int(failures>0))


func _check_camera() -> void:
	var camera := Meter.Walk.new()
	var speed := Vector2(4.,0.)
	camera.sample(0,.02,Vector2.ZERO,Vector2.ZERO,speed)
	camera.sample(25,.025,speed*.025,speed*.025,speed)
	camera.sample(40,.015,speed*.04,speed*.04,speed)
	check(camera.read(40).step_error_cm==0.,"constant velocity across unequal frames")
	camera.sample(65,.025,speed*.04,speed*.065,speed)
	var stall := camera.read(65)
	check(is_equal_approx(stall.origin_gap_cm,10.) and is_equal_approx(stall.step_error_cm,10.),
		"previous frame origin stalls the visible step")
	camera.sample(90,.025,speed*.09,speed*.09,speed)
	check(is_equal_approx(camera.read(90).step_error_cm,10.),"catch-up after stale origin")
	camera.sample(110,.02,Vector2.ONE,Vector2.ONE,Vector2.ZERO)
	check(is_equal_approx(camera.read(110).step_error_cm,10.),"stop is not steady motion")
	camera.sample(5110,.02,Vector2.ONE,Vector2.ONE,speed)
	check(camera.read(5110).step_error_cm<0.,"old camera samples expire")
	camera.sample(5120,.01,Vector2.ONE,Vector2(200,0),speed)
	check(camera.read(5120).origin_gap_cm<0.,"outside the tangent range")


func _check_movement() -> void:
	var motion := Meter.Movement.new()
	motion.queued(1,100)
	motion.queued(2,120)
	motion.queued(2,130)
	motion.reconcile(2,{"correction_mode":"FAST","prediction_error_m":.217},205)
	var seen := motion.read(211)
	check(seen.ack_ms==85 and seen.waiting_ms==0,"time exact ACK once, skip compacted inputs")
	check(is_equal_approx(seen.correction_cm,21.7),"peak prediction correction")
	motion.queued(3,220)
	motion.reconcile(3,{"stale_snapshot":true},260)
	check(motion.read(380).waiting_ms==160,"stale snapshot cannot acknowledge input")
	motion.reconcile(4,{},400)
	check(motion.read(410).ack_ms==85 and motion.read(410).waiting_ms==0,"no invented ACK for skipped sequence")
	var walk := {"move_x":1,"move_z":0,"jump_pressed":false}
	motion.prediction(true,{"move_x":0,"move_z":0,"jump_pressed":false})
	check(motion.stops==0,"standing still is not an interrupted walk")
	for i in 20:
		motion.prediction(true,walk)
	check(motion.stops==1 and motion.capped,"one continuous prediction pause")
	motion.prediction(false,walk)
	motion.prediction(true,walk)
	check(motion.stops==2,"second prediction pause")
	check(motion.read(5210).correction_cm==0 and motion.read(5210).ack_ms==-1,"old samples expire")
	motion.queued(2147483647,5300)
	motion.queued(1,5350)
	motion.reconcile(1,{},5400)
	check(motion.read(5400).ack_ms==50 and motion.order.is_empty(),"sequence wraps")
	for seq in range(2,502):
		motion.queued(seq,5400+seq)
	check(motion.pending.size()==256 and motion.order.size()==256,"bounded input history")
