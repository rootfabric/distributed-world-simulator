extends SceneTree
func _initialize():
	call_deferred("run")

func capture(name: String):
	for frame in 3:
		await process_frame
		await RenderingServer.frame_post_draw
	if root.get_texture().get_image().save_png("res://artifacts/living/m11-"+name+".png")!=OK:
		push_error("capture failed")
		quit(1)

func run():
	var lab = load("res://scenes/labs/ecology/eco_strata.tscn").instantiate()
	root.add_child(lab)
	for t in [0,40,80,120,180,240,320,450,600,1000,2000,3000,5000,10000,25000,50000]:
		if not lab.model.restore(FileAccess.get_file_as_bytes("res://artifacts/living/m11-%d.bin"%t)) or lab.model.tick!=t:
			push_error("load "+str(t))
			quit(1)
			return
		var bytes: PackedByteArray = lab.model.snapshot()
		var start := Time.get_ticks_usec()
		lab.redraw()
		print(t," rebuild us ",Time.get_ticks_usec()-start)
		await capture(str(t))
		if t in [450,50000]:
			lab.top=true
			lab.orient()
			await capture("map"+str(t))
			lab.top=false
			lab.orient()
		if t in [450,2000,50000]:
			lab.action("Срез",lab.play)
			while not lab.pending.is_empty():
				await process_frame
			await capture("section"+str(t))
			lab.action("Срез",lab.play)
		if lab.model.snapshot()!=bytes:
			push_error("render changed model")
			quit(1)
			return
	var mature: PackedByteArray = lab.model.snapshot()
	lab.zoom=0.16
	lab.orient()
	while not lab.pending.is_empty():
		await process_frame
	await capture("detail")
	lab.action("Полог",lab.play)
	await capture("under")
	lab.action("Травы",lab.play)
	await capture("herbs")
	lab.action("Травы",lab.play)
	lab.action("Полог",lab.play)
	lab.zoom=1
	lab.orient()
	lab.action("Полог",lab.play)
	await capture("lower")
	lab.action("Полог",lab.play)
	var state: PackedByteArray = lab.model.snapshot()
	if state!=mature:
		push_error("layer controls changed simulation")
		quit(1)
		return
	lab.zoom=0.15
	lab.orient()
	for z in [-36,0,36]:
		lab.focus=Vector3(12,0,z)
		lab.orient()
		lab.redraw()
		while not lab.pending.is_empty():
			await process_frame
		if lab.groups.size()>280 or lab.model.snapshot()!=state:
			push_error("detail streaming changed state or retained distant groups")
			quit(1)
			return
	lab.focus=Vector3.ZERO
	lab.zoom=1
	lab.orient()
	print("overview groups ",lab.groups.size())
	lab.running=true
	var times := []
	for i in 180:
		var start := Time.get_ticks_usec()
		await RenderingServer.frame_post_draw
		times.append(Time.get_ticks_usec()-start)
	lab.running=false
	lab.finish()
	if lab.model.tick<=50000 or lab.model.total()!=lab.model.initial:
		quit(1)
		return
	times.sort()
	print("interactive frames 180 p99 us ",times[178]," tick ",lab.model.tick," peak ",OS.get_static_memory_peak_usage())
	print("SCENE PASS")
	quit()
