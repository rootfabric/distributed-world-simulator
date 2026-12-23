extends SceneTree
const RangeScene = preload("res://scripts/research/fabric_planet/ev_range.tscn")
const Model = preload("res://scripts/research/fabric_planet/ev_model.gd")
var failures := 0
var checks := 0
var scene


func _initialize() -> void:
	call_deferred("run")


func check(ok: bool,title: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		print("FAIL ",title)


func materials() -> void:
	var m := Model.new()
	print("compile parts=",m.parts.size()," layers=",m.layers.nodes," joints=",m.graph.bonds.size()," mass_kg=",m.groups[0].kg)
	check(m.groups.size()==1 and m.wheels_live.size()==4 and m.layers.nodes>m.parts.size(),"compiled assembly")
	var wheel: int = m.ids.wheel_front_r
	var point: Vector3 = m.parts[wheel].center+Vector3.BACK*0.18
	m.damage(wheel,point,Vector3.FORWARD,216,true)
	check(m.cells[wheel].peak_compression>0 and m.cells[wheel].rim_depth==0 and m.layers.leaks==0,"elastic tread")
	m.damage(wheel,point,Vector3.FORWARD,3072,false)
	check(m.layers.records[wheel].pressure==220 and m.cells[wheel].rim_depth>0 and m.groups.size()==1,"rim independent")
	var door: int = m.ids.door_1
	var core: int = m.ids.core
	for id in [door,core]:
		var p: Dictionary = m.parts[id]
		m.damage(id,p.center+Vector3.BACK*p.size.z/2,Vector3.FORWARD,216)
	print("same_216J iron_mm=",m.cells[door].depth*1000," steel_mm=",m.cells[core].depth*1000," rim_mm=",m.cells[wheel].rim_depth*1000)
	check(m.cells[door].depth>0 and m.cells[core].depth==0 and m.builds==1,"skin before frame")
	m.throttle(true)
	m.consume(1)
	check(m.watts==24000 and m.reserve(m.battery)==m.PACK_J-24000,"four powered")
	var motor: int = m.axle[wheel]
	m.damage(motor,m.parts[motor].center,Vector3.FORWARD,1400)
	check(m.watts==18000 and m.shaft_w(motor)==0 and m.wheels_live.size()==4,"failed motor")
	m.damage(m.battery,m.parts[m.battery].center,Vector3.FORWARD,8000)
	var left := m.reserve(m.battery)
	m.consume(90)
	check(m.pack_failed and m.watts==0 and m.reserve(m.battery)==left,"isolated pack")
	m = Model.new()
	m.throttle(true)
	m.consume(80)
	check(m.watts==0 and m.reserve(m.battery)==0 and m.lit.is_empty(),"depleted")
	m = Model.new()
	m.throttle(true)
	var beam: int = m.ids.front
	m.damage(beam,m.parts[beam].center,Vector3.LEFT,67600)
	print("frame split groups=",m.groups.size()," wheels=",m.wheels_live.size()," watts=",m.watts)
	check(m.groups.size()>1 and m.wheels_live.size()==2 and m.watts==12000,"front separation")


func frames(count: int) -> void:
	for i in count:
		await physics_frame


func report(tag: String,samples: Array) -> void:
	samples.sort()
	print(tag," n=",samples.size()," p50_us=",samples[samples.size()/2]," p95_us=",samples[int(samples.size()*0.95)]," max_us=",samples.back())


func benchmark(tag: String) -> void:
	var samples := []
	for i in 300:
		var now := Time.get_ticks_usec()
		await physics_frame
		samples.append(Time.get_ticks_usec()-now)
	report(tag,samples)


func fire(id: int,offset: Vector3,ammo: int) -> void:
	scene._select(ammo)
	var target: Vector3 = scene.car.forms[id].global_position+offset
	scene.shoot(scene.camera.unproject_position(target))


func run() -> void:
	materials()
	scene = RangeScene.instantiate()
	root.add_child(scene)
	await frames(4)
	var c = scene.car
	var m = c.model
	await benchmark("parked")
	check(c.parked and c.main.freeze and not c.is_physics_processing() and c.visits==0 and m.builds==1 and m.dispatches==1,"idle")
	scene.held = {KEY_W:true}
	await benchmark("driving")
	print("drive m=",c.main.position.x," speed_mps=",c.speed()," charge_j=",m.reserve(m.battery)," builds=",m.builds," dispatch=",m.dispatches)
	check(c.speed()>8 and c.main.position.x>30 and m.reserve(m.battery)<m.PACK_J and m.builds==1 and m.dispatches==2,"drive from grid")
	scene.held = {KEY_SPACE:true}
	await frames(160)
	check(c.parked and m.watts==0,"brake to sleep")
	scene.held = {KEY_S:true}
	await frames(60)
	check(c.speed()<-2,"reverse")
	scene.reset()
	scene.held = {KEY_A:true,KEY_W:true}
	await frames(108)
	check(scene.car.main.position.z < -1,"steering")
	scene.reset()
	c = scene.car
	m = c.model
	fire(m.ids.door_1,Vector3.ZERO,0)
	fire(m.ids.door_1,Vector3.ZERO,0)
	check(scene.flights.peak==2,"overlapping rounds")
	await frames(60)
	check(scene.hits==2 and c.forms[m.ids.door_1].shape is ConvexPolygonShape3D and c.bodies.size()==1,"dent without split")
	check(m.elastic.is_empty(),"spring recovered")
	scene.reset()
	c = scene.car
	m = c.model
	var wheel: int = m.ids.wheel_front_r
	fire(wheel,Vector3(-0.29,0.15,0.18),2)
	await frames(40)
	print("tyre leaks=",m.layers.leaks," hits=",scene.hits," last=",c.last_hit)
	check(m.layers.leaks==1 and m.wheels_live.size()==4 and c.bodies.size()==1,"puncture")
	var kg: float = c.main.mass
	fire(wheel,Vector3.ZERO,3)
	await frames(18)
	check(m.wheels_live.size()==3 and m.owner[wheel]!=0 and c.bodies.size()==m.groups.size(),"wheel detached")
	var sum := 0.0
	for b in c.bodies.values():
		sum += b.mass
		check(b.linear_velocity.length()<18,"bounded transfer")
	check(absf(kg-sum)<0.01,"mass conserved")
	print("split bodies=",c.bodies.size()," rebuilds=",c.rebuilds," impact_us=",c.last_us)
	await benchmark("after_split")
	await frames(400)
	for uid in c.bodies:
		print("uid=",uid," pos=",c.bodies[uid].position," asleep=",c.bodies[uid].sleeping)
	print("sleep=",c.parked," debris=",c.debris.size()," visits=",c.visits)
	check(c.parked and not c.debris and not c.is_physics_processing(),"fragments settle")
	scene.held = {KEY_W:true}
	await frames(90)
	print("three drive m=",c.main.position.x," speed_mps=",c.speed()," watts=",m.watts)
	check(m.watts==18000 and m.shaft_w(m.axle[wheel])==0 and c.speed()>0.3,"limp drive")
	scene.reset()
	c = scene.car
	m = c.model
	fire(m.battery,Vector3.BACK*0.79,3)
	await frames(16)
	scene.held = {KEY_W:true}
	await frames(120)
	print("battery ",c.last_hit," ",m.pack_failed," ",m.reserve(m.battery)," ",c.speed())
	check(m.pack_failed and m.watts==0 and m.reserve(m.battery)==m.PACK_J and absf(c.speed())<0.5,"shot pack")
	var samples := []
	for i in 32:
		scene.reset()
		c = scene.car
		m = c.model
		var direction: Vector3 = (c.forms[wheel].global_position-scene.camera.position).normalized()
		var hit: Dictionary = c.pick(scene.camera.position,direction)
		c.impact(hit,direction,43008,1)
		check(m.wheels_live.size()==3,"repeat break")
		samples.append(c.last_us)
	report("wheel_impact",samples)
	scene.queue_free()
	await process_frame
	await process_frame
	print("EV_TEST checks=",checks," failures=",failures)
	quit(1 if failures else 0)
