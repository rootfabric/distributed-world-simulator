extends SceneTree
const Scene = preload("res://scripts/research/fabric_planet/layers_range.tscn")
const Rig = preload("res://scripts/research/fabric_planet/layers_world.gd")
const Catalog = preload("res://scripts/research/fabric_planet/sheet_catalog.gd")
const AIM := Vector2(1.4,1.2)
var scene
var rig: Rig
var errors := 0
var checks := 0


func _initialize() -> void:
	call_deferred("run")


func check(ok: bool,label: String) -> void:
	checks += 1
	if not ok:
		errors += 1
		print("FAIL ",label)


func reset(stacked: bool) -> void:
	scene.stacked = stacked
	scene._reset()
	rig = scene.world


func catalog_test() -> void:
	var sample := Catalog.get_profile("glass")
	sample.id = "extra"
	sample.name = "Тест"
	sample.thickness_mm = 12
	var library := Catalog.parse([sample])
	check(library.size()==1,"custom profile")
	check(Catalog.parse([sample,sample]).is_empty(),"duplicate")
	for key in ["density","transfer","tear","response","thickness_mm","tint"]:
		var broken := sample.duplicate()
		broken[key] = -1
		check(Catalog.parse([broken]).is_empty(),"reject "+key)
	Catalog.all().extra = library.extra
	var extra := Rig.Sheet.new("extra")
	var glass := Rig.Sheet.new("glass")
	check(absf(extra.mass()/glass.mass()-1.5)<0.00001,"thickness drives mass")
	extra.strike(AIM,216,false)
	glass.strike(AIM,216,false)
	check(Array(extra.work).max()<Array(glass.work).max(),"thickness drives response")
	for pos in [Vector2(1.4,glass.H),Vector2(glass.W,1.2),Vector2(glass.W,glass.H)]:
		var edge := Rig.Sheet.new("glass")
		edge.strike(pos,1200,false)
		check(edge.patches.any(func(part): return part.lines.mesh!=null),"brittle edge")
		edge.free()
	extra.free()
	glass.free()
	Catalog.all().erase("extra")


func report(name: String,initial: float) -> void:
	var first := rig.panels[0]
	var second := rig.panels[1]
	var delta := initial-rig.total()
	print(name," energy=",rig.received," loss_kg=",snappedf(delta,0.0001),
		" depth_mm=",snappedf(first.peak*1000,0.01),"/",snappedf(second.peak*1000,0.01),
		" cells=",first.lost,"/",second.lost," us=",rig.elapsed)
	check(absf(initial-rig.accounted())<0.00001,"mass "+name)


func ray() -> Dictionary:
	return rig.pick(Vector3(1.4,1.45,2.0),Vector3.FORWARD)


func body_ray() -> Dictionary:
	var query := PhysicsRayQueryParameters3D.create(Vector3(1.4,1.45,2),Vector3(1.4,1.45,-1))
	var scraps: Array[RID] = []
	for g in rig.debris.active:
		scraps.append(g.body.get_rid())
	query.exclude = scraps
	return rig.get_world_3d().direct_space_state.intersect_ray(query)


func run() -> void:
	catalog_test()
	scene = Scene.instantiate()
	root.add_child(scene)
	await physics_frame
	reset(false)
	var initial := rig.total()
	var glass := rig.panels[0]
	var card := rig.panels[1]
	check(rig.fire(0,AIM,216),"glass")
	check(card.bakes==0,"other panel idle")
	check(rig.fire(1,AIM,216),"card")
	check(glass.fractures and glass.peak==0 and glass.lost==0,"cracks, no bend")
	check(not card.fractures and card.peak>0 and card.lost==0,"crush")
	report("light_pair",initial)
	for i in 2:
		check(rig.fire(i,AIM,1200),"tear")
	check(glass.lost>0 and card.lost>0,"both tear")
	report("pair_after_medium",initial)
	reset(true)
	initial = rig.total()
	var front := rig.panels[0]
	var back := rig.panels[1]
	check(absf(front.position.z-front.thickness-back.position.z)<0.00001,"contact")
	check(not rig.pick(Vector3(4.6,1.45,2),Vector3.FORWARD),"no target at inspection view")
	check(rig.fire(0,AIM,1200),"contact hit")
	report("backed_medium",initial)
	check(front.lost==0 and back.lost==0 and back.fractures and back.chipped>0,"shock and chip without bore")
	check(front.peak<=back.peak+0.00001,"supported")
	check(rig.received[0]+rig.received[1]==1200 and rig.received[1]>0,"energy split")
	check(rig.escaped==0,"no unassigned work in contact")
	check(ray().uid==0 and back.patches.all(func(part): return part.mirror.mesh==part.model.mesh and part.mirror_lines.mesh==part.lines.mesh),"inspection sync")
	await physics_frame
	check(body_ray().collider==front,"intact physical collider")
	reset(true)
	front = rig.panels[0]
	back = rig.panels[1]
	check(rig.fire(0,AIM,43008),"heavy")
	report("backed_heavy",initial)
	check(front.lost>0 and back.lost==0 and back.chipped>0,"steel torn, stone remains")
	check(ray() and ray().uid==1,"open to stone")
	await physics_frame
	check(body_ray().collider==back,"physical ray to stone")
	var old := front.bakes
	check(rig.fire(0,AIM,1200),"follow through steel hole")
	check(rig.received==[0.0,1200.0] and front.bakes==old and back.hits==2,"direct rear hit")
	report("through_steel",initial)
	reset(true)
	check(rig.fire(0,AIM,67600,0.21),"compact")
	report("backed_compact",initial)
	check(not ray() and not rig.fire(0,AIM,1200),"through both")
	await physics_frame
	check(not body_ray(),"clear physical ray")
	for combined in [true,false]:
		scene.stacked = combined
		scene._reset(true)
		rig = scene.world
		initial = rig.total()
		for i in 2400:
			await physics_frame
			if not scene.auto:
				break
		print(scene.status)
		check(not scene.auto and not rig.busy(),"demo settled")
		check(rig.shots+scene.flights.misses==scene.flights.fired,"all flights")
		check(absf(initial-rig.accounted())<0.00001,"demo mass")
		var visits: int = scene.schedule.visits
		var bakes := rig.panels[0].bakes+rig.panels[1].bakes
		for i in 120:
			await physics_frame
		check(visits==scene.schedule.visits and bakes==rig.panels[0].bakes+rig.panels[1].bakes,"idle 120")
		for g in rig.debris.active:
			print("stuck ",g.body.position," ",g.kg," ",g.stable," ",g.body.get_contact_count())
	print("LAYERS_TEST checks ",checks," errors ",errors)
	scene.queue_free()
	await process_frame
	await process_frame
	quit(int(errors>0))
