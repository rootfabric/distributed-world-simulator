extends SceneTree
const Scene = preload("res://scripts/research/fabric_planet/building_range.gd")
const Tower = Scene.Tower
var scene: Scene
var errors := 0
var checks := 0


func _initialize() -> void:
	call_deferred("run")


func check(ok: bool,label: String) -> void:
	checks += 1
	if not ok:
		print("FAIL ",label)
		errors += 1


func settle() -> void:
	for tick in 2100:
		if not scene._busy():
			break
		await physics_frame
		for b in scene.models:
			check(absf(b.balance())<0.001 and b.debris.active.size()==b._watch.size(),"mass and tracking")
	check(not scene._busy(),"rest")
	for b in scene.models:
		for g in b.debris.parked:
			check(g.material_id==b.material_id,"identity")


func ray(b: Tower,g: Dictionary,from: Vector3,to: Vector3) -> Dictionary:
	return Scene.Trace.new().cast([b],g.body.to_global(from),g.body.to_global(to))


func shoot(b: Tower,g: Dictionary,j: float) -> String:
	var hit := ray(b,g,Vector3.UP,Vector3.DOWN)
	check(not hit.is_empty(),"visible")
	if hit.is_empty():
		return ""
	var action := b.strike_visible(hit,-g.body.global_basis.y,j)
	scene.schedule.wake(b)
	return action


func steel(b: Tower) -> void:
	check(shoot(b,b.debris.parked[0],24192)=="Изгиб стали","first")
	await settle()
	var g: Dictionary = b.debris.parked[0]
	var cached: Tower.Bend = g.form
	var value := cached.offset(Vector3.ZERO).y
	check(value < -0.10 and cached.hulls.size()==8,"first fold")
	check(g.batch.shape_owner_get_shape(g.owners.front(),0)==cached.hulls[0],"solid fold")
	check(ray(b,g,Vector3.UP,Vector3.UP*0.08).is_empty(),"vacated surface")
	var face := ray(b,g,Vector3.DOWN,Vector3.DOWN*0.13)
	check(not face.is_empty() and absf(g.body.to_local(face.at).y-value+0.12)<0.0001,"new contour")
	b.debris.unpark(0)
	g = b.debris.active[0]
	b._monitor(g)
	check(g.form==cached and g.body.get_child(0).mesh==cached.mesh,"no recompilation on wake")
	check(shoot(b,g,24192)=="Изгиб стали","moving")
	await settle()
	g = b.debris.parked[0]
	var second: float = g.form.offset(Vector3.ZERO).y
	check(second<value and g.form.work[4]>cached.work[4],"plastic work")
	print("BEND mm=",[-value*1000,-second*1000])
	check(shoot(b,g,24192)=="Разрыв стали","fatigue")
	check(b.debris.active.size()==2 and b.debris.splits==1,"two halves")
	for half in b.debris.active:
		check(half.form!=null and half.form.offset(Vector3.ZERO).length()>0.01,"inherited")
	await settle()
	check(shoot(b,b.debris.parked[0],24192)=="Изгиб стали","torn child bends")
	await settle()
	check(b.debris.parked.size()==2,"steel intact")
	check(shoot(b,b.debris.parked[0],241920)=="Разрыв стали","strong tear")
	await settle()
	check(b.debris.parked.size()==3,"grandchildren")


func run() -> void:
	scene = Scene.new()
	root.add_child(scene)
	await physics_frame
	# Keep the original generic (non-building) fragment as a control.
	scene.reset(false)
	var size := Vector3(4.8,0.24,2)
	for i in 3:
		var model := scene.models[i]
		var at := Scene.SAMPLE_CENTER+Scene.SAMPLE_ROW*(i-1)-model.position
		model.stock += model.deck_mass()/3
		model._queue([AABB(-size/2,size)],Transform3D(Basis.IDENTITY,at),Vector3.ZERO,Vector3.ZERO,model.deck_color)
		scene.schedule.wake(model)
	await settle()
	await steel(scene.models[2])
	for k in 2:
		var b := scene.models[k]
		var action := shoot(b,b.debris.parked[0],12000)
		if k==0:
			check(action=="Трещина","stone resists")
			await settle()
			action = shoot(b,b.debris.parked[0],12000)
		check(action=="Раскол обломка","brittle")
		await settle()
		check(b.debris.parked.size()==2 and b.debris.parked[0].parts.size()==5,"interlocking edges")
		check(shoot(b,b.debris.parked[0],241920)=="Раскол обломка","rehit")
		await settle()
		check(b.debris.parked.size()==5,"secondary fragments")
	var before := scene.schedule.visits
	for tick in 120:
		await physics_frame
	check(before==scene.schedule.visits,"no work")
	print("MATERIAL_RUBBLE checks=",checks," failures=",errors)
	scene.free()
	quit(1 if errors else 0)
