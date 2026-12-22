extends "res://tests/research/fabric_planet/rubble_bench_test.gd"


func rest(b: Tower) -> void:
	await settle()
	check(b._watch.is_empty() and b.clashes.queue.is_empty(),"all drained")
	check(b.pile.members.size()==b.debris.parked.size(),"index")
	var total := 0
	for group in b.pile.batches.values():
		for batch in group:
			total += batch.get_shape_owners().size()
	var owners := 0
	for g in b.debris.parked:
		owners += g.owners.size()
		for id in g.owners:
			check(g.batch.shape_owner_get_owner(id)==g.body,"shape mapping")
	check(total==owners,"no orphan shapes")


func bridge() -> void:
	scene.reset(false)
	var b := scene.models[1]
	var center := Scene.SAMPLE_CENTER-Vector3.UP*0.125
	for x in [-1,1]:
		b.sample_box("concrete",Vector3(0.6,0.8,1),center+Vector3(x,0.4,0),true)
	b.sample_box("steel",Vector3(3.4,0.2,1),center+Vector3.UP*0.90,false)
	scene.schedule.wake(b)
	await rest(b)
	var upper: Dictionary = b.debris.parked[2]
	check(upper.supports.size()==2,"two independent supports")
	check(b.pile.body_count()==1,"one compound")
	var handle: Node3D = upper.body
	for x in [-1,1]:
		var at := center+Vector3(x,0.4,1)
		var hit := Scene.Trace.new().cast([b],at,at+Vector3.FORWARD*2)
		check(hit.get("kind")=="parked","pick one member")
		b.strike_visible(hit,Vector3.FORWARD,24192)
		if x==-1:
			check(is_instance_valid(handle) and b.pile.wakes==0,"alternative support")
		else:
			check(not is_instance_valid(handle) and b.pile.wakes==1,"last support")
	scene.schedule.wake(b)
	await rest(b)
	print("BRIDGE wakes=",b.pile.wakes," parked=",b.debris.parked.size()," bodies=",b.pile.body_count())


func adjacent() -> void:
	scene.reset(false)
	var b := scene.models[0]
	var at := Scene.SAMPLE_CENTER
	for side in [-1,1]:
		b.sample_box("concrete",Vector3(2,0.24,2),at+Vector3(side*1.01,0,0),true)
	var untouched: Node3D = b.debris.parked[0].body
	b.sample_box("steel",Vector3(1.5,1.5,1.5),at+Vector3(1,12.9,0),false)
	scene.schedule.wake(b)
	await rest(b)
	check(is_instance_valid(untouched) and b.pile.wakes==0,"adjacent member unchanged")
	check(b.clashes.splits==1 and b.clashes.folds==1,"physical shape attribution")
	print("ADJACENT ",b.pile_stats())


func burst() -> void:
	scene.reset(false)
	var b := scene.models[1]
	b.clashes.ground_id = "rock"
	for i in 12:
		var at := Scene.SAMPLE_CENTER+Vector3(2.0*(i%4),12.4,(i/4)*2.0)
		b.sample_box("concrete",Vector3(1,1,1),at,false)
	scene.schedule.wake(b)
	var intervened := false
	while scene._busy() and b.frames<500:
		await physics_frame
		if not intervened and not b.clashes.queue.is_empty():
			var g: Dictionary = b.clashes.queue.back().body.get_meta("fragment")
			var index := b.debris.active.find(g)
			if index>=0:
				b.strike_visible({"kind":"active","key":index,"at":g.body.global_position},Vector3.DOWN,24192)
				intervened = true
	await rest(b)
	check(intervened,"manual strike accepted during backlog")
	check(b.clashes.backlog==12 and b.clashes.max_batch==4,"per step cap")
	check(b.clashes.landings==12 and b.clashes.processed==11 and b.debris.splits==12,"all accounted")
	print("BURST ",b.pile_stats())


func ground(height: float,soil: int) -> void:
	scene.soil = soil
	scene.ground_test(height)
	var stats := await settle()
	var results := []
	for b in scene.models:
		var c := b.clashes
		results.append({"id":b.material_id,"hits":c.landings,"split":c.splits,"bend":c.folds,"bodies":b.pile.body_count()})
		if height<1:
			check(c.landings==0,"gentle landing")
		if height==12 and soil==2:
			check(c.folds==1 if b.material_id=="steel" else c.splits==1,"hard ground")
		if height==12 and soil==0:
			check(c.folds+c.splits==0,"sand")
	var before := scene.schedule.visits
	for tick in 120:
		await physics_frame
	check(before==scene.schedule.visits,"idle")
	stats.merge({"height":height,"soil":Scene.SOILS[soil],"lanes":results})
	print("GROUND ",JSON.stringify(stats))


func run() -> void:
	scene = Scene.new()
	root.add_child(scene)
	await physics_frame
	await bridge()
	await adjacent()
	await burst()
	for height in [0.5,5.0,12.0]:
		for soil in 3:
			await ground(height,soil)
	print("DENSE failures=",errors)
	scene.free()
	quit(1 if errors else 0)
