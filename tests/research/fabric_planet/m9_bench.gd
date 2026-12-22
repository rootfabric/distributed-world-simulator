extends SceneTree
## One shared physics world, fixed 60 Hz simulation, real elapsed microseconds.
const Tower = preload("res://scripts/research/fabric_planet/m9_tower.gd")
const Schedule = preload("res://scripts/research/fabric_planet/mono_schedule.gd")
var homes: Array[Tower] = []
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
		var t := Tower.new()
		t.position = Vector3((i%10)*36,0,(i/10)*36)
		t.layer = 2<<(i%10)
		root.add_child(t)
		t.secondary = i!=0
		t.setup(cache)
		homes.append(t)


func volley(group: Array,point: Vector2) -> Dictionary:
	var start := Time.get_ticks_usec()
	var visits := schedule.visits
	for t in group:
		if not t.impact(Tower.TOP*2,point,24192):
			failed = true
		schedule.wake(t)
	await physics_frame
	var frames := [Time.get_ticks_usec()-start]
	var peak := 0
	var transitions := []
	var total := 0
	var previous := 0
	for j in 1800:
		if schedule.active.is_empty():
			break
		start = Time.get_ticks_usec()
		schedule.step(1.0/60)
		await physics_frame
		var elapsed := Time.get_ticks_usec()-start
		frames.append(elapsed)
		var bodies := 0
		var losses := 0
		for t in group:
			bodies += t.debris.active.size()
			losses += t.deck_losses
		peak = maxi(peak,bodies)
		total += elapsed
		if losses!=previous:
			transitions.append({"tick":j+1,"decks":losses,"us":elapsed,"bodies":bodies})
			previous = losses
	if frames.size()<3 or not schedule.active.is_empty() or peak==0:
		failed = true
		return {"timeout":true}
	for h in group:
		if absf(h.balance())>0.001 or h.busy():
			failed = true
	return {"contact":frames[0],"launch":frames[1],"sleep":frames.back(),
		"frames":stats(frames),"sum":total+frames[0],"peak":peak,"visits":schedule.visits-visits,
		"transitions":transitions}


func trial(group: Array) -> Dictionary:
	var stages := []
	for point in Tower.GUIDED:
		stages.append(await volley(group,point))
		if failed:
			break
	var towers := []
	for t in group:
		if (t.secondary and t.history.size()<3) or (not t.secondary and t.deck_losses!=1):
			failed = true
		towers.append({"decks":t.deck_losses,"mass_error":t.balance(),"history":t.history,
			"contacts":t.events,"parked":t.debris.parked.size()})
	return {"shots":stages,"towers":towers}


func run() -> void:
	var floor_body := StaticBody3D.new()
	var col := CollisionShape3D.new()
	col.shape = BoxShape3D.new()
	col.shape.size = Vector3(800,1,800)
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
	for name in ["control","single","three"]:
		var group: Array = {"control":[homes[0]],"single":[homes[1]],"three":homes.slice(2,5)}[name]
		data[name] = await trial(group)
		if failed:
			break
		data["idle_"+name] = await idle()
	for i in range(5,100):
		if homes[i].hits!=0 or homes[i].busy() or homes[i].decks.size()!=5:
			failed = true
		for w in homes[i].walls:
			if w.builds!=8:
				failed = true
	data.failed = failed
	print("M9_BENCH ",JSON.stringify(data))
	quit(int(failed))
