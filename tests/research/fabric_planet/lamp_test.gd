extends SceneTree
const Scene = preload("res://scripts/research/fabric_planet/lamp_range.tscn")
const Circuit = preload("res://scripts/research/fabric_planet/lamp_circuit.gd")
var errors := 0
var checks := 0


func _initialize() -> void:
	call_deferred("run")


func check(ok: bool,label: String) -> void:
	checks += 1
	if not ok:
		errors += 1
		if errors<15:
			print("FAIL ",label)


func model() -> void:
	var c := Circuit.new()
	var full := c.kg
	var watts: float = c.output().watts
	var thin := Circuit.new(0.035e-6)
	check(thin.output().watts<watts,"R2 wire cross section")
	var ids := Circuit.LEDS+Circuit.WIRES+["battery","switch"]
	for mask in 512:
		var n := 0
		var kg := full
		for i in ids.size():
			var broken := bool(mask&(1<<i))
			c.set_intact(ids[i],not broken)
			if broken:
				kg -= c.parts[ids[i]].kg
			elif i<4:
				n += 1
		var out := c.output()
		var expected := n if mask<16 else 0
		check(c.error=="" and out.branches.size()==expected,"topology %d"%mask)
		check(absf(c.kg-kg)<1e-8,"mass %d"%mask)
		var amps := 0.0
		if expected:
			amps = 3.0/(12.0/n+0.035+1.68e-8*(0.95+1.26+2.63)/0.35e-6)
		check(absf(amps-out.amps)<1e-8 and absf(out.watts-6.0*amps)<1e-8,"analytical current")
		check(absf(out.watts-out.heat-3.0*amps)<1e-8,"power balance")
		for id in out.branches:
			check(c.parts[id].intact and absf(out.branches[id]*n-amps)<1e-8,"branch current")
	c = Circuit.new()
	var start := Time.get_ticks_usec()
	for i in 10000:
		c.toggle()
	var us := Time.get_ticks_usec()-start
	check(c.builds==1 and c.solves==1 and c.closed,"switch cached")
	var times := []
	for i in 500:
		c.set_intact("led3",i%2==1)
		times.append(c.last_us)
	times.sort()
	print("CACHE toggles=10000 us=",us," rebuilds=500 median_us=",times[250]," p95_us=",times[474])
	c.advance(10)
	var remaining := c.energy
	check(absf(remaining-(Circuit.CAPACITY_J-10*watts))<1e-7,"energy spent")
	c.toggle()
	c.advance(1000)
	check(remaining==c.energy,"open switch idle")
	c.toggle()
	c.set_intact("upper",false)
	c.advance(1000)
	check(remaining==c.energy,"wire disconnected")
	c.set_intact("upper",true)
	check(c.advance(1000) and c.energy==0 and c.output().watts==0,"empty")
	c.toggle()
	c.toggle()
	c.set_intact("battery",false)
	c.set_intact("battery",true)
	check(c.energy==0 and not c.output().branches,"no energy from repairs")


func run() -> void:
	model()
	var scene := Scene.instantiate()
	root.add_child(scene)
	await physics_frame
	var lamp = scene.lamp
	var c: Circuit = lamp.circuit
	var kg := c.kg
	var solid: StaticBody3D = lamp.solid
	check(solid.get_child_count()==12 and lamp.detached.is_empty(),"single compound")
	for id in scene.TITLE:
		var pixel: Vector2 = scene.camera.unproject_position(c.parts[id].at)
		var hit: String = lamp.pick(scene.camera.project_ray_origin(pixel),scene.camera.project_ray_normal(pixel))
		check(hit==id,"pick "+id+" got "+hit)
	print("FULL kg=",kg," watts=",c.output().watts)
	scene._manual("switch")
	var initial := c.energy
	for i in 120:
		await physics_frame
	check(not scene.is_physics_processing() and scene.clock.is_stopped() and c.energy==initial,"off idle")
	scene._manual("switch")
	var led = lamp.modules.led2
	scene._manual("led2")
	check(lamp.detached.led2 is RigidBody3D and lamp.detached.led2.mass>0,"dynamic debris")
	check(not lamp.lights.led2.visible and lamp.lights.led3.visible and c.output().branches.size()==3,"three lights")
	print("THREE watts=",c.output().watts," kg=",c.kg)
	scene._manual("upper")
	check(not c.output().branches and not scene.is_physics_processing(),"cut")
	check(not lamp.damage("upper") and not lamp.damage("post"),"idempotent")
	for i in 900:
		if lamp.active.is_empty():
			break
		await physics_frame
	check(lamp.parked.size()==2 and not lamp.is_physics_processing(),"park")
	check(absf(kg-c.kg-c.parts.led2.kg-c.parts.upper.kg)<1e-8,"attached and separated")
	var visits: int = lamp.contacts
	var solves := c.solves
	for i in 120:
		await physics_frame
	check(visits==lamp.contacts and c.solves==solves and c.energy==initial,"broken idle")
	print("CUT power=",c.output().watts," parked=",lamp.parked.size()," idle_visits=",lamp.contacts-visits)
	scene._manual("repair")
	check(c.output().branches.size()==3,"wire restored only")
	scene._manual("repair")
	check(lamp.modules.led2==led and lamp.solid==solid and led.get_parent()==solid and c.kg==kg,"same objects")
	for id in ["lower","return","battery","break_switch"]:
		scene._manual(id)
		check(not c.output().branches,"cut "+id)
		if id=="break_switch":
			check(not c.toggle(),"broken switch")
		scene._manual("repair")
		check(c.output().branches.size()==4 and c.energy==initial,"repair "+id)
	scene._manual("switch")
	for id in Circuit.LEDS:
		scene._manual(id)
	scene._manual("battery")
	scene._manual("return")
	for i in 1200:
		if lamp.active.is_empty():
			break
		await physics_frame
	print("MULTI parked=",lamp.parked.size()," active=",lamp.active.keys())
	check(lamp.parked.size()==6 and not lamp.active,"six simultaneous fragments settle")
	while lamp.detached:
		scene._manual("repair")
	check(not c.closed and not c.output().branches and c.energy==initial,"repair with open switch")
	scene._manual("switch")
	check(c.output().branches.size()==4 and solid.get_child_count()==12,"all modules back")
	c.energy = 0.01
	await physics_frame
	check(c.energy==0 and not lamp.lights.led1.visible and not scene.is_physics_processing(),"discharge")
	scene._reset(true)
	for i in 660:
		await physics_frame
	check(not scene.auto and scene.stage==6 and scene.lamp.circuit.builds==5 and scene.lamp.detached.is_empty(),"demo")
	for gap in range(10,61):
		scene._reset()
		scene._manual("led2")
		for i in gap:
			await physics_frame
		scene._manual("upper")
		for i in 600:
			if not scene.lamp.active:
				break
			await physics_frame
		for id in scene.lamp.active:
			var body: RigidBody3D = scene.lamp.detached[id]
			print("DELAY ",gap," ",id," pos=",body.position," contacts=",body.get_contact_count()," v=",body.linear_velocity.length()," spin=",body.angular_velocity.length())
		check(scene.lamp.parked.size()==2 and JSON.parse_string(scene.status).parked==2,"delayed parking "+str(gap))
	scene.queue_free()
	await process_frame
	await process_frame
	print("LAMP_TEST checks ",checks," errors ",errors)
	quit(int(errors>0))
