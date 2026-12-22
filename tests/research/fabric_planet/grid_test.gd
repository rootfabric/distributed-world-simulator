extends SceneTree
const Demo = preload("res://scripts/research/fabric_planet/grid_range.tscn")
const Model = preload("res://scripts/research/fabric_planet/grid_assembly.gd")
var checks := 0
var errors := 0
var scene


func _initialize() -> void:
	call_deferred("run")


func check(ok: bool,label: String) -> void:
	checks += 1
	if not ok:
		errors += 1
		print("FAIL ",label)


func model_test() -> void:
	var generic := Model.new()
	generic.source = generic.part("cell",Vector3.ZERO,Vector3.ONE,1,0)
	var a := generic.part("strut",Vector3.UP,Vector3.ONE,1,0)
	var b := generic.part("load",Vector3.UP*2,Vector3.ONE,1,0,2.5)
	generic.join_parts(generic.source,a,0,0.01)
	generic.join_parts(a,b,0,0.01)
	generic.compile()
	check(generic.supplied(a) and generic.watts==2.5,"unwired default supply")
	generic.strike(a,200)
	check(not generic.supplied(b) and generic.groups.size()==3 and generic.watts==0,"separate islands")
	var times := []
	for wood in [true,false]:
		var m := Model.new()
		m.lamp(wood)
		var initial: float = m.groups[0].kg
		m.strike(m.ids.left5,80)
		check(m.groups.size()==(2 if wood else 1),"material threshold")
		check(m.lit.size()==4,"alternate path")
		if not wood:
			m.strike(m.ids.left5,48)
			check(m.groups.size()==2,"progressive damage")
		m.restore()
		for i in 8:
			for j in 8:
				m.strike(m.ids["left"+str(i)],360)
				check(m.lit.size()==(0 if i==4 else 4),"one path or contact loss")
				m.strike(m.ids["right"+str(j)],360)
				times.append(m.last_us)
				check(m.lit.is_empty() and not m.supplied(m.ids.head1),"both paths cut")
				var kg := 0.0
				for g in m.groups.values():
					kg += g.kg
					for id in g.ids:
						check(m.supplied(id)==g.ids.has(m.source),"no phantom power")
				check(absf(kg-initial)<1e-8,"mass")
				m.restore()
		for i in 1000:
			m.toggle()
		check(m.closed and m.watts==5.5,"switch")
		m.consume(1000)
		m.restore()
		check(m.energy==0 and m.watts==0 and not m.supplied(m.source),"empty battery stays empty")
	times.sort()
	print("GRAPH cuts=",times.size()," median_us=",times[64]," p95_us=",times[121])


func verify_bodies(expected: int) -> void:
	var grid = scene.grid
	var m = grid.model
	check(m.groups.size()==expected and grid.objects.size()==expected,"component count")
	var total := 0
	var lit := 0
	for uid in m.groups:
		var body: PhysicsBody3D = grid.objects[uid]
		var n := PhysicsServer3D.body_get_shape_count(body.get_rid())
		check(n==m.groups[uid].ids.size(),"collider membership")
		total += n
		for id in m.groups[uid].ids:
			check(grid.shapes[id].get_parent()==body,"part ownership")
	for light in grid.lights.values():
		lit += int(light.visible)
	check(total==28 and lit==m.lit.size(),"intact shapes and actual lights")


func settle() -> void:
	for i in 1200:
		if not scene.grid.active:
			break
		await physics_frame
	check(not scene.grid.active and not scene.grid.is_physics_processing(),"parked "+str(scene.grid.active.keys()))


func run() -> void:
	model_test()
	scene = Demo.instantiate()
	root.add_child(scene)
	await physics_frame
	var grid = scene.grid
	var m: Model = grid.model
	verify_bodies(1)
	var before: float = scene._remaining()
	for i in 600:
		await physics_frame
	check(absf(before-scene._remaining()-55.0)<0.001,"charge deadline")
	check(not scene.is_physics_processing() and grid.ticks==0 and m.builds==1,"no lamp physics callbacks")
	scene._manual("switch")
	check(m.supplied(m.ids.led1) and not m.lit and scene.battery.is_stopped(),"switch off leaves bus live")
	var left := m.energy
	for i in 60:
		await physics_frame
	scene._manual("switch")
	check(m.energy==left and m.builds==1,"no switch rebuild")
	scene._manual("led2")
	check(m.lit.size()==3 and m.watts==4.125,"local LED failure")
	var old_led = grid.objects[m.ids.led2]
	scene._manual("left5")
	check(m.lit.size()==3 and grid.objects[m.ids.led2]==old_led,"unrelated body retained")
	verify_bodies(3)
	await settle()
	scene._manual("right5")
	check(m.lit.is_empty() and scene.battery.is_stopped(),"blackout immediately")
	verify_bodies(5)
	var last := m.energy
	await settle()
	var y: float = grid.shapes[m.ids.head1].global_position.y
	print("COLLAPSE y=",y," energy=",m.energy," kg=",m.groups[0].kg)
	check(y<2.0,"head fell")
	var visits: int = grid.ticks
	for i in 120:
		await physics_frame
	check(m.energy==last and grid.ticks==visits and scene.panel.is_stopped(),"idle")
	scene._manual("head2")
	verify_bodies(9)
	await settle()
	scene._manual("repair")
	verify_bodies(1)
	check(m.lit.size()==4 and m.energy==last and not m.graph.broken,"restore without charging")
	scene._manual("foot")
	check(m.lit.size()==4 and not m.supplied(m.ids.foot),"ungrounded still powered")
	verify_bodies(2)
	await settle()
	check(grid.shapes[m.ids.head1].global_position.y<1.4,"fallen powered assembly")
	scene._manual("battery")
	check(m.watts==0 and m.supplied(m.source),"detached source")
	scene._manual("repair")
	scene._manual("break_switch")
	check(m.watts==0 and not m.toggle(),"lost contact")
	scene._manual("repair")
	scene._manual("left5")
	scene._manual("right5")
	for i in 10:
		await physics_frame
	var at: Vector3 = grid.shapes[m.ids.head2].global_position
	scene._manual("head2")
	check(at.distance_to(grid.shapes[m.ids.head2].global_position)<0.0001,"moving fragment pose")
	await settle()
	scene._manual("repair")
	check(not grid.active and m.groups.size()==1,"repair")
	scene.battery.stop()
	m.energy = m.watts*0.05
	scene._start_power()
	for i in 8:
		await physics_frame
	check(m.energy==0 and m.watts==0 and scene.panel.is_stopped(),"deadline expires")
	scene._reset(true)
	for i in 650:
		await physics_frame
	await settle()
	check(scene.stage==6 and not scene.grid.model.lit,"demo")
	verify_bodies(9)
	scene.queue_free()
	await process_frame
	await process_frame
	print("GRID_TEST checks ",checks," errors ",errors)
	quit(int(errors>0))
