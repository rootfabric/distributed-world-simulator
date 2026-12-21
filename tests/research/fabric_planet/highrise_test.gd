extends SceneTree
const View = preload("res://scripts/research/fabric_planet/highrise_range.gd")
const Tower = View.Tower
var checks := 0
var errors := 0


func _initialize() -> void:
	call_deferred("run")


func check(ok: bool,why: String) -> void:
	checks += 1
	if not ok:
		push_error(why)
		errors += 1


func run() -> void:
	var v := View.new()
	root.add_child(v)
	await physics_frame
	for n in Tower.HEIGHTS:
		v._select_size(n)
		await physics_frame
		var t := v.tower
		check(t.decks.size()==n and t.ends.size()==2*n and t.walls.size()==2*n,"blueprint")
		check(absf(t.stock-(46683.351*n-1054.0032))<0.001 and absf(t.balance())<0.001,"stock")
		check(is_equal_approx(t.decks[n-1].position.y+Tower.THICK/2,n*Tower.HEIGHT),"roof height")
		check(absf((t.walls[0].force+t.walls[1].force)/9.81+t.ends[0].kg+t.ends[2].kg-t.stock)<0.001,"support reactions")
		for wall in t.walls:
			check(wall.ratio>0 and wall.ratio<1,"initial overload")
		for i in [0,n/2,n-1]:
			var p := t.walls[2*i].to_global(Vector3(3,0.66,0.3))
			check(v._pick(v.camera.unproject_position(p)) and v.selected==i*2 and v.focus==i+1 and v.aim.distance_to(Vector2(3,0.66))<0.001,"overview targeting")
			check(v._pick(v.close_cam.unproject_position(p)+View.DETAIL.position) and v.selected==i*2 and v.aim.distance_to(Vector2(3,0.66))<0.001,"detail targeting")
		check(t.impact(0,Tower.GUIDED[0],24192),"base strike")
		check(t.deck_losses==n and t.history.size()==1,"direct loss")
		check(absf(t.balance())<0.001,"queued mass")
		v.schedule.wake(t)
		await physics_frame
		await physics_frame
		check(t.debris.active.size()>n*6 and absf(t.balance())<0.001,"moving mass")
	v._select_size(10)
	v._sequence(false)
	for i in 2000:
		await physics_frame
		if not v.auto:
			break
	check(not v._busy() and not v.auto and v.tower.debris.baked==1,"handoff")
	check(v.tower.compacted>0 and v.tower._watch.is_empty(),"partial compaction")
	for g in v.tower.debris.parked:
		check(g.body is StaticBody3D and g.body.position.y> -0.1,"static above ground")
	var old := v.schedule.visits
	for i in 30000:
		v.schedule.step(1.0/60)
	check(old==v.schedule.visits,"idle work")
	v.reset(false)
	check(not v.tower.hits and not v._busy() and v.tower.decks.size()==10,"reset")
	# A small supported plate is parked while another body is still
	# moving. Its weight must neither vanish nor count twice.
	var load_case := v.tower
	load_case._fail(18,"shot",0.0,0.0)
	load_case.step(1.0/60)
	var cargo := AABB(Vector3(-1,0,-1),Vector3(2,0.24,2))
	load_case.stock += 2304.0
	load_case._queue([cargo],Transform3D(Basis.IDENTITY,Vector3(0,9*Tower.HEIGHT+0.01,0)),Vector3.ZERO,Vector3.ZERO)
	load_case.step(1.0/60)
	var g: Dictionary = load_case.debris.active.back()
	var trapped: Dictionary = load_case.debris.active[0]
	trapped.touch = 1
	trapped.body.angular_velocity = Vector3.UP*1.2
	trapped.body.linear_velocity = Vector3.ZERO
	for j in 119:
		load_case._compact()
	check(load_case.debris.parked.is_empty(),"jitter window too short")
	load_case._compact()
	check(load_case.debris.parked.size()==1,"bounded pose ignored")
	g.seat = 8
	g.age = 12
	g.touch = 1
	g.still = 48
	g.origin = g.body.position
	g.rotation = g.body.quaternion
	load_case._transfer()
	var force := load_case.walls[16].force
	load_case._compact()
	load_case._transfer()
	check(load_case._parked.has(8) and is_equal_approx(load_case._parked[8].x,1152.0),"carry load")
	check(is_equal_approx(load_case.walls[16].force,force),"reaction stable")
	load_case._fail(16,"shot",0.0,0.0)
	check(not load_case._parked.has(8) and not load_case.debris.parked.has(g),"unpark")
	check(absf(load_case.balance())<0.001 and load_case._watch.size()==load_case.debris.active.size(),"wake balance")
	print("HIGHRISE_TEST ",checks," errors ",errors)
	quit(int(errors>0))
