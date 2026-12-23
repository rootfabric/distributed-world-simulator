extends "res://tests/research/fabric_planet/rubble_bench_test.gd"


func drop(height: float,shift: int,enabled: bool,moving: bool) -> void:
	scene.drop_test(height,shift,enabled,moving)
	var stats := await settle()
	var lanes := []
	for k in 3:
		var b := scene.models[k]
		var c := b.clashes
		var masses := {}
		for g in b.debris.parked:
			masses[g.material_id] = masses.get(g.material_id,0.0)+g.kg
			check(absf(g.kg-g.body.get_meta("fragment").kg)<0.001,"metadata")
			if g.form!=null:
				check(g.material_id=="steel","only metal bends")
		var id: String = Scene.IDS[(k+shift)%3]
		if shift:
			check(absf(masses.get(id,0.0)-scene.models[(k+shift)%3].debris.density*3.84)<0.001,"falling mass")
			check(absf(masses.get(b.material_id,0.0)-b.debris.density*2.304)<0.001,"slab mass")
		lanes.append({"pairs":c.pairs,"splits":c.splits,"folds":c.folds,"count":b.debris.parked.size(),
			"speed":c.last.get("speed",0),"work":c.last.get("work",0),"moving":c.last.get("moving_pair",false)})
		if not enabled or height<1:
			check(c.pairs==0 and c.folds==0 and c.splits==0 and b.debris.parked.size()==2,"gentle or disabled")
		if enabled and height>=12:
			check(c.pairs==1,"one event for both bodies")
			check(c.last.get("moving_pair",false)==moving,"pair type")
			check(c.last.work<=0.24*c.last.energy+0.001,"bounded work")
			if shift==0:
				check(c.folds==2 if k==2 else c.splits==2,"both same-material bodies damaged")
			elif id=="steel" or b.material_id=="steel":
				check(c.folds==1,"mixed metal")
		check(c.pending.is_empty() and c.queue.is_empty() and b._watch.is_empty(),"no pending events")
	var before := scene.schedule.visits
	for tick in 120:
		await physics_frame
	check(before==scene.schedule.visits,"idle")
	stats.merge({"height":height,"shift":shift,"enabled":enabled,"moving":moving,"lanes":lanes})
	print("DROP ",JSON.stringify(stats))
	cases += 1


func simultaneous() -> void:
	scene.reset(false)
	var b := scene.models[1]
	var center := Scene.SAMPLE_CENTER
	b.sample_box("steel",Vector3(4.8,0.24,2),center,true)
	for side in [-1,1]:
		b.sample_box("concrete",Vector3(1.5,0.96,2),center+Vector3(side*1.2,12.6,0),false)
	scene.schedule.wake(b)
	await settle()
	check(b.clashes.pairs==2,"two separate falling blocks")
	check(b.clashes.folds==1,"one shared recipient rebuild")
	check(b.clashes.splits==2,"both falling blocks break")
	var metal := 0
	for i in b.debris.parked.size():
		var g: Dictionary = b.debris.parked[i]
		if g.material_id!="steel":
			continue
		metal += 1
		var fold = g.form
		b.debris.unpark(i)
		var moving: Dictionary = b.debris.active.back()
		b._monitor(moving)
		check(moving.material_id=="steel" and moving.form==fold and moving.kg==g.kg,"mixed wake")
		scene.schedule.wake(b)
		break
	check(metal==1,"steel present")
	await settle()
	check(b.clashes.pairs==2,"no resting damage")
	print("SHARED pairs=",b.clashes.pairs," folds=",b.clashes.folds," splits=",b.clashes.splits)


func run() -> void:
	scene = Scene.new()
	root.add_child(scene)
	await physics_frame
	for height in [0.5,5.0,12.0]:
		for shift in 3:
			for enabled in [false,true]:
				await drop(height,shift,enabled,false)
	await drop(12.0,1,true,true)
	await simultaneous()
	check(cases==19,"all drops")
	print("CONTACT cases=",cases," failures=",errors)
	scene.free()
	quit(1 if errors else 0)
