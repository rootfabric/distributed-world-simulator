extends SceneTree
const Model = preload("res://scripts/research/fabric_planet/cargo_model.gd")
const Spill = preload("res://scripts/research/fabric_planet/cargo_spill.gd")
const Stand = preload("res://scripts/research/fabric_planet/cargo_range.tscn")
var errors := 0
var checks := 0
var scene


func _initialize() -> void:
	call_deferred("_run")


func check(ok: bool, what: String) -> void:
	checks += 1
	if not ok:
		errors += 1
		push_error(what)


func _stats(times: Array) -> Array:
	times.sort()
	return [times[times.size()/2],times[ceili(times.size()*0.95)-1],times.back()]


func _snapshot() -> Array:
	var ids := []
	for k in Model.NAMES.size():
		var group: PackedInt32Array = scene.bag[k].duplicate()
		for crate in scene.boxes:
			group.append_array(crate.model.items[k])
		if scene.spill:
			for entry in scene.spill.pending+scene.spill.drops.values():
				if entry[0]==k:
					group.append_array(entry[1])
		group.sort()
		ids.append(group)
	return ids


func _mass(s: Spill) -> float:
	var kg := 0.0
	for body in s.debris:
		kg += body.mass
	for body in s.drops:
		kg += body.mass
	for entry in s.pending:
		kg += Model.KG[entry[0]]*entry[1].size()
	return kg


func _case(index: int, extra: bool, maximum := false) -> void:
	scene.preset = index
	scene._reset()
	var crate = scene.boxes[0]
	if extra:
		scene._toggle()
		scene._tilt()
		scene._resize()
		if maximum:
			for i in [1,2]:
				for k in [2,3]:
					check(scene.boxes[i].model.transfer(scene.bag,k,1,false).ok,"from neighbor")
				scene.boxes[i].apply()
		for k in [0,1,2,3,4,5,6]:
			var amount: int = scene.bag[k].size()
			if maximum and k>=4:
				amount = 12-crate.model.items[k].size()
			elif not maximum and k==1:
				amount = 4
			check(crate.model.transfer(scene.bag,k,amount,true).ok,"extra batch")
		crate.apply()
	var before := _snapshot()
	var n: int = crate.model.data.units
	var kg: float = crate.model.data.kg
	var carried: int = scene.bag.reduce(func(a,g): return a+g.size(),0)
	var neighbors: Array = [scene.boxes[1].model.items.duplicate(true),scene.boxes[2].model.items.duplicate(true)]
	await physics_frame
	var begin := Time.get_ticks_usec()
	scene._break_box()
	var fracture := Time.get_ticks_usec()-begin
	var s: Spill = scene.spill
	check(s.debris.size()==6 and not is_instance_valid(crate.body) and not scene.opened,"destroy once")
	check(crate.model.data.units==0 and s.total==n,"empty source")
	scene._break_box()
	check(scene.spill==s and _snapshot()==before and absf(_mass(s)-kg)<0.0001,"repeat")
	var frames := []
	var issued := 0
	var steps := 0
	for step in 720:
		var start := Time.get_ticks_usec()
		await physics_frame
		frames.append(Time.get_ticks_usec()-start)
		steps += 1
		if issued==0 and s.pending.is_empty():
			issued = steps
		if steps<=40:
			check(_snapshot()==before and absf(_mass(s)-kg)<0.0001,"conservation in flight")
		if s.settled:
			break
	check(s.settled and not s.is_physics_processing(),"rest "+str(n))
	check(s.peak_batch<=Spill.BATCH and s.stable.size()<=Spill.LIMIT,"bounded")
	if maximum:
		check(s.stable.size()==Spill.LIMIT,"maximum bodies")
	check(s.released==n and s.pending.is_empty() and _snapshot()==before,"delivered")
	for body in s.stable:
		var p: Vector3 = body.position
		check(body.freeze and p.y>=0.0 and p.y<1.25 and absf(p.x)<2.36 and absf(p.z)<1.49,"ground "+str(p))
	for body in s.drops:
		var item: Array = s.drops[body]
		if item[0]<Model.BULK:
			check(item[1].size()==1,"individual item")
	var rest := []
	for step in 90:
		var start := Time.get_ticks_usec()
		await physics_frame
		rest.append(Time.get_ticks_usec()-start)
	check(PhysicsServer3D.get_process_info(PhysicsServer3D.INFO_ACTIVE_OBJECTS)==0,"sleep")
	var bodies := s.drops.size()
	if n:
		var victim = s.drops.keys()[0]
		var amount: int = s.drops[victim][1].size()
		check(s.pickup(victim) and s.taken==amount and _snapshot()==before,"pickup")
	begin = Time.get_ticks_usec()
	scene._gather()
	var gather := Time.get_ticks_usec()-begin
	scene._gather()
	check(s.drops.is_empty() and s.taken==n and _snapshot()==before,"gather exactly once")
	check(scene.bag.reduce(func(a,g):return a+g.size(),0)==carried+n,"bag count")
	check(neighbors==[scene.boxes[1].model.items,scene.boxes[2].model.items],"unchanged neighbors")
	for step in 600:
		if s.settled:
			break
		await physics_frame
	check(s.settled and s.stable.size()==6,"rest after pickup")
	var batch := s.peak_batch
	scene._rebuild()
	check(scene.opened and not scene.spill and scene.boxes[0].model.data.units==0 and _snapshot()==before,"recover to bag")
	if n:
		scene._move(0,2)
		check(scene.boxes[0].model.data.units==1 and _snapshot()==before,"reuse")
	print("SPILL ",JSON.stringify({"n":n,"kg":kg,"break_us":fracture,"groups":bodies,"pieces":6,
		"issued":issued,"settled":steps,"peak_batch":batch,"active_us":_stats(frames),
		"rest_us":_stats(rest),"collect_us":gather}))


func _run() -> void:
	scene = Stand.instantiate()
	root.add_child(scene)
	scene._select(1)
	scene._break_box()
	check(scene.spill==null,"volume only")
	scene._reset()
	scene._break_box()
	for i in 9:
		await physics_frame
	check(not scene.spill.pending.is_empty() and scene.spill.released>0,"queue")
	scene._gather()
	scene._rebuild()
	check(scene.spill.taken==0,"no early pickup")
	scene._reset()
	check(not scene.spill and scene.boxes[0].model.data.units==1000 and scene.ui.visible,"reset in flight")
	for index in scene.PRESETS.size():
		await _case(index,false)
	await _case(4,true)
	await _case(2,true,true)
	scene.free()
	await physics_frame
	print("SPILL_END checks=",checks," errors=",errors)
	quit(1 if errors else 0)
