extends "res://tests/research/fabric_planet/rubble_bench_test.gd"


func window() -> void:
	scene.reset(false)
	var b := scene.models[0]
	b.sample_box("stone",Vector3.ONE,Scene.SAMPLE_CENTER,false)
	var g: Dictionary = b.debris.active[0]
	var rest := b.pile.rest
	# A slow steady slide and free flight are not rest.
	g.touch = 1
	for i in 60:
		g.body.position.x += 0.003
		g.body.linear_velocity = Vector3.RIGHT*0.18
		check(not rest._ready_to_rest(g,b),"sliding")
	g.touch = 0
	check(not rest._ready_to_rest(g,b),"airborne")
	g.touch = 1
	for i in 36:
		g.body.linear_velocity = Vector3.RIGHT*(0.14 if i%2 else -0.14)
		check(rest._ready_to_rest(g,b)==(i==35),"bounded reversals")
	g.job = {}
	check(not rest._ready_to_rest(g,b),"pending fracture")
	print("WINDOW reversals=",rest.oscillations)


func stack() -> void:
	scene.reset(false)
	var b := scene.models[1]
	var at := Scene.SAMPLE_CENTER-Vector3.UP*0.125
	b.deck_losses = 1
	for i in 3:
		b.sample_box("concrete",Vector3.ONE,at+Vector3.UP*(0.5+i*0.986),false)
	b.sample_box("concrete",Vector3.ONE,at+Vector3(5,18,0),false)
	scene.schedule.wake(b)
	for i in 30:
		await physics_frame
	var rest := b.pile.rest
	print("STACK linked=",rest.linked," retired=",rest.retired," largest=",rest.largest)
	check(rest.linked>0 and rest.retired==3,"joint rest")
	check(b.debris.active.size()==1 and b._watch.size()==1,"unrelated falling body")
	for g in b.debris.parked:
		check(b.pile._rooted(g.tag),"supported path")
	await settle()


func local_wake() -> void:
	scene.reset(false)
	var b := scene.models[1]
	var at := Scene.SAMPLE_CENTER
	for i in 20:
		b.sample_box("concrete",Vector3.ONE,at+Vector3(i*2,3,0),true)
	var anchor := StaticBody3D.new()
	b.add_child(anchor)
	var first: Dictionary = b.debris.parked[0]
	first.anchors[anchor.get_instance_id()] = true
	b.pile.register_links(first)
	var second: Dictionary = b.debris.parked[1]
	second.supports[first.tag] = true
	b.pile.register_links(second)
	var last: Node3D = b.debris.parked.back().body
	anchor.free()
	check(b.pile.lost.size()==1,"direct dependent")
	b.pile.wake(b)
	check(b.pile.checked==2 and b.pile.wakes==2 and is_instance_valid(last),"local chain")
	check(b.debris.parked.size()==18 and absf(b.balance())<0.001,"preserve unaffected")
	print("LOCAL checked=",b.pile.checked," wakes=",b.pile.wakes," total=20")


func deck_hole() -> void:
	scene.reset(false)
	var b := scene.models[1]
	var deck: StaticBody3D = b.decks[4]
	var point := deck.global_position+Vector3.UP*0.225
	for x in [0.0,2.0]:
		b.sample_box("concrete",Vector3.ONE*0.20,point+Vector3.RIGHT*x,false)
	scene.schedule.wake(b)
	await settle()
	var id := deck.get_instance_id()
	check(b.pile.anchored_by.get(id,{}).size()==2,"two direct seats")
	b.strike_visible({"kind":"deck","key":4,"at":point},Vector3.DOWN,24192)
	check(b.decks.has(4) and b.pile.wakes==1,"only unsupported piece wakes")
	check(b.debris.parked.size()==1 and b.debris.parked[0].body.position.x>1,"other seat retained")
	print("HOLE wakes=",b.pile.wakes)


func fairness(panels: bool) -> void:
	scene.reset(false)
	scene.budget.limit_us = 1
	for b in scene.models:
		if panels:
			for level in 2:
				b._drop_strips(level,1)
			b.step(1.0/60)
		else:
			for level in 2:
				b.sample_box("concrete",Vector3.ONE,b.global_position+Vector3(5,3+level*2,0),false)
		for g in b.debris.active:
			b.clashes._add(g.body,g.body.global_position,Vector3.UP,6000)
		scene.schedule.wake(b)
	for i in 6:
		await physics_frame
		var total := 0
		for b in scene.models:
			total += b.clashes.processed
			if i==2:
				check(b.clashes.processed==1,"each lane served")
		check(total==i+1,"one atomic job per tight frame")
	for b in scene.models:
		check(b.clashes.queue.is_empty() and absf(b.balance())<0.001,"budget drain")
	check(scene.budget.deferred>0 and scene.budget.overrun_steps==6,"soft cap")
	print("BUDGET panels=",panels," processed=6 deferred=",scene.budget.deferred," overruns=",scene.budget.overrun_steps)


func run() -> void:
	scene = Scene.new()
	root.add_child(scene)
	await physics_frame
	window()
	await stack()
	local_wake()
	await deck_hole()
	await fairness(true)
	await fairness(false)
	print("REST failures=",errors)
	scene.free()
	quit(1 if errors else 0)
