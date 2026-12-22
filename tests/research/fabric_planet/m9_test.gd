extends SceneTree
const View = preload("res://scripts/research/fabric_planet/m9_range.gd")
const Tower = View.Tower
var errors := 0
var checks := 0
var scene: View


func _initialize() -> void:
	call_deferred("run")


func check(ok: bool,why: String) -> void:
	checks += 1
	if not ok:
		push_error(why)
		errors += 1


func verify(t: Tower) -> void:
	check(absf(t.balance())<0.001,"mass balance")
	check(not t.busy() and t._watch.is_empty(),"sleep")
	for g in t.debris.parked:
		check(g.body is StaticBody3D and g.body.position.is_finite(),"parked shape")
	for e in t.events:
		check(e.speed>=Tower.MIN_SPEED and is_equal_approx(e.joules,Tower.WORK_SHARE*e.kg*e.speed*e.speed/2),"work")
	for event in t.history:
		if event.cause=="impact":
			var found := false
			for e in t.events:
				if e.floor==event.floor and e.tick==event.tick and e.shot==event.shot:
					found = true
			check(found and event.joules>0 and event.ratio>1,"failure requires actual contact")


func wait_idle() -> void:
	for i in 1800:
		await physics_frame
		if not scene._busy():
			break
	check(not scene._busy(),"settling timeout")


# Physical plate, independent of projectile logic. At near-zero height
# we test a bearing with only 1% spare capacity under sustained weight.
func plate(height: float,weight_only: bool) -> void:
	scene.reset(false)
	var t := scene.towers[1]
	if weight_only:
		var w := t.walls[8]
		w.strength = w.force*1.01/w.area
	var slab := AABB(Vector3(-1,0,-1),Vector3(2,0.24,2))
	t.stock += slab.get_volume()*2400
	t._queue([slab],Transform3D(Basis.IDENTITY,Vector3(0,5*Tower.HEIGHT+height,0)),Vector3.ZERO,Vector3.ZERO)
	scene.schedule.wake(t)
	await wait_idle()
	check(t.hits==0,"no scripted strike")
	if weight_only:
		check(not t.history.is_empty() and t.history.front().cause=="weight","dead load")
		check(t.history.front().tick>=12,"rest debounce")
	else:
		check(not t.history.is_empty() and t.history.front().cause=="impact","falling slab")
		check(t.events.front().floor==5 and t.events.front().kg>2000,"plate reached roof")
	verify(t)
	print("PLATE ",height," ",t.history)


func run() -> void:
	scene = View.new()
	root.add_child(scene)
	await physics_frame
	var a := scene.towers[0]
	var b := scene.towers[1]
	check(is_equal_approx(a.stock,b.stock) and is_equal_approx(b.stock,232362.7518),"same mass")
	check(a.layer!=b.layer and not a.secondary and b.secondary,"control")
	check(b.ends.size()==10 and b.walls.size()==10 and b.decks.size()==5,"blueprint")
	for wall in b.walls:
		check(wall.ratio<1.0 and wall.ratio>0,"initial support")
	for g in b.ends.values():
		check(is_equal_approx(absf(g.body.position.x),3.1),"gable seat")
	check(absf((b.walls[0].force+b.walls[1].force)/9.81+b.ends[0].kg+b.ends[2].kg-b.stock)<0.001,"reactions")
	for stage in 3:
		scene._guide()
		await wait_idle()
		check(a.hits==stage+1 and b.hits==stage+1,"paired shot")
		check(is_equal_approx(a.walls[8].slab.mass,b.walls[8].slab.mass),"identical primary damage")
		if stage<2:
			check(not b.deck_losses and not a.deck_losses,"premature collapse")
	check(a.deck_losses==1 and a.damage.is_empty() and a.contacts>0,"control")
	check(b.history.size()>=3 and b.deck_losses==b.history.size(),"multi-level cascade")
	var prior := -1
	for i in b.history.size():
		var e: Dictionary = b.history[i]
		check(e.floor==5-i and e.tick>prior and e.shot==3,"descending order")
		prior = e.tick
	verify(a)
	verify(b)
	var visits := scene.schedule.visits
	for i in 30000:
		scene.schedule.step(1.0/60)
	check(scene.schedule.visits==visits,"idle work")
	print("PAIRED ",scene.status)
	await plate(0.01,true)
	await plate(2.0,false)
	scene.reset(false)
	var t := scene.towers[1]
	# Ordinary support safely carries the same slow plate, even after
	# a subsequent weak strike. No contact work from resting bodies.
	var ballast := AABB(Vector3(-1,0,-1),Vector3(2,0.24,2))
	t.stock += ballast.get_volume()*2400
	t._queue([ballast],Transform3D(Basis.IDENTITY,Vector3(0,5*Tower.HEIGHT+0.01,0)),Vector3.ZERO,Vector3.ZERO)
	scene.schedule.wake(t)
	await wait_idle()
	check(t.contacts==0 and t._standing.has(4) and not t.deck_losses,"safe static contact")
	var supported := t.walls[8].force-t.walls[8].slab.mass*9.81
	check(absf(supported-(Tower.DECK_KG+2304.0)*9.81/2)<1,"reaction from parked plate")
	check(t.impact(8,Vector2(3,1),24),"weak hit")
	scene.schedule.wake(t)
	await wait_idle()
	print("BALLAST above ",supported," after ",t.walls[8].force-t.walls[8].slab.mass*9.81," kg ",t._standing)
	check(is_equal_approx(supported,t.walls[8].force-t.walls[8].slab.mass*9.81),"parked load retained")
	check(t.impact(0,Vector2(3,0.66),24192),"base damage")
	scene.schedule.wake(t)
	await wait_idle()
	if t.decks.has(0):
		check(t.impact(0,Vector2(0.46,0.95),24192),"base pier")
		scene.schedule.wake(t)
		await wait_idle()
	check(t.decks.is_empty() and t.history.size()==1,"direct upward loss")
	for g in t.debris.parked:
		check(g.body.position.y<5*Tower.HEIGHT,"released parked load")
	verify(t)
	print("M9_TEST ",checks," errors ",errors)
	quit(int(errors>0))
