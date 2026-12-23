extends SceneTree
const Scene = preload("res://scripts/research/fabric_planet/sedan_range.tscn")
const Car = preload("res://scripts/research/fabric_planet/sedan_car.gd")
const Pack = preload("res://scripts/research/fabric_planet/sedan_pack.gd")
var scene
var errors := 0
var checks := 0


func check(ok: bool,label: String) -> void:
	checks += 1
	if not ok:
		print("FAIL ",label)
		errors += 1


func _initialize() -> void:
	call_deferred("run")


func summary(samples: Array) -> Array:
	samples.sort()
	var n := samples.size()
	return [samples[n/2],samples[ceili(0.95*n)-1],samples[ceili(0.99*n)-1],samples[-1]]


func sample(count: int,active: int,fleet: int) -> void:
	scene.count = count
	scene.reset()
	var c: Car = scene.rig
	var vehicles := [c]
	for i in range(1,fleet):
		var copy := Car.new(count)
		scene.add_child(copy)
		copy.main.position.z += 6*i
		vehicles.append(copy)
	var quiet := []
	for i in 90:
		var start := Time.get_ticks_usec()
		await physics_frame
		quiet.append(Time.get_ticks_usec()-start)
	check(c.visits==0 and c.spec.builds==1 and not c.is_physics_processing(),"park")
	scene.held = {KEY_W:true}
	for car in vehicles:
		car.controls(1,0,false)
		if active>0:
			car.service("lights")
	var frames := []
	var steps := []
	for i in 340:
		if i%70==0:
			for car in vehicles:
				for j in active:
					car.operate(car.spec.doors[j])
		var start := Time.get_ticks_usec()
		await physics_frame
		if i>=40:
			frames.append(Time.get_ticks_usec()-start)
			steps.append(c.last_step_us)
	check(c.speed()>6 and c.contacts==4 and c.spec.builds==1 and c.bodies.size()==1,"drive")
	print("STEP n=",count," moving_doors=",active," cars=",fleet," idle_us=",summary(quiet),
		" scene_us=",summary(frames)," drive_us=",summary(steps)," speed=",c.speed()," joules=",c.spec.reserve(c.spec.battery))
	for i in range(1,fleet):
		vehicles[i].free()


func recipe(n: int) -> void:
	var start := Time.get_ticks_usec()
	var pack := Pack.new(n)
	var cold := Time.get_ticks_usec()-start
	var warm := []
	for i in 101:
		start = Time.get_ticks_usec()
		var other := Pack.new(n)
		warm.append(Time.get_ticks_usec()-start)
		check(is_same(other.recipe,pack.recipe),"template identity")
	var r := pack.recipe
	check(r.inertia.is_equal_approx(Car.Model.Payload.box_inertia(Pack.MASS,Pack.SIZE,Vector3.ZERO)),"inertia")
	check(is_equal_approx(r.joules,Pack.CAPACITY) and is_equal_approx(r.weight,Pack.MASS),"aggregate")
	check(r.points.size()==n and r.capacity.size()==n,"slots")
	var taps := []
	var store := {"capacity":r.joules,"joules":r.joules}
	for i in 200:
		start = Time.get_ticks_usec()
		var id := pack.puncture(r.points[i],store)
		taps.append(Time.get_ticks_usec()-start)
		check(id==i,"address")
	var full := 0.0
	for i in n:
		if not pack.failed.has(i):
			full += r.capacity[i]
	check(is_equal_approx(full,store.joules) and is_equal_approx(full+pack.isolated_j,r.joules),"full reference")
	print("PACK n=",n," packed_bytes=",r.points.to_byte_array().size()+r.capacity.to_byte_array().size(),
		" cold_us=",cold," warm_us=",summary(warm)," tap_us=",summary(taps))


func run() -> void:
	print("percentiles p50 p95 p99 max")
	for n in [1000,10000,100000]:
		recipe(n)
	var start := Time.get_ticks_usec()
	scene = Scene.instantiate()
	root.add_child(scene)
	print("first_scene_us=",Time.get_ticks_usec()-start)
	for n in [1000,10000,100000]:
		var first := []
		var again := []
		var builds := []
		for i in 7:
			start = Time.get_ticks_usec()
			scene.count = n
			scene.reset()
			builds.append(Time.get_ticks_usec()-start)
			var c: Car = scene.rig
			var d: Car.Door = c.gates[c.spec.doors[-1]]
			var at := d.leaf.to_global(Vector3(0.81,0.69,0))
			for seq in [first,again]:
				start = Time.get_ticks_usec()
				var hit := c.pick(at+Vector3.BACK*2,Vector3.FORWARD)
				var ok := c.impact(hit,Vector3.FORWARD,274.4,1)
				seq.append(Time.get_ticks_usec()-start)
				check(ok and d.bend<0,"strike")
			var depth := absf(d.bend)
			if i==0 and n==1000:
				var heavy := Car.new(n,true)
				scene.add_child(heavy)
				var h: Car.Door = heavy.gates[heavy.spec.doors[-1]]
				for k in 2:
					heavy.impact(heavy.pick(at+Vector3.BACK*2,Vector3.FORWARD),Vector3.FORWARD,274.4,1)
				print("rib stock_mm=",depth*1000," reinforced_mm=",absf(h.bend)*1000)
				check(absf(h.bend)<depth and absf(h.bend)>0,"variant")
				heavy.free()
			await physics_frame
		print("EVENT n=",n," reset_us=",summary(builds)," first_us=",summary(first)," repeat_us=",summary(again))
		await sample(n,0,1)
	for active in [1,4]:
		await sample(10000,active,1)
	await sample(10000,4,4)
	scene.free()
	print("SEDAN_SCALE checks=",checks," errors=",errors)
	quit(int(errors!=0))
