extends SceneTree
const Scene = preload("res://scenes/labs/ecology/eco_living_patch.tscn")
const Record = preload("res://scripts/research/ecology/v2/living_patch/record.gd")
const DIR := "res://artifacts/living/"
var lab
var frames := []
var costs := []
var draws := []
var max_debt := 0.0
var start := 0
var max_modules := 0
var max_demands := 0
var last_tick := 24

func _initialize() -> void:
	call_deferred("run")

func capture(label: String) -> void:
	await create_timer(0.32).timeout
	if DisplayServer.get_name() == "headless":
		return
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	if image.save_png(DIR+label+".png") != OK:
		push_error("Failed to capture viewport")

func run() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(DIR))
	lab = Scene.instantiate()
	root.add_child(lab)
	await capture("start")
	var first := Record.encode(lab.state)
	lab.selected = lab.state.plants[3].id
	lab.refresh()
	lab.focus_plant()
	await capture("detail")
	lab.view(3)
	await capture("roots")
	lab.view(1)
	lab.show_layer(1)
	await capture("water")
	lab.show_layer(0)
	lab.set_style(2)
	for i in 3:
		lab.view(i)
		await capture("mono%d" % i)
	lab.set_style(1)
	lab.view(0)
	lab.set_style(0)
	if Record.encode(lab.state) != first:
		push_error("Presentation changed simulation")
		quit(1)
		return
	start = Time.get_ticks_usec()
	var last := start
	var memory := OS.get_static_memory_usage()
	lab.change_speed(3)
	while lab.state.tick < 84:
		await process_frame
		var now := Time.get_ticks_usec()
		if now-start > 90000000:
			push_error("Scene timeout " + lab.model.error)
			quit(1)
			return
		frames.append(now-last)
		last = now
		max_debt = maxf(max_debt,lab.debt)
		if lab.state.tick > last_tick:
			last_tick = lab.state.tick
			costs.append(lab.last_perf.us)
			draws.append(lab.render_ms)
			max_modules = maxi(max_modules,lab.last_perf.modules)
			max_demands = maxi(max_demands,lab.last_perf.demands)
	lab.toggle()
	var elapsed := Time.get_ticks_usec() - start
	var stats := {"frames":frames,"step_us":costs,"mesh_ms":draws,"elapsed_us":elapsed,"max_debt_s":max_debt,
		"peak_modules":max_modules,"peak_requests":max_demands,"memory_start":memory,"memory_end":OS.get_static_memory_usage(),
		"primitives":Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)}
	var file := FileAccess.open(DIR+"frames.json",FileAccess.WRITE)
	file.store_string(JSON.stringify(stats))
	file.close()
	lab.view(0)
	await capture("community")
	if not Record.valid(lab.state) or costs.size() != 60:
		quit(1)
		return
	print("LIVING_SCENE PASS ", lab.state.tick, " modules ",max_modules," debt ",max_debt)
	quit()
