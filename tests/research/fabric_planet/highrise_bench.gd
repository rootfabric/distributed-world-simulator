extends SceneTree
## One shared physics world, fixed 60 Hz simulation, real elapsed microseconds.
const Tower = preload("res://scripts/research/fabric_planet/highrise.gd")
const Schedule = preload("res://scripts/research/fabric_planet/mono_schedule.gd")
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


func shoot(t: Tower,wall: int,p: Vector2) -> Dictionary:
	var before := t.deck_losses
	var visits := schedule.visits
	var start := Time.get_ticks_usec()
	if not t.impact(wall,p,24192):
		failed = true
		return {"rejected":true}
	schedule.wake(t)
	await physics_frame
	var samples := [Time.get_ticks_usec()-start]
	var history := []
	var peak := 0
	var peak_tick := 0
	var worst := 0
	var total: int = samples[0]
	var previous := before
	var moving := []
	for tick in range(1,4801):
		if schedule.active.is_empty():
			break
		start = Time.get_ticks_usec()
		schedule.step(1.0/60)
		await physics_frame
		var elapsed := Time.get_ticks_usec()-start
		total += elapsed
		if elapsed>samples[worst]:
			worst = tick
		samples.append(elapsed)
		if t.debris.active.size()>peak:
			peak = t.debris.active.size()
			peak_tick = tick
		if t.deck_losses!=previous:
			history.append({"tick":tick,"lost":t.deck_losses,"us":elapsed})
			previous = t.deck_losses
		if tick%60==0:
			moving.append(t.debris.active.size())
	if t.busy() or samples.size()<3 or schedule.visits-visits!=samples.size()-1:
		failed = true
		for g in t.debris.active.slice(0,16):
			var b: RigidBody3D = g.body
			print("ACTIVE ",b.position," v ",b.linear_velocity.length()," w ",b.angular_velocity.length(),
				" touch ",g.touch," still ",g.get("still",0)," col ",b.get_colliding_bodies().size())
		return {"timeout":true,"moving":moving}
	var data := {"contact":samples[0],"launch":samples[1],"sleep":samples.back(),"peak_bodies":peak,
		"peak_tick":peak_tick,"worst_tick":worst,"lost":t.deck_losses,"sum":total,
		"transitions":history,"active_each_second":moving}
	data.frame = stats(samples)
	return data


func trial(n: int,top: bool) -> Dictionary:
	var t := Tower.new(n)
	root.add_child(t)
	var start := Time.get_ticks_usec()
	t.setup(cache)
	var data := {"levels":n,"top":top,"kg":t.stock,"initial_ratio":t.walls[0].ratio,
		"setup":Time.get_ticks_usec()-start,"shots":[]}
	for wall in t.walls:
		if wall.ratio>=1.0:
			failed = true
	data.before = await idle()
	for p in Tower.GUIDED:
		data.shots.append(await shoot(t,(n-1)*2 if top else 0,p))
		if t.deck_losses or failed:
			break
	data.lost = t.deck_losses
	data.history = t.history
	data.contacts = t.contacts
	data.mass_error = t.balance()
	data.compacted = t.compacted
	data.parked = t.debris.parked.size()
	data.min_center_y = INF
	for g in t.debris.parked:
		data.min_center_y = minf(data.min_center_y,g.body.position.y)
		if not g.body is StaticBody3D or not g.body.position.is_finite() or g.body.position.y< -0.1:
			failed = true
	if absf(t.balance())>0.001 or t.busy() or not t._watch.is_empty() or not t.deck_losses:
		failed = true
	if not top and (t.deck_losses!=n or t.history.size()!=1 or t.hits!=1):
		failed = true
	if top and (t.history.size()<2 or t.hits!=3):
		failed = true
	if not failed:
		data.after = await idle()
	schedule.active.clear()
	t.free()
	await physics_frame
	return data


func run() -> void:
	var floor_body := StaticBody3D.new()
	var col := CollisionShape3D.new()
	col.shape = BoxShape3D.new()
	col.shape.size = Tower.GROUND
	col.position.y = -Tower.GROUND.y/2
	floor_body.add_child(col)
	root.add_child(floor_body)
	var data := {"unit":"us","cpu":OS.get_processor_name(),"engine":Engine.get_version_info().string,"trials":[]}
	data.empty = await idle()
	for n in Tower.HEIGHTS:
		for top in [false,true]:
			var result := await trial(n,top)
			data.trials.append(result)
			print("TRIAL ",n," top ",top," lost ",result.lost," min ",result.min_center_y,
				" compacted ",result.compacted," time ",result.shots.back().get("sum",-1)," failed ",failed)
			if failed:
				break
		if failed:
			break
	data.failed = failed
	print("HIGHRISE_BENCH ",JSON.stringify(data))
	quit(int(failed))
