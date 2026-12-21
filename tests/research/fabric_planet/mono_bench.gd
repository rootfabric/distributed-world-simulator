extends SceneTree
## Headless --fixed-fps 60. Record elapsed time between successive physics
## frames separately from isolated loop and local computation costs.
const Target = preload("res://scripts/research/fabric_planet/mono_target.gd")
const Schedule = preload("res://scripts/research/fabric_planet/mono_schedule.gd")
const Slab = Target.Slab
var schedule := Schedule.new()
var panels := []
var failed := false


func _initialize() -> void:
	call_deferred("run")


func stats(values: Array) -> Dictionary:
	values.sort()
	return {"n":values.size(),"median":values[values.size()/2],
		"p95":values[ceili(values.size()*0.95)-1],"max":values.back()}


func idle() -> Dictionary:
	var visits := schedule.visits
	var checks := []
	var frames := []
	for i in 30:
		await physics_frame
	for j in 21:
		var start := Time.get_ticks_usec()
		for i in 30000:
			schedule.step(1.0/60)
		checks.append((Time.get_ticks_usec()-start)/30000.0)
	for i in 300:
		var start := Time.get_ticks_usec()
		schedule.step(1.0/60)
		await physics_frame
		frames.append(Time.get_ticks_usec()-start)
	if schedule.visits!=visits or not schedule.active.is_empty():
		failed = true
	return {"visits":schedule.visits-visits,"frame":stats(frames),"scheduler":stats(checks)}


func run() -> void:
	var data := {"unit":"us","cpu":OS.get_processor_name(),"engine":Engine.get_version_info().string,
		"walls":1000,"scheduler_batch":30000}
	var floor_body := StaticBody3D.new()
	var col := CollisionShape3D.new()
	col.shape = BoxShape3D.new()
	col.shape.size = Vector3(900,1,900)
	col.position.y = -0.5
	floor_body.add_child(col)
	root.add_child(floor_body)
	data.empty = await idle()
	var start := Time.get_ticks_usec()
	for i in 1000:
		var t := Target.new()
		t.position = Vector3((i%40)*10,0,(i/40)*10)
		root.add_child(t)
		t.setup(1)
		panels.append(t)
	data.setup = Time.get_ticks_usec()-start
	data.before = await idle()
	var subject: Target = panels[0]
	subject.fire(Vector2(3,1.125),84,32)
	schedule.wake(subject)
	var contact := 0
	var finish := 0
	var ticks := 0
	while not schedule.active.is_empty() and ticks<900:
		var prev := subject.slab.revision
		start = Time.get_ticks_usec()
		schedule.step(1.0/60)
		await physics_frame
		ticks += 1
		if prev!=subject.slab.revision:
			contact = Time.get_ticks_usec()-start
		if schedule.active.is_empty():
			finish = Time.get_ticks_usec()-start
	data.impact_frame = contact
	data.compaction_frame = finish
	data.visits = schedule.visits
	data.ticks = ticks
	data.after = await idle()
	for i in panels.size():
		if panels[i].slab.compiles!=(2 if i==0 else 1):
			failed = true
	if contact<=0 or finish<=0 or ticks!=schedule.visits or subject.debris.baked!=1:
		failed = true
	data.impacts = {}
	for joules in [24,96,1200,2352,43008]:
		var solve := []
		var geometry := []
		var bake := []
		var complete := []
		var holes := 0
		for trial in 25:
			subject.slab = Slab.new()
			start = Time.get_ticks_usec()
			subject.slab.strike(Vector2(3,1.125),joules)
			var time := 0
			if not subject.slab.depth.is_empty():
				subject._build()
				time = subject.build_us
			else:
				var begin := Time.get_ticks_usec()
				subject.skin.wall = subject.slab
				subject.overlay(false)
				time = Time.get_ticks_usec()-begin
			complete.append(Time.get_ticks_usec()-start)
			solve.append(subject.slab.last_us)
			bake.append(subject.slab.bake_us)
			geometry.append(time)
			holes = subject.slab.holes
		data.impacts[str(joules)] = {"model":stats(solve),"geometry":stats(geometry),
			"bake_inside_model":stats(bake),"total":stats(complete),"holes":holes}
	data.failed = failed
	print("MONO_BENCH ",JSON.stringify(data))
	quit(int(failed))
