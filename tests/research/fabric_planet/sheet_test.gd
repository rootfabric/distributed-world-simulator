extends SceneTree
const RangeScene = preload("res://scripts/research/fabric_planet/sheet_range.tscn")
const Rig = preload("res://scripts/research/fabric_planet/sheet_world.gd")
const CENTER := Vector2(1.4,1.2)
var errors := 0
var checks := 0
var scene
var rig: Rig
var initial := 0.0


func _initialize() -> void:
	call_deferred("run")


func check(ok: bool,label: String) -> void:
	checks += 1
	if not ok:
		errors += 1
		print("FAIL ",label)


func reset() -> void:
	scene._reset()
	rig = scene.world
	initial = rig.total()
	check(absf(initial-633.8304)<0.0001,"initial mass")


func record(name: String,i: int) -> void:
	var p := rig.panels[i]
	print(name," ",i," hits=",p.hits," peak_mm=",snappedf(p.peak*1000,0.01)," lost_kg=",snappedf(p.lost*p.P*p.P*p.thickness*p.density,0.0001)," bake_us=",rig.elapsed)
	check(absf(initial-rig.accounted())<0.00001,"mass")
	check(p.patches.all(func(part): return part.collider.shape.get_faces()==part.faces if part.collider.shape else part.faces.is_empty()),"shared geometry")


func ray(i: int) -> Dictionary:
	return rig.pick(rig.panels[i].position+Vector3(1.41,1.21,1),Vector3.FORWARD)


func physical_ray(i: int) -> Dictionary:
	var o := rig.panels[i].position+Vector3(1.41,1.21,1)
	var query := PhysicsRayQueryParameters3D.create(o,o+Vector3.FORWARD*2)
	# Trace the remaining sheet, excluding the scrap still crossing the opening.
	var scrap: Array[RID] = []
	for g in rig.debris.active:
		scrap.append(g.body.get_rid())
	query.exclude = scrap
	return rig.get_world_3d().direct_space_state.intersect_ray(query)


func run() -> void:
	scene = RangeScene.instantiate()
	root.add_child(scene)
	await physics_frame
	reset()
	for i in 2:
		var p := rig.panels[i]
		check(rig.fire(i,CENTER,216),"light")
		record("light",i)
		check((p.peak>0 if i==0 else p.bakes==0) and p.lost==0,"light threshold")
	reset()
	var other := rig.panels[1].patches.map(func(part): return part.collider.shape)
	for i in 2:
		check(rig.fire(i,CENTER,1200),"medium")
		record("medium",i)
		check(rig.panels[i].peak>0 and rig.panels[i].lost==0,"permanent dent")
		if i==0:
			check(rig.panels[1].patches.map(func(part): return part.collider.shape)==other,"untouched panel")
	check(rig.panels[0].peak>rig.panels[1].peak,"material sensitivity")
	await physics_frame
	for i in 2:
		var hit := ray(i)
		var col := physical_ray(i)
		check(hit and col and col.position.distance_to(hit.world)<0.0001,"collision and dent agree")
	for rep in 3:
		for i in 2:
			var hit := ray(i)
			if hit:
				rig.fire(i,hit.point,1200)
			if rep==2:
				record("repeat",i)
	check(rig.panels[0].lost>0 and rig.panels[1].lost==0,"iron tears first")
	for i in 2:
		while not rig.panels[i].lost and rig.panels[i].hits<15:
			rig.fire(i,CENTER,1200)
		print("tear ",i," hit=",rig.panels[i].hits)
		check(rig.panels[i].lost>0,"eventual rupture")
	check(rig.panels[0].hits<rig.panels[1].hits,"ordered rupture")
	for kind in ["heavy","compact"]:
		reset()
		for i in 2:
			check(rig.fire(i,CENTER,43008 if kind=="heavy" else 67600,1.0 if kind=="heavy" else 0.21),"impact")
			record(kind,i)
			check(rig.panels[i].lost>0 and not ray(i),"open bore")
		await physics_frame
		for i in 2:
			check(not physical_ray(i),"collider bore")
	reset()
	scene._select(1)
	for i in 31:
		scene._act({"world":Vector3(1,1,0.30)})
	scene._manual_pair()
	check(scene.flights.fired==31,"pair accepted atomically at limit")
	reset()
	scene._select(1)
	scene._burst()
	for i in 120:
		await physics_frame
	check(rig.shots==6 and scene.flights.peak>=2,"overlap")
	reset()
	scene._select(6)
	scene._manual_pair()
	scene._manual_pair()
	for i in 8:
		await physics_frame
	check(rig.shots==2 and scene.flights.misses==2,"re-hit through bore")
	scene._reset(true)
	rig = scene.world
	for i in 2400:
		await physics_frame
		if not scene.auto:
			break
	print("demo ",scene.status)
	check(not scene.auto and not rig.busy() and rig.shots==14,"full demo")
	check(absf(initial-rig.accounted())<0.00001,"scrap mass")
	var visits: int = scene.schedule.visits
	var bakes := rig.panels[0].bakes+rig.panels[1].bakes
	for i in 120:
		await physics_frame
	check(visits==scene.schedule.visits and bakes==rig.panels[0].bakes+rig.panels[1].bakes,"idle")
	print("SHEET_TEST checks ",checks," idle_visits ",scene.schedule.visits-visits," errors ",errors)
	scene.queue_free()
	await process_frame
	await process_frame
	quit(int(errors>0))
