extends SceneTree
## Timings are host CPU wall time in microseconds, not GPU frame time.
const Car = preload("res://scripts/research/fabric_planet/sedan_car.gd")
const Scene = preload("res://scripts/research/fabric_planet/blender_b2.tscn")
var errors := 0
var stats := [{},{}]


func _initialize() -> void:
	call_deferred("run")


func add(b: int,label: String,value: int) -> void:
	if not stats[b].has(label):
		stats[b][label] = []
	stats[b][label].append(value)


func shots(b: int,round_id: int) -> void:
	var t0 := Time.get_ticks_usec()
	var c := Car.new(10000,false,true,b==1)
	root.add_child(c)
	add(b,"cold" if round_id==0 else "warm",Time.get_ticks_usec()-t0)
	var id: int = c.spec.ids.front_cover
	var base := c.main.mass
	var ray := Vector3.DOWN
	var pose := c.frame(0)
	for x in [1.95,2.55]:
		for z in [-.57,0,.57]:
			var start: Vector3 = pose*Vector3(x,3,z)
			for energy in [216,1200]:
				t0 = Time.get_ticks_usec()
				var h := c.pick(start,ray)
				var t1 := Time.get_ticks_usec()
				if h.get("id")!=id:
					errors += 1
					continue
				var old := c.hit_faces
				c.impact(h,ray,energy,1.0)
				var t2 := Time.get_ticks_usec()
				add(b,"pick",t1-t0)
				add(b,"dent" if energy==216 else "pierce",t2-t1)
				add(b,"query_and_impact",t2-t0)
				if b and (c.hit_faces>old)!=(energy>216):
					errors += 1
				if energy>216 and c.pick(start,ray).get("id")==id:
					errors += 1
				if b:
					add(b,"tiles",c.panels[id].updated)
					add(b,"visited",c.panels[id].visited)
	if c.rebuilds!=1 or not is_equal_approx(c.main.mass+c.loose_kg,base):
		errors += 1
	if round_id==0:
		print("b=",b," shots=12 groups=",c.bodies.size()," builds=",c.rebuilds,
			" lost_kg=",c.loose_kg," faces=",c.hit_faces," models=",c.find_children("*","MeshInstance3D",true,false).size())
	c.free()


func driving(b: int) -> void:
	var scene := Scene.instantiate()
	scene.b2 = b==1
	root.add_child(scene)
	var c: Car = scene.rig
	var t := Time.get_ticks_usec()
	for i in 181:
		await physics_frame
		if i>0:
			add(b,"idle_frame",Time.get_ticks_usec()-t)
		t = Time.get_ticks_usec()
	print("b=",b," parked_visits=",c.visits," bakes=",c.local_bakes," physics=",c.is_physics_processing())
	scene.held = {KEY_W:true}
	for i in 181:
		await physics_frame
		if i>0:
			add(b,"drive_script",c.last_step_us)
			add(b,"drive_frame",Time.get_ticks_usec()-t)
		t = Time.get_ticks_usec()
	scene.launch_crash(16)
	var before := c.impact_count
	for i in 125:
		await physics_frame
		if before<c.impact_count:
			add(b,"cascade_tick",c.last_step_us)
			add(b,"cascade_frame",Time.get_ticks_usec()-t)
		before = c.impact_count
		t = Time.get_ticks_usec()
	if c.crash.count!=1 or c.crash.pending or c.bodies.size()<2:
		errors += 1
	print("b=",b," crash_mps=",c.crash.normal_speed," bodies=",c.bodies.size()," broken=",c.spec.graph.broken,
		" peak_job_us=",c.crash.worst_us," removed_faces=",c.hit_faces)
	scene.free()


func run() -> void:
	for n in 6:
		for i in 2:
			shots((i+n)%2,n)
	for i in 2:
		await driving(i)
	for b in 2:
		for key in stats[b]:
			var rows: Array = stats[b][key]
			rows.sort()
			var n := rows.size()
			print("b=",b," ",key," n=",n," p50=",rows[ceili(n*.5)-1]," p95=",rows[ceili(n*.95)-1]," max=",rows[-1])
	print("B2_BENCH errors=",errors)
	quit(int(errors!=0))
