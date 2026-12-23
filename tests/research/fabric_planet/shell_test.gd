extends SceneTree
const Scene = preload("res://scripts/research/fabric_planet/shell_range.tscn")
const Surface = preload("res://scripts/research/fabric_planet/shell_surface.gd")
const Bench = preload("res://scripts/research/fabric_planet/shell_bench.gd")
var checks := 0
var errors := 0
var scene
var bench: Bench


func _initialize() -> void:
	call_deferred("run")


func check(condition: bool,label: String) -> void:
	checks += 1
	if not condition:
		errors += 1
		print("FAIL ",label)


func frames(n: int) -> void:
	for i in n:
		await physics_frame


func reset() -> void:
	scene.reset()
	bench = scene.bench


func report(tag: String,values: Array) -> void:
	values.sort()
	print(tag," n=",values.size()," p50_us=",values[values.size()/2]," p95_us=",values[int(values.size()*0.95)]," max_us=",values.back())


func timing(tag: String) -> void:
	var samples := []
	for i in 300:
		var start := Time.get_ticks_usec()
		await physics_frame
		samples.append(Time.get_ticks_usec()-start)
	report(tag,samples)


func strike(p: Vector3,ray: Vector3,joules: float,compact := false) -> bool:
	var hit := bench.pick(p-ray*2,ray)
	return hit and bench.impact(hit,ray,joules,0.21 if compact else 1.0)


func unbolt(i: int) -> void:
	var bolt: Dictionary = bench.sheet.bolts[i]
	var hit := bench.pick(bolt.at+bolt.normal, -bolt.normal)
	check(hit and hit.bolt==i,"bolt pick")
	if hit:
		bench.impact(hit,-bolt.normal,274.4,1)


func material_test() -> void:
	var sample := func(u: float,v: float): return Vector3(u*2,v,0.0)
	var plate := Surface.new(sample)
	var thick := Surface.new(sample,"steel",0.0016)
	check(absf(plate.original-12.56)<0.00001,"area and mass")
	plate.strike(Vector3(1,0.5,0),Vector3.FORWARD,72,false)
	thick.strike(Vector3(1,0.5,0),Vector3.FORWARD,72,false)
	check(thick.peak<plate.peak and thick.peak>0,"gauge affects dent")
	var soft := Surface.new(sample,"iron")
	soft.strike(Vector3(1,0.5,0),Vector3.FORWARD,72,false)
	check(soft.peak>plate.peak,"iron bends first")
	print("72J steel_mm=",plate.peak*1000," double_gauge_mm=",thick.peak*1000," iron_mm=",soft.peak*1000)
	var strip := Surface.new(sample)
	for y in range(4,21,3):
		strip.strike(Vector3(1,float(y)/24,0),Vector3.FORWARD,1024,true)
	check(strip.lost>0,"perforations")
	# Closed contour through the sheet cuts out a separate unbolted island.
	var ring := Surface.new(sample)
	for edge in [-1,1]:
		for j in range(-3,4):
			ring.strike(Vector3(1+edge*0.25,0.5+j*0.083,0),Vector3.FORWARD,1024,true)
			ring.strike(Vector3(1+j*0.083,0.5+edge*0.25,0),Vector3.FORWARD,1024,true)
	print("cut islands=",ring.releases.size()," detached_kg=",ring.shed," removed_kg=",ring.removed)
	check(ring.shed>0 and ring.anchor_count==4 and ring.mass>0,"interior island")
	check(absf(ring.original-ring.mass-ring.shed-ring.removed)<0.000001,"mass balance")


func run() -> void:
	material_test()
	scene = Scene.instantiate()
	root.add_child(scene)
	bench = scene.bench
	await frames(60)
	var s := bench.sheet
	print("compiled kg=",s.original," patches=",bench.patches.size()," triangles=",s.NX*s.NY*2)
	check(s.original>0 and not bench.jam and bench.rpm==52,"wheel running")
	await timing("spin")
	bench.toggle_motor()
	await frames(60)
	var visits := bench.spin_visits
	await timing("idle")
	check(not bench.is_physics_processing() and bench.spin_visits==visits and bench.bakes==0,"parked")
	var p := s.rest[s.W*10+11]
	var ray := Vector3.FORWARD
	check(not bench.pick(bench.HUB+Vector3.BACK,ray),"open arch")
	check(not bench.pick(p+Vector3.BACK,ray,0.4),"short segment")
	check(strike(p,ray,8) and s.peak==0 and s.spring,"elastic")
	await frames(35)
	check(not s.spring and s.pos==s.rest and not bench.is_physics_processing(),"elastic recovery")
	check(strike(p,ray,72) and s.peak>0 and not s.lost,"plastic")
	print("dent patches=",bench.last_count," peak_mm=",s.peak*1000)
	check(bench.last_count>0 and bench.last_count<s.COUNT,"local update")
	await frames(35)
	check(s.pos!=s.rest,"permanent dent")
	check(strike(p,ray,1024,true) and s.lost>0,"hole")
	check(not bench.pick(p+Vector3.BACK,ray),"through hole")
	await frames(30)
	var query := PhysicsRayQueryParameters3D.create(p+Vector3.BACK,p+ray)
	check(not bench.get_world_3d().direct_space_state.intersect_ray(query),"physics hole")
	var intact := s.rest[10*s.W+54]
	query = PhysicsRayQueryParameters3D.create(intact+Vector3.BACK,intact+ray)
	check(bench.get_world_3d().direct_space_state.intersect_ray(query).get("collider")==bench.body,"intact physics")
	reset()
	p = bench.sheet.rest[10*s.W+11]
	for j in 2:
		scene.flights.launch(p,ray,0.5,64,true)
	await frames(12)
	print("salvo hits=",scene.hits," misses=",scene.flights.misses)
	check(scene.hits==1 and scene.flights.misses==1,"same tick through opening")
	reset()
	await frames(45)
	check(strike(Vector3(0,1.14,0.22),Vector3(0,-0.67,-1).normalized(),274.4),"lip shot")
	await frames(40)
	check(bench.jam and bench.rpm==0 and not bench.sheet.lost,"tyre blocked")
	print("jam=",bench.jam," rpm=",bench.rpm)
	var mass := bench.sheet.original
	for i in 4:
		unbolt(i)
		check(bench.sheet.anchor_count==3-i,"remaining bolts")
		if i<3:
			check(not bench.free_parts,"supported")
	check(bench.free_parts.size()==1 and bench.sheet.mass==0,"one falling body")
	check(absf(bench.free_parts[0].mass-mass)<0.0001,"released mass")
	await frames(230)
	var body: RigidBody3D = bench.free_parts[0]
	print("released y=",body.position.y," rpm=",bench.rpm," contact=",bench.jam," asleep=",body.sleeping)
	check(body.position.y<0.6 and not bench.jam and bench.rpm>50,"cleared wheel")
	# A loose shell that lands on the tyre must still stop the motor.
	body.sleeping = false
	body.position = bench.HUB+Vector3.UP*0.81
	body.linear_velocity = Vector3.DOWN*0.2
	var detected := false
	for i in 70:
		await physics_frame
		if bench.jam and not bench.resting.is_empty():
			detected = true
	check(detected,"secondary contact with detached shell")
	reset()
	var bolt: Dictionary = bench.sheet.bolts[0]
	var at: Vector3 = bolt.at
	for i in 3:
		strike(at,-bolt.normal,72)
	check(bench.sheet.anchor_count==3,"bolt fatigue")
	reset()
	var near: Vector3 = bench.sheet.bolts[0].at+Vector3.RIGHT*0.075
	check(strike(near,ray,1024,true),"material next to mount")
	check(bench.sheet.anchor_count==3 and bench.sheet.lost>0,"torn mount")
	reset()
	scene._show()
	await frames(770)
	check(scene.hits==8 and not scene.demo and scene.bench.free_parts.size()==1,"demo")
	var dent := []
	var tear := []
	var drop := []
	for j in 20:
		reset()
		strike(p,ray,72)
		dent.append(bench.last_us)
		strike(p,ray,1024,true)
		tear.append(bench.last_us)
		for i in 4:
			unbolt(i)
		check(bench.free_parts.size()==1,"perforated body")
		drop.append(bench.last_us)
	report("dent",dent)
	report("perforate",tear)
	report("release",drop)
	scene.queue_free()
	await process_frame
	await process_frame
	print("SHELL_TEST checks=",checks," errors=",errors)
	quit(int(errors!=0))
