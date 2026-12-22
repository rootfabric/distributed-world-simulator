extends SceneTree
const Rig = preload("res://scripts/research/fabric_planet/layers_world.gd")
const Scene = preload("res://scripts/research/fabric_planet/layers_range.tscn")
var checks := 0
var errors := 0


func _initialize() -> void:
	call_deferred("run")


func check(ok: bool,label: String) -> void:
	checks += 1
	if not ok:
		errors += 1
		if errors<10:
			print("FAIL ",label)


func state(rig: Rig) -> Array:
	var result := []
	for panel in rig.panels:
		var chunks := []
		for patch in panel.patches:
			chunks.append([hash(patch.faces),hash(patch.segments)])
		result.append([panel.hits,panel.lost,hash(panel.work),hash(panel.depth),hash(panel.torn),
			chunks,roundi(panel.peak*1e6),roundi(panel.mass()*1e6)])
	for chip in rig.debris.active:
		result.append([chip.kg,chip.body.position])
	return result


func compare(stacked: bool,ids: Array) -> void:
	var reference := Rig.new(stacked,ids)
	var batch := Rig.new(stacked,ids)
	root.add_child(reference)
	root.add_child(batch)
	var kg := batch.accounted()
	for phase in 2:
		var old := []
		for panel in batch.panels:
			old.append(panel.patches.map(func(p): return p.revisions))
		batch.begin_step(true)
		for n in 12:
			var x := [0.8,0.8,0.8,0.8,0.8,1.95,1.95,2.0,2.0,1.4,1.4,0.8][n] as float
			var shot := Vector3(x+(3.2 if not stacked and n%2 else 0.0),1.45+phase*0.6,0.3)
			var ray := Vector3(0.05*(n%3-1),0.017, -1).normalized()
			var origin := shot-ray*2.0
			var hit := reference.pick(origin,ray,3.0)
			var live := batch.pick(origin,ray,3.0)
			check(hit.is_empty()==live.is_empty(),"current opening")
			if hit and live:
				check(hit.uid==live.uid and hit.world.distance_to(live.world)<0.000001,"ray and layer")
				var energy: float = [1200,1200,43008,1200,67600,43008,1200,67600,67600,1200,43008,1200][n]
				var spread := 0.21 if energy==67600 else 1.0
				reference.impact(hit,ray,energy,spread)
				batch.impact(live,ray,energy,spread)
				check(batch.received==reference.received and batch.path==reference.path,"transfer")
				check(absf(batch.accounted()-kg)<0.00001,"intermediate mass")
		for i in 2:
			check(batch.panels[i].patches.map(func(p): return p.revisions)==old[i],"no early publication")
		batch.end_step(Time.get_ticks_usec())
		check(batch.frame_bakes<=2 and batch.frame_hits>=2,"one pass per dirty layer")
		check(state(batch)==state(reference),"same final surface and debris")
		for i in 2:
			var panel := batch.panels[i]
			check(not panel.staged and not panel.pending and not panel.batching,"no deferred work")
			for j in panel.patches.size():
				var patch := panel.patches[j]
				check(patch.revisions-old[i][j] in [0,1],"unique tile")
				check(patch.collider.shape.get_faces()==patch.faces if patch.collider.shape else patch.faces.is_empty(),"collider")
	batch.free()
	reference.free()


func run() -> void:
	compare(true,[])
	compare(false,["glass","card"])
	compare(false,["iron","steel"])
	var scene = Scene.instantiate()
	root.add_child(scene)
	await physics_frame
	scene._volley()
	for i in 1200:
		await physics_frame
		if not scene.flights.active and not scene.world.busy():
			break
	var rig: Rig = scene.world
	check(rig.frame_hits==8 and rig.frame_bakes==2 and rig.shots==8,"interactive volley")
	check(rig.frame_tiles==12,"merged footprint")
	var visits: int = scene.schedule.visits
	var bakes := rig.panels[0].bakes+rig.panels[1].bakes
	for i in 120:
		await physics_frame
	check(not rig.busy() and visits==scene.schedule.visits and bakes==rig.panels[0].bakes+rig.panels[1].bakes,"idle")
	scene._reset()
	scene.players = 16
	scene.aim_mode = 0
	scene._volley()
	for i in 40:
		await physics_frame
	rig = scene.world
	check(rig.shots==16 and rig.frame_hits==1 and rig.frame_bakes==1,"next tick kept separate")
	scene._reset()
	scene._select(6)
	scene._volley()
	for i in 4:
		await physics_frame
	check(scene.world.shots==1 and scene.flights.misses==15,"followers clear both surfaces")
	scene.queue_free()
	await process_frame
	await process_frame
	print("VOLLEY_TEST checks ",checks," errors ",errors)
	quit(int(errors>0))
