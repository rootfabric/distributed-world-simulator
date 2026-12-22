extends SceneTree
const Scene = preload("res://scripts/research/fabric_planet/building_range.gd")
var scene: Scene
var checks := 0
var errors := 0


func _initialize() -> void:
	call_deferred("run")


func check(ok: bool,why: String) -> void:
	checks += 1
	if not ok:
		errors += 1
		print("FAIL ",why)


func click(i: int,at := Vector2(3,0.66),lane := 1) -> void:
	var e := InputEventMouseButton.new()
	e.button_index = MOUSE_BUTTON_LEFT
	e.pressed = true
	e.position = scene.camera.unproject_position(scene.models[lane].walls[i].to_global(Vector3(at.x,at.y,0.3)))
	scene._input(e)


func key(code: Key) -> void:
	var e := InputEventKey.new()
	e.pressed = true
	e.keycode = code
	scene._input(e)


func settle() -> void:
	for tick in 2100:
		if not scene._busy():
			break
		await physics_frame
		for b in scene.models:
			check(absf(b.balance())<0.001,"moving mass")
	check(not scene._busy() and scene.flights.is_empty(),"settle")
	for b in scene.models:
		check(absf(b.balance())<0.001 and b._watch.is_empty(),"idle mass and contacts")
	check(scene.shots==scene.launched,"every launch resolved")


func run() -> void:
	scene = Scene.new()
	root.add_child(scene)
	await physics_frame
	# First pair in flight together, then two more during fragment motion.
	var attempts := [0,3,16,22]
	var arrivals := []
	for tick in 36:
		if tick in attempts:
			var n := attempts.find(tick)
			if n>=2:
				check(not scene.schedule.active.is_empty(),"debris still active")
			click(8-2*n)
			check(scene.launched==n+1,"immediate launch")
		var previous := scene.shots
		var visits := scene.schedule.visits
		var moving := not scene.schedule.active.is_empty()
		await physics_frame
		if moving:
			check(scene.schedule.visits>visits,"scheduler still advances")
		if previous!=scene.shots:
			arrivals.append(tick+1)
	check(arrivals==[12,15,28,34],"constant flight time")
	print("clicks ",attempts," arrivals ",arrivals)
	await settle()
	for b in scene.models:
		check(b.hits==4,"four valid targets")

	# Manual takeover while the scripted trial is waiting for its first shot.
	key(KEY_D)
	click(8)
	check(not scene.auto and scene.flights.size()==1,"takeover")
	key(KEY_2)
	key(KEY_F)
	click(7)
	check(scene.flights.size()==2,"rear launch")
	if scene.flights.size()==2:
		for n in 2:
			check(scene.flights[n].wall==8-n and scene.flights[n].energy==Scene.ENERGIES[n],"frozen target and energy")
	await settle()
	check(scene.shots==2,"demo did not resume")

	# The first round removes the concrete bearing. Later rounds must not
	# duplicate it, even when several arrive on the same tick.
	key(KEY_H)
	key(KEY_1)
	for n in 3:
		click(0)
	for tick in 14:
		await physics_frame
	check(scene.shots==3 and scene.home.deck_losses==5 and scene.home.hits==1,"same-tick bearing loss")
	check(scene.home.busy(),"collapse in progress")
	var steel := scene.models[2]
	var before := steel.hits
	var panel := steel.walls[0].slab
	check(before==2 and panel.surface(panel.cell(Vector2(3,0.66)))==0,"third shot traverses torn steel")
	click(0,Vector2(0.46,0.95),2)
	check(scene.launched==4,"click on remaining samples during collapse")
	await settle()
	check(steel.hits==before+1,"steel still accepts impacts")

	key(KEY_H)
	key(KEY_SPACE)
	key(KEY_SPACE)
	check(scene.launched==2 and scene.stage==2,"manual steps overlap")
	key(KEY_3)
	check(scene.floors==3 and scene.launched==0 and not scene._busy(),"height resets flights")
	for n in Scene.MAX_FLIGHTS+1:
		click(4)
	check(scene.launched==Scene.MAX_FLIGHTS,"bounded flight pool")
	key(KEY_H)
	for group in scene.available:
		for ball in group:
			check(not ball.visible,"no orphan visual")
	for tick in 16:
		await physics_frame
	check(scene.shots==0 and scene.home.hits==0,"no delayed impacts after reset")
	print("BUILDING_FIRE checks=",checks," failures=",errors)
	scene.free()
	quit(1 if errors else 0)
