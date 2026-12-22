extends SceneTree
## One shared physics world, fixed 60 Hz simulation, real elapsed microseconds.
const View = preload("res://scripts/research/fabric_planet/m8_range.gd")
const Home = View.Home
const Schedule = preload("res://scripts/research/fabric_planet/mono_schedule.gd")
var homes: Array[Home] = []
var schedule := Schedule.new()
var cache := {}
var failed := false


func _initialize() -> void:
	call_deferred("run")


func stats(a: Array) -> Dictionary:
	a.sort()
	var slow := 0
	for n in a:
		slow += int(n>1000000.0/60)
	return {"median":a[a.size()/2],"p95":a[ceili(a.size()*0.95)-1],"max":a.back(),"n":a.size(),"over_60hz":slow}


func idle() -> Dictionary:
	var before := schedule.visits
	for j in 30:
		await physics_frame
	var times := []
	for j in 300:
		var start := Time.get_ticks_usec()
		schedule.step(1.0/60)
		await physics_frame
		times.append(Time.get_ticks_usec()-start)
	if before!=schedule.visits or not schedule.active.is_empty():
		failed = true
	return {"frame":stats(times),"visits":schedule.visits-before}


func create(n: int) -> void:
	for i in range(homes.size(),n):
		var home := Home.new()
		root.add_child(home)
		home.position = Vector3(i%10*24,0,i/10*24)
		home.setup(cache)
		homes.append(home)


func volley(first: int,count: int,index: int,spacing := 0) -> Dictionary:
	var energy := 1200 if index==0 else 24192
	var start := Time.get_ticks_usec()
	var visits := schedule.visits
	var burst := first+count if spacing==0 else first+1
	for i in range(first,burst):
		if not homes[i].impact(0,View.GUIDE[index],energy):
			failed = true
		schedule.wake(homes[i])
	await physics_frame
	var frames := [Time.get_ticks_usec()-start]
	var peak := 0
	var active := []
	for j in 900:
		if schedule.active.is_empty() and burst==first+count:
			break
		start = Time.get_ticks_usec()
		schedule.step(1.0/60)
		if burst<first+count and (j+1)%spacing==0:
			if not homes[burst].impact(0,View.GUIDE[index],energy):
				failed = true
			schedule.wake(homes[burst])
			burst += 1
		await physics_frame
		var elapsed := Time.get_ticks_usec()-start
		frames.append(elapsed)
		var bodies := 0
		for h in schedule.active:
			bodies += h.debris.active.size()
		peak = maxi(peak,bodies)
		active.append(bodies)
	if active.size()<2 or not schedule.active.is_empty() or peak==0:
		failed = true
		return {"timeout":true}
	for i in range(first,first+count):
		if absf(homes[i].balance())>0.001 or homes[i].deck_losses!=(2 if index==2 else 0):
			failed = true
	return {"homes":count,"spacing":spacing,"first":homes[first].last,"contact":frames[0],"launch":frames[1],
		"sleep":frames.back(),"frames":stats(frames),"peak":peak,"visits":schedule.visits-visits}


# Compare the two geometry paths on the same surviving façade, with
# identical damage, seam overlay, collision and scene-tree operations.
func compare(w: Home.Wall) -> Dictionary:
	var local := []
	var full := []
	for j in 15:
		for k in 2:
			var start := Time.get_ticks_usec()
			if (j+k)%2:
				for i in w.COUNT:
					w._replace(i,{})
				w.skin.corners.clear()
				w.overlay(false)
				full.append(Time.get_ticks_usec()-start)
			else:
				w.refresh()
				local.append(Time.get_ticks_usec()-start)
			await physics_frame
	return {"local":stats(local),"full":stats(full)}


func run() -> void:
	var floor_body := StaticBody3D.new()
	var col := CollisionShape3D.new()
	col.shape = BoxShape3D.new()
	col.shape.size = Vector3(600,1,600)
	col.position.y = -0.5
	floor_body.add_child(col)
	root.add_child(floor_body)
	var data := {"unit":"us","cpu":OS.get_processor_name(),"engine":Engine.get_version_info().string}
	data.empty = await idle()
	var start := Time.get_ticks_usec()
	create(1)
	data.first_setup = Time.get_ticks_usec()-start
	data.one = await idle()
	start = Time.get_ticks_usec()
	create(100)
	data.more_99 = Time.get_ticks_usec()-start
	data.hundred = await idle()
	data.chip = await volley(0,1,0)
	data.chip_geometry = await compare(homes[0].walls[0])
	data.breach = await volley(0,1,1)
	data.breach_geometry = await compare(homes[0].walls[0])
	data.collapse = await volley(0,1,2)
	data.after_one = await idle()
	for j in 3:
		data[["five_chip","five_breach","five_collapse"][j]] = await volley(1,5,j)
	data.after_six = await idle()
	for j in 3:
		data[["wave_chip","wave_breach","wave_collapse"][j]] = await volley(6,5,j,2)
	data.after_eleven = await idle()
	for i in range(11,100):
		if homes[i].hits!=0 or homes[i].visits!=0:
			failed = true
		for w in homes[i].walls:
			if w.builds!=8:
				failed = true
	data.failed = failed
	print("M8_BENCH ",JSON.stringify(data))
	quit(int(failed))
