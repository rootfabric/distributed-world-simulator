extends SceneTree
## Elapsed microseconds. Long batches avoid timer quantisation on the sleep path.
const Stock = preload("res://scripts/research/fabric_planet/brick_stock.gd")
const Wall = Stock.Wall
const BATCH := 30000
const SAMPLES := 21
const TRIALS := 24
var failed := false


func _initialize() -> void:
	call_deferred("run")


func check(ok: bool, message: String) -> void:
	if not ok:
		push_error(message)
		failed = true


func stats(samples: Array) -> Dictionary:
	samples.sort()
	var total := 0.0
	for sample in samples:
		total += sample
	return {"n":samples.size(),"mean":total/samples.size(),"median":samples[samples.size()/2],
		"p95":samples[ceili(0.95*samples.size())-1],"max":samples.back()}


func idle(s: Stock) -> Dictionary:
	var ticks := []
	var base := []
	var cached := []
	var projection := []
	var bake := s.wall.bakes
	var publications := s.publications
	var revision := s.public_revision
	var touched := 0
	for sample in SAMPLES:
		var start := Time.get_ticks_usec()
		for k in BATCH:
			touched += int(false)
		base.append(float(Time.get_ticks_usec()-start)/BATCH)
		start = Time.get_ticks_usec()
		for k in BATCH:
			touched += int(s.step_wall())
		ticks.append(float(Time.get_ticks_usec()-start)/BATCH)
		start = Time.get_ticks_usec()
		for k in BATCH:
			touched += int(Stock.Rules.blocked(s.wall.barriers,Vector2(-7,-1)))
		cached.append(float(Time.get_ticks_usec()-start)/BATCH)
		start = Time.get_ticks_usec()
		for k in 1000:
			var rows := s.projections(s.walls,0)
			touched += int(Stock.Rules.blocked(s.wall.barriers,Vector2(-7,-1)))
			touched += int(rows.size()!=1)
		projection.append(float(Time.get_ticks_usec()-start)/1000)
	check(touched==0 and bake==s.wall.bakes and publications==s.publications and
		revision==s.public_revision,"idle changes")
	return {"wall_step":stats(ticks),"empty_loop":stats(base),
		"uncached_projection_and_probe":stats(projection),"cached_probe":stats(cached),
		"ticks":SAMPLES*BATCH,"bakes":s.wall.bakes-bake,"publications":s.publications-publications}


func sizes() -> Dictionary:
	var out := {}
	for width in [10,20,40,80]:
		var wall := Wall.new(width)
		var bake := []
		var asleep := []
		for j in SAMPLES:
			wall.compile()
			bake.append(wall.last_bake_us)
			var start := Time.get_ticks_usec()
			for k in BATCH:
				wall.tick()
			asleep.append(float(Time.get_ticks_usec()-start)/BATCH)
		check(wall.balanced() and wall.weak.is_empty(),"width stability")
		out[str(wall.count)] = {"forced_compile":stats(bake),"sleep_tick":stats(asleep)}
	return out


func run() -> void:
	var s := Stock.new()
	check(s.setup(["P1","P2"]),"setup")
	var wall := s.wall
	var metrics := {"engine":Engine.get_version_info().string,"cpu":OS.get_processor_name(),
		"unit":"microseconds","hz":30,"trials":TRIALS,"bricks":Wall.COUNT}
	var times := {"setup_wall":[],"flight":[],"impact":[],"cascade_bake":[],"fall":[]}
	var warmup := Wall.new()
	for warm in 5:
		warmup.compile()
	metrics.before = idle(s)
	var stages := []
	for trial in TRIALS:
		var begin := Time.get_ticks_usec()
		var fresh := Wall.new()
		times.setup_wall.append(Time.get_ticks_usec()-begin)
		check(fresh.balanced(),"cold balance")
		wall.reset()
		var series := []
		for target in [170,170,27]:
			var from := Vector3(-1.2 if wall.impacts%2==0 else 1.2,1.1,3.3)
			check(wall.fire(from,target,2),"launch")
			var steps := 0
			while wall.phase != Wall.SLEEP and steps<600:
				var bakes := wall.bakes
				var phase := wall.phase
				begin = Time.get_ticks_usec()
				s.step_wall()
				var us := Time.get_ticks_usec()-begin
				var kind := "flight" if phase==Wall.SHOT else "fall"
				if wall.bakes!=bakes:
					kind = "impact" if phase==Wall.SHOT else "cascade_bake"
				times[kind].append(us)
				steps += 1
			check(steps<600 and wall.balanced() and wall.misses==0 and s.audit(),"equilibrium")
			series.append([wall.last_hit,wall.direct,wall.unsupported,wall.overloaded,steps])
		if trial == 0:
			stages = series
		check(stages==series,"unstable replay")
	metrics.after = idle(s)
	metrics.sequence = stages
	metrics.active = {}
	for name in times:
		if not times[name].is_empty():
			metrics.active[name] = stats(times[name])
	metrics.scale = sizes()
	print("BRICK_BENCH ",JSON.stringify(metrics))
	quit(int(failed))
