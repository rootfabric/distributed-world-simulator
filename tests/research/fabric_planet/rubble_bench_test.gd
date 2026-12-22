extends SceneTree
## The same driver runs unchanged against the old and new material models.
const Scene = preload("res://scripts/research/fabric_planet/building_range.gd")
const Tower = Scene.Tower
var scene: Scene
var errors := 0
var cases := 0


func _initialize() -> void:
	call_deferred("run")


func check(ok: bool,label: String) -> void:
	if not ok:
		print("FAIL ",label)
		errors += 1


func settle() -> Dictionary:
	var peak := 0
	var steps := 0
	var slow := 0
	var begin := Time.get_ticks_usec()
	var prior := begin
	while scene._busy() and steps<2100:
		var active := 0
		for b in scene.models:
			active += b.debris.active.size()
		peak = maxi(peak,active)
		await physics_frame
		var now := Time.get_ticks_usec()
		slow = maxi(slow,now-prior)
		prior = now
		steps += 1
	check(not scene._busy(),"settle")
	for b in scene.models:
		check(absf(b.balance())<0.001,"balance")
	return {"steps":steps,"peak":peak,"run_us":prior-begin,"slow_us":slow}


func target(b: Tower) -> Dictionary:
	# Shoot vertically at the largest exposed fragment. No target ids or
	# wall indices survive between impacts. Other bodies can occlude it.
	var best := {}
	var kg := 0.0
	for i in b.debris.parked.size():
		var g: Dictionary = b.debris.parked[i]
		if g.kg<=kg:
			continue
		var parts: Array = g.parts.duplicate()
		parts.sort_custom(func(l,r):return l.get_volume()>r.get_volume())
		for part in parts:
			var p: Vector3 = g.body.to_global(part.get_center())
			var hit := Scene.Trace.new().cast([b],p+Vector3.UP*30,p+Vector3.DOWN*10)
			if hit.get("kind")=="parked" and hit.key==i:
				best = hit
				kg = g.kg
				break
	return best


func series(b: Tower,levels: int) -> void:
	var sample := []
	for power in [0,0,1]:
		var hit := target(b)
		check(not hit.is_empty(),"visible target")
		if hit.is_empty():
			return
		var at: Vector3 = hit.at
		var kg: float = b.debris.parked[hit.key].kg
		var start := Time.get_ticks_usec()
		hit = Scene.Trace.new().cast([b],at+Vector3.UP*30,at+Vector3.DOWN*10)
		var traced := Time.get_ticks_usec()
		var action := b.strike_visible(hit,Vector3.DOWN,Scene.ENERGIES[power])
		scene.schedule.wake(b)
		var done := Time.get_ticks_usec()
		var stats := await settle()
		stats.merge({"energy":Scene.ENERGIES[power],"kg":kg,"pick_us":traced-start,
			"direct_us":done-traced,"action":action,"count":b.debris.parked.size(),
			"splits":b.debris.splits})
		sample.append(stats)
	var before := scene.schedule.visits
	var begin := Time.get_ticks_usec()
	for tick in 120:
		await physics_frame
	var idle := Time.get_ticks_usec()-begin
	check(before==scene.schedule.visits,"idle visits")
	print("SERIES ",JSON.stringify({"floors":levels,"id":b.material_id,"shots":sample,
		"idle120_us":idle,"idle_visits":scene.schedule.visits-before}))
	cases += 1


func run() -> void:
	scene = Scene.new()
	root.add_child(scene)
	await physics_frame
	for levels in [0,3,5]:
		scene.floors = maxi(3,levels)
		scene.top = false
		scene.power = 1
		scene.reset(false)
		if OS.has_environment("FABRIC_GROUND") and "ground_id" in scene.models[0].clashes:
			for b in scene.models:
				b.clashes.ground_id = OS.get_environment("FABRIC_GROUND")
		await physics_frame
		if levels==0:
			for b in scene.models:
				var size := Vector3(2,0.24,4.8)
				b.stock += b.deck_mass()/3
				b._queue([AABB(-size/2,size)],Transform3D(Basis.IDENTITY,Vector3(0,0.125,7)),Vector3.ZERO,Vector3.ZERO)
				scene.schedule.wake(b)
			await settle()
		else:
			var collapse := []
			for k in 3:
				scene._guide()
				collapse.append(await settle())
			var counts := []
			for b in scene.models:
				counts.append({"id":b.material_id,"parked":b.debris.parked.size(),
					"pairs":b.clashes.pairs if "clashes" in b else 0,
					"bends":b.bends,"splits":b.debris.splits})
				if b.has_method("pile_stats"):
					counts.back().merge(b.pile_stats())
			print("COLLAPSE ",JSON.stringify({"floors":levels,"shots":collapse,"counts":counts}))
			for b in scene.models:
				check(b.deck_losses==levels,"base collapse")
		for b in scene.models:
			await series(b,levels)
	check(cases==9,"complete")
	print("BENCH series=",cases," failures=",errors)
	scene.free()
	quit(1 if errors else 0)
