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
	print("HIGHRISE_TEST ",checks," errors ",errors)
	quit(int(errors>0))
