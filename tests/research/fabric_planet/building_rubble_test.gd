extends SceneTree
const Scene = preload("res://scripts/research/fabric_planet/building_range.gd")
const Tower = Scene.Tower
var scene: Scene
var errors := 0
var checks := 0


func _initialize() -> void:
	call_deferred("run")


func check(ok: bool,why: String) -> void:
	checks += 1
	if not ok:
		errors += 1
		print("FAIL ",why)


func click(pixel: Vector2) -> void:
	var e := InputEventMouseButton.new()
	e.pressed = true
	e.button_index = MOUSE_BUTTON_LEFT
	e.position = pixel
	var prior := scene.launched
	scene._input(e)
	check(scene.launched==prior+1,"launch")


func settle() -> void:
	for tick in 2100:
		if not scene._busy():
			break
		await physics_frame
		for b in scene.models:
			check(absf(b.balance())<0.001,"mass in motion")
			check(b._watch.size()==b.debris.active.size(),"tracked bodies")
	check(not scene._busy(),"settling")
	var old := scene.schedule.visits
	for tick in 10:
		await physics_frame
	check(old==scene.schedule.visits,"sleep")


func visible_piece(b: Tower) -> Vector2:
	var best := 0.0
	var target := Vector2.ZERO
	for i in b.debris.parked.size():
		var g: Dictionary = b.debris.parked[i]
		if g.kg<=best:
			continue
		for part in g.parts:
			var p := scene.camera.unproject_position(g.body.to_global(part.get_center()))
			var hit := scene._target_at(p)
			if hit.get("kind")=="parked" and hit.tower==b and hit.key==i:
				target = p
				best = g.kg
				break
	check(best>0,"visible rubble")
	return target


func falling(size: Vector3) -> void:
	scene.reset(false)
	var b := scene.models[1]
	var at := Vector3(5,6,4)
	b.stock += size.x*size.y*size.z*b.debris.density
	b._queue([AABB(-size/2,size)],Transform3D(Basis.IDENTITY,at),Vector3.ZERO,Vector3.ZERO)
	scene.schedule.wake(b)
	await physics_frame
	var pixel := scene.camera.unproject_position(at)
	check(scene._target_at(pixel).get("kind")=="active","moving target")
	click(pixel)
	await settle()
	if size.x>1:
		check(b.debris.splits==1 and b.debris.parked.size()==2,"falling piece split")
	else:
		check(b.debris.splits==0 and scene.local_hits==0,"falling piece left the ray")
		click(visible_piece(b))
		await settle()
		check(b.dust>0 and b.debris.parked.is_empty(),"small fragment accounted")


func stack() -> void:
	scene.reset(false)
	var b := scene.models[1]
	var size := Vector3(0.9,0.5,0.9)
	for n in 3:
		var pos := Vector3(5,0.25+n*0.5,4)
		b.stock += size.x*size.y*size.z*b.debris.density
		b._queue([AABB(-size/2,size)],Transform3D(Basis.IDENTITY,pos),Vector3.ZERO,Vector3.ZERO)
	scene.schedule.wake(b)
	await settle()
	check(b.debris.parked.size()==3,"settled stack")
	var p := scene.camera.unproject_position(Vector3(5,0.25,4))
	click(p)
	for tick in 13:
		await physics_frame
	print("STACK active=",b.debris.active.size()," parked=",b.debris.parked.size())
	check(b.debris.parked.is_empty() and b.debris.active.size()==4,"indirect supports wake")
	await settle()


func run() -> void:
	scene = Scene.new()
	root.add_child(scene)
	await physics_frame
	scene.top = false
	scene._guide()
	await settle()
	var b := scene.models[1]
	check(b.deck_losses==5,"five-storey rubble")
	for i in 3:
		var target := visible_piece(b)
		var before := b.debris.splits
		var untouched := scene.models[2].hits
		scene.power = i%2
		click(target)
		await settle()
		print("REHIT ",i+1," pixel=",target," splits=",b.debris.splits," parked=",b.debris.parked.size()," balance=",b.balance())
		check(b.debris.splits==before+1,"parked piece split")
		check(scene.models[2].hits==untouched,"independent lanes")
	var p := visible_piece(b)
	click(p)
	click(p)
	await settle()
	check(scene.shots==6,"burst resolved")
	scene.power = 0
	await stack()
	await falling(Vector3(2,1,1))
	await falling(Vector3(0.1,0.1,0.1))
	scene.reset(false)
	b = scene.models[1]
	scene.power = 0
	var rear := scene.camera.unproject_position(b.walls[0].to_global(Vector3(1.55,1.4,0.3)))
	var hit := scene._target_at(rear)
	check(hit.get("kind")=="wall" and hit.key==1,"window reveals rear")
	click(rear)
	await settle()
	check(b.walls[1].slab.revision==1 and b.walls[0].slab.revision==0,"rear damage")
	scene.reset(false)
	b = scene.models[1]
	scene.power = 1
	var roof := scene.camera.unproject_position(Vector3(0,b.HEIGHT*5,0))
	check(scene._target_at(roof).get("kind")=="deck","roof selected")
	click(roof)
	await settle()
	check(not b.decks.has(4),"roof released")
	scene.reset(false)
	b = scene.models[1]
	var side := scene.camera.unproject_position(Vector3(-3.18,1,1.5))
	check(scene._target_at(side).get("kind")=="end","end selected")
	click(side)
	await settle()
	check(b.ends.size()==9,"end released")
	click(Vector2(48,240))
	await settle()
	check(scene.message=="Пролёт" and scene.local_hits==1,"empty shot")
	print("RUBBLE checks=",checks," failures=",errors)
	scene.free()
	quit(1 if errors else 0)
