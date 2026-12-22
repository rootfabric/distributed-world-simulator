extends SceneTree
const Net = preload("res://scripts/research/fabric_planet/power_network.gd")
const Demo = preload("res://scripts/research/fabric_planet/power_range.tscn")
var checks := 0
var errors := 0
var scene


func _initialize() -> void:
	call_deferred("run")


func check(ok: bool,label: String) -> void:
	checks += 1
	if not ok:
		errors += 1
		if errors<12:
			print("FAIL ",label)


func budget(net: Net) -> float:
	var sum := 0.0
	for s in net.stores.values()+net.generators.values():
		check(s.joules>=0 and s.joules<=s.get("capacity",INF),"bounds")
		sum += s.joules
	for load_j in net.work_j.values():
		sum += load_j
	return sum


func conserved(net: Net,total := 8400.0) -> void:
	check(absf(budget(net)-total)<0.00001,"energy ledger")
	for g in net.groups.values():
		var flow := 0.0
		for id in g.ids:
			flow += net.rates.get(id,0)
		check(absf(flow+g.draw)<0.000001,"local balance")


func model_test() -> void:
	var net := Net.new()
	net.bench()
	var a: int = net.ids.cell_a
	var b: int = net.ids.cell_b
	var motor: int = net.ids.motor
	check(net.groups.size()==1 and net.watts==60 and net.rates[a]==10 and net.rates[b]==10,"shared supply")
	net.split()
	check(net.shaft_w(motor)==32.0 and net.motors[motor].torque==6.4,"shaft torque")
	check(net.groups.size()==2 and net.rates[a]==70 and net.rates[b]==-50,"split supplies")
	check(net.lit.size()==5 and net.supplied(motor),"both active")
	net.consume(11.9)
	check(net.reserve(a)==1200 and absf(net.reserve(b)-5)<0.00001,"before empty")
	net.consume(0.1)
	check(net.reserve(b)==0 and net.watts==10 and not net.lit.has(motor),"right stops")
	check(net.lit.has(net.ids.lamp1) and net.lit.has(net.ids.lamp2),"left continues")
	check(net.work_j[motor]==480.0 and net.shaft_j(motor)==384.0 and net.shaft_w(motor)==0,"motor work")
	print("SPLIT t=12s A_J=",net.reserve(a)," B_J=",net.reserve(b)," load_W=",net.watts," motor_J=",net.work_j[motor])
	conserved(net)
	net.restore()
	check(net.reserve(b)==0 and net.rates[b]==20 and net.lit.has(motor),"rejoin without free charge")
	net.consume(10000)
	conserved(net)
	check(net.watts==0 and not net.rates and not net.lit,"total depletion")
	net = Net.new()
	net.bench()
	net.generators[net.ids.gen].limit = 20.0
	net.switch_device(a)
	net.switch_device(b)
	check(net.lit.size()==4 and not net.lit.has(motor) and net.watts==20,"priority shedding")
	net.switch_device(a)
	check(net.watts==60 and net.rates[a]==-40,"battery assists")
	var rng := RandomNumberGenerator.new()
	rng.seed = 716
	for i in 400:
		net.consume(rng.randf_range(0.002,0.25))
		match i%6:
			0: net.restore()
			1: net.split()
			2: net.strike(rng.randi_range(0,13),480)
			_: net.switch_device([a,b,motor,net.ids.gen,net.ids.lamp2][rng.randi_range(0,4)])
		conserved(net)
	var other := Net.new()
	for i in 6:
		var id := other.device(str(i),Vector3.RIGHT*i,Vector3.ONE,1,Net.Stock.STEEL,"device")
		if i>0:
			other.join_parts(i-1,i,Net.Stock.STEEL,0.01)
	other.generator(0,18,18)
	other.generator(1,12,1200)
	other.storage(2,8,4)
	other.storage(3,16,6)
	other.load_device(4,10,10)
	other.load_device(5,10,0)
	other.compile()
	other.consume(1)
	check(other.reserve(0)==0 and other.reserve(2)==8 and other.reserve(3)==12,"multiple sources and unequal capacity")
	other.consume(5)
	check(other.lit==[4] and other.watts==10,"priority fallback")
	conserved(other,1228.0)
	other.consume(2000)
	conserved(other,1228.0)
	check(other.watts==0,"unrelated layout depleted")


func isolation() -> void:
	# Island 1 starts with insufficient generation. A new dispatch would
	# immediately spend the small amount just accumulated during shedding.
	var net := Net.new()
	for i in 6:
		net.device(str(i),Vector3.RIGHT*i,Vector3.ONE,1,Net.Stock.STEEL,"device")
		if i>0 and i!=4:
			net.join_parts(i-1,i,Net.Stock.STEEL,0.01)
	net.generator(0,12,1000)
	net.storage(1,16,0)
	net.load_device(2,10,2)
	net.load_device(3,10,1)
	net.storage(4,2,2)
	net.load_device(5,1)
	net.compile()
	net.consume(1)
	check(net.reserve(1)==2 and not net.lit.has(3),"priority while charging")
	var dispatch_before := net.dispatches
	net.switch_device(5)
	check(net.dispatches==dispatch_before+1,"only affected island recompiled")
	check(not net.lit.has(3) and net.rates[1]==2,"unrelated switch during recovery")
	net.switch_device(5)
	net.consume(1)
	check(not net.lit.has(3) and net.reserve(1)==4,"unrelated depletion during recovery")
	net.consume(6)
	check(net.lit.has(3) and net.reserve(1)==16,"restart on full")
	conserved(net,1002)


func stats(label: String,times: Array) -> void:
	times.sort()
	print(label," n=",times.size()," median_us=",times[times.size()/2]," p95_us=",times[ceili(times.size()*0.95)-1]," max_us=",times.back())


func benchmark() -> void:
	var graph_times := []
	var batch := []
	for i in 1000:
		var net := Net.new()
		net.bench()
		batch.append(net)
	var start := Time.get_ticks_usec()
	for net in batch:
		net.consume(1)
	print("BATCH model_only grids=1000 advance_1s_us=",Time.get_ticks_usec()-start)
	start = Time.get_ticks_usec()
	for net in batch:
		var before := Time.get_ticks_usec()
		net.split()
		graph_times.append(Time.get_ticks_usec()-before)
	print("BATCH model_only grids=1000 split_total_us=",Time.get_ticks_usec()-start)
	stats("MODEL_SPLIT",graph_times)
	start = Time.get_ticks_usec()
	for net in batch:
		net.consume(15)
	print("BATCH model_only grids=2000 advance_15s_us=",Time.get_ticks_usec()-start)
	for net in batch:
		check(net.watts==10 and net.groups.size()==2,"batch islands")
		conserved(net)


func frames(label: String,n: int) -> void:
	var times := []
	for i in n:
		var t := Time.get_ticks_usec()
		await physics_frame
		times.append(Time.get_ticks_usec()-t)
	stats(label,times)


func settle() -> void:
	for i in 900:
		if not scene.grid.active:
			break
		await physics_frame
	check(not scene.grid.active,"settled")


func run() -> void:
	model_test()
	isolation()
	benchmark()
	scene = Demo.instantiate()
	root.add_child(scene)
	for i in 45:
		await physics_frame
	var grid = scene.grid
	var net: Net = scene.net
	check(grid.objects.size()==1 and grid.shapes.size()==14,"compound")
	var solves := net.dispatches
	await frames("WHOLE_FRAME",300)
	check(net.dispatches==solves and grid.ticks==0,"no redispatch in steady state")
	scene._manual("cut")
	check(grid.objects.size()==2 and grid.active.size()==1,"sliding island")
	check(net.groups[0].ids.size()==7 and grid.moving_rotors.size()==2,"two operating rotors")
	await frames("AFTER_CUT_FRAME",45)
	await settle()
	var visits: int = grid.ticks
	await frames("TWO_FRAME",240)
	check(net.lit.size()==5 and visits==grid.ticks,"parked and powered")
	scene._manual("fast")
	for i in 100:
		await physics_frame
	check(not grid.lights[net.ids.lamp4].visible and grid.lights[net.ids.lamp1].visible and grid.moving_rotors==[net.ids.gen],"independent depletion")
	await frames("RIGHT_OFF_FRAME",240)
	scene._manual("restore")
	check(grid.objects.size()==1 and grid.moving_rotors.size()==2 and net.reserve(net.ids.cell_b)==0,"physical reunion")
	conserved(net)
	scene._manual("hit/lamp1")
	check(grid.objects.size()==2 and net.lit.size()==4,"individual loss")
	scene._manual("hit/gen")
	check(grid.objects.size()==3 and net.watts==55 and net.groups[net.ids.gen].draw==0,"fuel isolated")
	await settle()
	scene._reset()
	var times := []
	for i in 60:
		var start := Time.get_ticks_usec()
		scene._manual("cut")
		times.append(Time.get_ticks_usec()-start)
		check(scene.grid.objects.size()==2 and scene.net.lit.size()==5,"repeat split")
		await physics_frame
		scene._manual("restore")
		await physics_frame
	stats("SCENE_CUT",times)
	conserved(scene.net)
	scene._reset(true)
	for i in 460:
		await physics_frame
	check(scene.stage==3 and scene.net.watts==10 and scene.net.groups.size()==2,"demo")
	scene.queue_free()
	await process_frame
	await process_frame
	print("POWER_TEST checks ",checks," errors ",errors)
	quit(int(errors>0))
