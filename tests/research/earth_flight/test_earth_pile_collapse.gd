extends SceneTree
## Same two tower strikes with ten batches of cubes or an empty range.
## Use --fixed-fps 60 to measure elapsed CPU + solver time without pacing.
const Buildings = preload("res://scripts/world/earth/earth_buildings.gd")
const Solver = preload("res://scripts/world/earth/earth_region_solver.gd")
const BATCHES := 10
const STRIKE := 450
const END := 720

class Wire:
	var failed := false
	func send(_msg: Dictionary) -> void:
		pass


func _initialize() -> void:
	call_deferred("run")


func run() -> void:
	Engine.max_physics_steps_per_frame = 2
	var scene := Buildings.new()
	root.add_child(scene)
	scene.setup(true,true)
	scene.bind_terrain(Buildings.Excavation.new())
	scene.enable_objects()
	var solver := Solver.new()
	solver.setup("B",Wire.new(),scene.objects,scene)
	var loose := solver.loose
	var batches := 0 if "--empty" in OS.get_cmdline_user_args() else BATCHES
	var delay := 300 if "--settled" in OS.get_cmdline_user_args() else 0
	var started := Time.get_ticks_usec()
	var struck := started
	var mark := started
	var saw_fall := false
	for tick in END+delay+1:
		if tick%45==0 and tick<45*batches:
			loose.launch(solver,loose.next_batch*loose.COUNT,Vector3(18,0,10),0.,"drop",0.)
			loose.next_batch += 1
		if tick==STRIKE+delay:
			struck = Time.get_ticks_usec()
			for i in 2:
				var b := scene.towers.models[i]
				var eye := b.position+Vector3(0,0.66,6)
				var hit := scene.towers.intersect(eye,eye+Vector3.FORWARD*5)
				scene.towers.impact(hit,Vector3.FORWARD,43008)
		if tick%60==0:
			var now := Time.get_ticks_usec()
			var moving := 0
			for i in 2:
				var groups: Array = scene.towers.models[i].debris.active
				moving += groups.size()
				for group in groups:
					if group.body.linear_velocity.y < -1.:
						saw_fall = true
			print(tick," ms=",roundi((now-mark)*.001)," cubes=",loose.bodies.size(),
				" parked=",loose.rest.parked.size()," moving=",moving)
			mark = now
		await physics_frame
	var floors: int = scene.towers.models[0].deck_losses+scene.towers.models[1].deck_losses
	var expected := batches*loose.COUNT
	var passed := floors==10 and saw_fall and loose.bodies.size()==expected and loose.rest.parked.size()>=expected*.85
	print("EARTH_PILE_COLLAPSE ms=",roundi((Time.get_ticks_usec()-started)*.001),
		" collapse_ms=",roundi((Time.get_ticks_usec()-struck)*.001)," floors=",floors," saw_fall=",saw_fall," pass=",passed)
	quit(0 if passed else 1)
