extends SceneTree
## Run headless at fixed 60 fps without pacing. Consecutive physics_frame
## timestamps include Godot collision processing and idle-frame overhead.
const Town = preload("res://scripts/research/fabric_planet/house_town.gd")
const IDLE := 300
var town := Town.new()
var failures := []
var result := {}


func _initialize() -> void:
	call_deferred("run")


func check(ok: bool, message: String) -> void:
	if not ok:
		failures.append(message)
		push_error(message)


func stats(a: Array) -> Dictionary:
	var total := 0.0
	for v in a:
		total += v
	a.sort()
	return {"n":a.size(),"median":a[a.size()/2],"p95":a[ceili(0.95*a.size())-1],
		"mean":float(total)/a.size(),"max":a.back(),"total":total}


func totals() -> Dictionary:
	var out := {"secondary":0,"bakes":0,"fallen":0,"decks":0,"roof":0,"packed":0,"bodies":0,"static_shapes":0}
	for h in town.homes:
		check(h.balanced() and h.moving.is_empty() and h.phase==0,"unsettled")
		out.secondary += h.secondary
		out.bakes += h.bakes
		out.fallen += h.rest.size()
		out.decks += h.decks
		out.roof += h.roofs
		out.packed += h.compactions
		out.bodies += h.pile.get_child_count()
		out.static_shapes += h.pile.get_child_count()+h.shell.get_child_count()
	return out


func idle() -> Dictionary:
	for i in 40:
		await physics_frame
	var old := totals()
	var v := town.visits
	var samples := []
	for i in IDLE:
		var t := Time.get_ticks_usec()
		town.tick()
		await physics_frame
		await physics_frame
		samples.append(Time.get_ticks_usec()-t)
	check(totals()==old and town.visits==v,"idle mutation")
	var batch := []
	for i in 21:
		var t := Time.get_ticks_usec()
		for j in 30000:
			town.tick()
		batch.append((Time.get_ticks_usec()-t)/30000.0)
	check(town.visits==v,"idle visited a house")
	return {"frame_pair":stats(samples),"scheduler":stats(batch),"house_visits":town.visits-v,"state":old}


func run() -> void:
	check(Engine.physics_ticks_per_second==60,"requires 60 physics steps per second")
	root.add_child(town)
	result = {"unit":"us","cpu":OS.get_processor_name(),"build":Engine.get_version_info().string,
		"houses":Town.COUNT,"parts":town.plan.count*Town.COUNT}
	var start := Time.get_ticks_usec()
	town.setup()
	result.setup = Time.get_ticks_usec()-start
	result.before = await idle()
	for label in ["1","10","100","waves"]:
		var n := 100 if label=="waves" else int(label)
		var batch := 2 if label=="waves" else 0
		var samples := []
		var slow := 0
		var logic := []
		var impact := 0
		var pack := []
		start = Time.get_ticks_usec()
		town.reset()
		var reset_time := Time.get_ticks_usec()-start
		for i in 10:
			await physics_frame
		start = Time.get_ticks_usec()
		check(town.volley(n,batch),"volley")
		var launch := Time.get_ticks_usec()-start
		while town.busy() and town.ticks<2400:
			var t := Time.get_ticks_usec()
			var old := town.active.size()+town.queued
			var count := town.released
			town.tick()
			logic.append(Time.get_ticks_usec()-t)
			await physics_frame
			await physics_frame
			var dt := Time.get_ticks_usec()-t
			samples.append(dt)
			slow += int(dt>1000000.0/30.0)
			if town.released!=count:
				impact = maxi(impact,dt)
			if town.active.size()+town.queued!=old:
				pack.append(dt)
		if town.busy():
			for i in town.active.slice(0,4):
				for g in town.homes[i].moving:
					if g.body.linear_velocity.length()>0.085 or g.body.angular_velocity.length()>0.14:
						print("UNSTABLE ",i," ",g.ids," ",g.body.position," ",g.body.linear_velocity," ",g.body.angular_velocity)
			push_error("timeout "+str(town.active))
			quit(1)
			return
		var after := await idle()
		check(after.state.decks==3*n and after.state.roof==6*n,"damage")
		check(after.state.bodies==town.released and not town.failed,"body accounting")
		var max_bodies := 0
		for i in Town.COUNT:
			var h := town.homes[i]
			max_bodies = maxi(max_bodies,h.bodies)
			if i>=Town.COUNT-n:
				# 13 bricks struck and 28 unsupported parts before the first
				# secondary collision. Lost supports may cascade again.
				check(h.hits==1 and h.direct-h.secondary==13 and h.lost>=28,"first impact")
				check(h.rest.size()==h.direct+h.lost+h.crushed,"damage accounting")
				check(h.secondary>0 or (h.lost==28 and h.crushed==0),"unexplained failure")
			check(h.shots==int(i>=Town.COUNT-n) and h.hp.count(0)==h.rest.size(),"independent houses")
		var record := {"active":stats(samples),"script":stats(logic),"impact":impact,
			"packing":stats(pack),"peak":town.peak,"visits":town.visits,"after":after,
			"reset":reset_time,"launch":launch,"released":town.released}
		record.over_budget = slow
		record.batch = batch
		if batch:
			record.limit = Town.WAVE_LIMIT
			check(town.peak<=max_bodies*Town.WAVE_LIMIT,"wave peak")
		print("VOLLEY ",label," ",JSON.stringify(record))
		result[label] = record
	print("HOUSE_BENCH ",JSON.stringify(result))
	quit(int(not failures.is_empty()))
