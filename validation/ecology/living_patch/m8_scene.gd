extends SceneTree
const R = preload("res://scripts/research/ecology/v2/living_patch/record.gd")
func _initialize():
	call_deferred("run")

func run():
	var side := int(OS.get_cmdline_user_args()[0])
	var lab = load("res://scenes/labs/ecology/eco_grove_forest.tscn" if side==32 else "res://scenes/labs/ecology/eco_grove_wide.tscn" if side==16 else "res://scenes/labs/ecology/eco_living_grove.tscn").instantiate()
	root.add_child(lab)
	var series := [4,16,71,72,131,160,180,220,1000,2000,3200,5000] if side==8 else ([44,160,600] if side==16 else [16,44])
	for t in series:
		var path := "res://artifacts/living/grove8-%d-%d.bin"%[side,t]
		var s := R.decode(FileAccess.get_file_as_bytes(path))
		if s.is_empty() or s.tick!=t:
			push_error(path)
			quit(1)
			return
		lab.clear_meshes()
		lab.history.clear()
		lab.state=s
		lab.last_perf={}
		lab.view(0)
		lab.publish()
		lab.ring.hide()
		print(t," full rebuild ms ",lab.render_ms)
		await create_timer(0.45).timeout
		await capture("m8-%d-%d"%[side,t])
	if side==32:
		print("FOREST PASS")
		quit()
		return
	var frames := []
	for i in 121:
		var start := Time.get_ticks_usec()
		await RenderingServer.frame_post_draw
		frames.append(Time.get_ticks_usec()-start)
	frames.sort()
	print("static frame p99 us ",frames[119]," peak ",OS.get_static_memory_peak_usage())
	for j in 3:
		lab.set_style(2)
		lab.view(j)
		await capture("m8mono%d-%d"%[side,j])
	lab.set_style(0)
	lab.view(0)
	lab.zoom*=0.60
	lab.pitch=0.36
	lab.update_camera()
	await capture("m8close%d"%side)
	var updates := []
	var active := []
	for i in 12:
		var stamp := Time.get_ticks_usec()
		lab.state=lab.model.step(lab.state,true)
		lab.publish()
		updates.append(lab.render_ms)
		await RenderingServer.frame_post_draw
		active.append(Time.get_ticks_usec()-stamp)
	active.sort()
	print("updates ms ",updates," worst synchronous frame us ",active.back())
	# Measure the actual interactive path, including worker handoff.
	var intervals := []
	var serial: int = lab.state.tick
	var then := Time.get_ticks_usec()
	for step in 6:
		lab.launch("")
		while lab.worker.is_started() or not lab.pending.is_empty():
			await RenderingServer.frame_post_draw
			var now := Time.get_ticks_usec()
			intervals.append(now-then)
			then=now
		if lab.state.tick!=serial+step+1:
			push_error("worker did not advance")
			quit(1)
			return
	intervals.sort()
	print("interactive frames ",intervals.size()," p99 us ",intervals[floori(0.99*intervals.size())])
	print("SCENE PASS")
	quit()

func capture(name: String):
	await RenderingServer.frame_post_draw
	if root.get_texture().get_image().save_png("res://artifacts/living/"+name+".png")!=OK:
		quit(1)
