extends SceneTree
const Scene = preload("res://scripts/research/fabric_planet/sedan_range.tscn")
const Car = preload("res://scripts/research/fabric_planet/sedan_car.gd")
var scene
var errors := 0


func _initialize() -> void:
	call_deferred("run")


func run() -> void:
	scene = Scene.instantiate()
	root.add_child(scene)
	for speed in [7,16,26,-16]:
		scene.reset()
		var c: Car = scene.rig
		var original := c.main.mass
		var side: bool = speed<0
		scene.launch_crash(absf(speed),side)
		var peak := 0
		var start := Time.get_ticks_usec()
		for i in 105:
			await physics_frame
			peak = maxi(peak,Time.get_ticks_usec()-start)
			start = Time.get_ticks_usec()
		var total := c.loose_kg
		for body in c.bodies.values():
			total += body.mass
		var hit := c.crash
		print("crash v=",speed," actual=",hit.normal_speed," lost_j=",hit.joules," work=",hit.spent,
			" ticks=",hit.age," first_us=",hit.first_us," worst_job_us=",hit.worst_us,
			" frame_peak_us=",peak," broken=",c.spec.graph.broken," bodies=",c.bodies.size()," mass=",total," parts=",hit.order)
		if not is_equal_approx(original,total) or hit.count!=1 or hit.pending or hit.spent>hit.joules or hit.spent<=0 or not c.spec.graph.broken:
			errors += 1
		if speed==16:
			var expected := c.spec.graph.broken
			var body_count := c.bodies.size()
			var path := "user://fabric_crash_test.bin"
			if not scene.session.save_file(path):
				errors += 1
			var data: Dictionary = scene.Session.read_file(path)
			scene.reset()
			if not scene.session.restore(data) or scene.rig.spec.graph.broken!=expected or scene.rig.bodies.size()!=body_count:
				print("FAIL crash restore")
				errors += 1
	scene.free()
	print("SEDAN_CRASH errors=",errors)
	quit(int(errors!=0))
