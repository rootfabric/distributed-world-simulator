extends SceneTree
const Scene = preload("res://scripts/research/fabric_planet/building_range.gd")
var scene: Scene

func _initialize() -> void:
	call_deferred("run")

func run() -> void:
	scene = Scene.new()
	root.add_child(scene)
	await physics_frame
	for attempts in [[0],[0,3,16,22]]:
		scene.reset(false)
		var frames := 0
		var arrivals := []
		var last := 0
		var peak := 0
		while frames<1800:
			if frames in attempts:
				var e := InputEventMouseButton.new()
				e.pressed = true
				e.button_index = MOUSE_BUTTON_LEFT
				var i: int = 8-2*attempts.find(frames)
				e.position = scene.camera.unproject_position(scene.home.walls[i].to_global(Vector3(3,0.66,0.3)))
				var start := Time.get_ticks_usec()
				scene._input(e)
				print("click tick=",frames," busy=",scene._busy()," dispatch_us=",Time.get_ticks_usec()-start)
			var before := Time.get_ticks_usec()
			await physics_frame
			frames += 1
			peak = maxi(peak,Time.get_ticks_usec()-before)
			if scene.shots!=last:
				arrivals.append(frames)
				last = scene.shots
			if frames>=24 and not scene._busy():
				break
		print("input=",attempts," arrivals=",arrivals," at_rest=",frames," peak_interval_us=",peak," hits=",scene.models.map(func(m):return m.hits))
	scene.free()
	quit()
