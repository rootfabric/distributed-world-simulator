extends SceneTree
const Model = preload("res://scripts/research/fabric_planet/cargo_model.gd")
const Crate = preload("res://scripts/research/fabric_planet/cargo_box.gd")
const RangeScene = preload("res://scripts/research/fabric_planet/cargo_range.tscn")
var errors := 0


func _initialize() -> void:
	call_deferred("_run")


func check(ok: bool, label: String) -> void:
	if not ok:
		errors += 1
		push_error(label)


func _verify(m: Model) -> void:
	var d := m.data
	var total := Model.TARE
	var units := 0
	for k in m.items.size():
		total += Model.KG[k]*m.items[k].size()
		units += m.items[k].size()
	check(d.units==units and absf(total-d.kg)<0.00001,"mass / count")
	check(d.inertia.min_axis_index()>=0 and d.inertia[d.inertia.min_axis_index()]>0,"inertia")
	var aabbs := []
	var volume := 0.0
	for block in d.blocks:
		var box := AABB(block[0]-block[1]*0.5,block[1])
		volume += box.get_volume()
		check(AABB(-d.extent*0.5,d.extent).grow(0.00001).encloses(box),"bounds")
		for prev in aabbs:
			check(not prev.intersects(box.grow(-0.000001)),"overlap")
		aabbs.append(box)
	check(absf(volume*1e6-d.used)<0.01,"volume")


func _cases(mode: int) -> void:
	var m := Model.new(mode,1000)
	var bag := Model.samples()
	var original := m.items.duplicate(true)
	var samples := bag.duplicate(true)
	_verify(m)
	check(m.data.used==[45110,129250,45125][mode],"litres")
	check(m.probe(0).ok==(mode==0) and m.revisions==0,"board dry run")
	check(not m.transfer(bag,6,1001,true).ok,"invalid stack")
	check(not m.transfer(bag,1,6,true).ok,"overfill")
	if mode:
		check(not m.transfer(bag,0,1,true).ok,"long board")
	check(m.items==original and bag==samples and m.revisions==0,"reject atomicity")
	check(m.resize(1).ok and m.transfer(bag,0,1,true).ok,"wide board")
	_verify(m)
	var saved := m.items.duplicate(true)
	var rev := m.revisions
	if mode:
		check(not m.resize(0).ok and m.size_index==1 and m.items==saved and m.revisions==rev,"resize rollback")
	check(m.transfer(bag,0,1,false).ok and m.resize(0).ok,"restore")
	check(m.transfer(bag,5,100,true).ok,"batch")
	_verify(m)
	check(m.transfer(bag,5,100,false).ok,"batch return")
	check(m.items==original and bag==samples,"all IDs returned")
	check(m.resize(2).ok==(mode!=1),"small box")
	check(m.resize(0).ok,"normal size")
	check(m.transfer(bag,6,1000,true).ok==(mode!=1),"cell rounding")
	_verify(m)
	if mode:
		# 60×40×40, один слой из двух канистр по 25 см требует перестановки осей.
		var small := Model.new(mode,0)
		check(small.resize(2).ok and small.transfer(bag,1,2,true).ok,"rotate")
		_verify(small)


# Весь запас крупных вещей трёх ящиков и рюкзака. У обоих режимов общий
# алгоритм их упаковки, наличие сыпучего груза не ограничивает выемку.
func _removals() -> void:
	var m := Model.new(1,0)
	var cases := 0
	for size in 3:
		for board in 4:
			for can in 7:
				for batt in 8:
					for hammer in 10:
						var n = [board,can,batt,hammer,0,0,0]
						if not m.compile_load(n,size).ok:
							continue
						for k in 4:
							if not n[k]:
								continue
							n[k] -= 1
							check(m.compile_load(n,size).ok,"removing item %d from layout %s" % [k,str(n)])
							cases += 1
							n[k] += 1
	print("REMOVALS ",cases)
	check(cases>1000,"large item matrix")


func _stats(samples: Array) -> Array:
	samples.sort()
	return [samples[samples.size()/2],samples[ceili(samples.size()*0.95)-1],samples.back()]


func _actions(scene,mode: int,n: int) -> void:
	scene.preset = scene.PRESETS.find(n)
	scene._reset()
	scene._select(mode)
	var box: Crate = scene.boxes[mode]
	var m := box.model
	_verify(m)
	var before := m.items.duplicate(true)
	var bag: Array = scene.bag.duplicate(true)
	var nodes := box.get_child_count()+box.body.get_child_count()
	var open := []
	var close := []
	var single := []
	var batch := []
	for cycle in 65:
		var t := Time.get_ticks_usec()
		scene._toggle()
		var elapsed := Time.get_ticks_usec()-t
		if cycle >= 5:
			open.append(elapsed)
		check(is_instance_valid(box.contents)==(n>0),"open batch")
		t = Time.get_ticks_usec()
		scene._move(0,5)
		elapsed = Time.get_ticks_usec()-t
		if cycle >= 5:
			single.append(elapsed)
		check(m.data.units==n+1,"single")
		scene._move(1,5)
		t = Time.get_ticks_usec()
		scene._toggle()
		elapsed = Time.get_ticks_usec()-t
		if cycle >= 5:
			close.append(elapsed)
		check(not is_instance_valid(box.contents) and nodes==box.get_child_count()+box.body.get_child_count(),"hidden")
		t = Time.get_ticks_usec()
		var result := m.transfer(scene.bag,5,100,true)
		box.apply()
		elapsed = Time.get_ticks_usec()-t
		if cycle >= 5:
			batch.append(elapsed)
		check(result.ok and m.transfer(scene.bag,5,100,false).ok,"batch transfer")
		box.apply()
	check(before==m.items and bag==scene.bag and m.revisions==260,"identity after menu")
	check(box.body.freeze and box.body.center_of_mass.is_equal_approx(m.data.center)
		and box.body.inertia.is_equal_approx(m.data.inertia) and is_equal_approx(box.body.mass,m.data.kg),"physics")
	check(PhysicsServer3D.body_get_shape_count(box.body.get_rid())==1,"one shape")
	print("ACTION ",JSON.stringify({"mode":mode,"n":n,"open":_stats(open),"close":_stats(close),
		"put":_stats(single),"batch100":_stats(batch),"blocks":m.data.blocks.size(),"cm3":m.data.used}))


func _warehouse(mode: int, n: int, count: int, budget_us := 0) -> void:
	var warehouse := Node3D.new()
	root.add_child(warehouse)
	var memory := OS.get_static_memory_usage()
	var chunks := []
	var t := Time.get_ticks_usec()
	for i in count:
		var box := Crate.new()
		box.render_shell = false
		box.position = Vector3(2*(i%50),0,2*floori(i/50.0))
		warehouse.add_child(box)
		box.setup(mode,n,i+1)
		if budget_us > 0 and Time.get_ticks_usec()-t >= budget_us:
			chunks.append(Time.get_ticks_usec()-t)
			await physics_frame
			t = Time.get_ticks_usec()
	chunks.append(Time.get_ticks_usec()-t)
	var build: int = chunks.reduce(func(a,b): return a+b,0)
	for i in 20:
		await physics_frame
	var delta := OS.get_static_memory_usage()-memory
	var frames := []
	for i in 300:
		t = Time.get_ticks_usec()
		await physics_frame
		frames.append(Time.get_ticks_usec()-t)
	var active := PhysicsServer3D.get_process_info(PhysicsServer3D.INFO_ACTIVE_OBJECTS)
	var units := 0
	for box in warehouse.get_children():
		units += box.model.data.units
		check(not box.is_processing() and not box.is_physics_processing() and box.model.revisions==0
			and not is_instance_valid(box.contents) and box.body.freeze,"idle")
		check(PhysicsServer3D.body_get_shape_count(box.body.get_rid())==1,"warehouse shape")
	check(units==count*n and active==0,"warehouse")
	print("IDLE ",JSON.stringify({"mode":mode,"count":count,"n":n,"active":active,"frame":_stats(frames),
		"memory":delta,"build":build,"slices":chunks.size(),"chunk":_stats(chunks),"budget":budget_us}))
	warehouse.free()
	await physics_frame


func _run() -> void:
	_removals()
	for mode in 3:
		_cases(mode)
	var scene := RangeScene.instantiate()
	root.add_child(scene)
	for mode in 3:
		for n in scene.PRESETS:
			_actions(scene,mode,n)
	scene.free()
	await physics_frame
	for count in [100,1000]:
		for mode in 3:
			for n in [0,1000]:
				await _warehouse(mode,n,count)
	for mode in 3:
		await _warehouse(mode,1000,1000,2000)
	print("CARGO_END errors=",errors)
	quit(1 if errors else 0)
