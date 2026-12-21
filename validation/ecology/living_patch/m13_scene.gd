extends SceneTree
func _initialize():
	call_deferred("run")

func capture(name: String):
	for frame in 3:
		await process_frame
		await RenderingServer.frame_post_draw
	if root.get_texture().get_image().save_png("res://artifacts/living/m13-"+name+".png")!=OK:
		push_error("capture failed")
		quit(1)

func run():
	var lab = load("res://scenes/labs/ecology/eco_landscape.tscn").instantiate()
	root.add_child(lab)
	lab.set_process_unhandled_input(false)
	root.gui_disable_input=true
	if lab.model.data.is_empty():
		quit(1)
		return
	var rows := {}
	for line in FileAccess.get_file_as_string("res://artifacts/living/m13-main.csv").split("\n"):
		if line.get_slice(",",0).is_valid_int():
			rows[int(line.get_slice(",",0))]=line.split(",")
	for t in [0,40,80,120,180,240,320,450,600,1000,2000,3000,5000,10000,25000,50000,75000,99536,99616,99712,99792,100000]:
		if not lab.model.restore(FileAccess.get_file_as_bytes("res://artifacts/living/m13-main-%d.bin"%t)) or lab.model.tick!=t:
			push_error("load "+str(t))
			quit(1)
			return
		var n: Array = lab.model.stats()
		var row: PackedStringArray = rows[t]
		if n[10]!=int(row[19]) or n[2]!=int(row[17]) or n[28]!=int(row[18]) or n[29]!=int(row[20]):
			push_error("metrics "+str(t)+" "+str(n))
			quit(1)
			return
		for k in 16:
			if n[12+k]!=int(row[1+k]):
				push_error("guild mismatch")
				quit(1)
				return
		var bytes: PackedByteArray = lab.model.snapshot()
		var start := Time.get_ticks_usec()
		lab.redraw()
		print(t," rebuild us ",Time.get_ticks_usec()-start)
		await capture(str(t))
		if t in [450,100000]:
			lab.top=true
			lab.orient()
			await capture("map"+str(t))
			lab.top=false
			lab.orient()
		if t in [450,2000,99536,99616,99712,99792,100000]:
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
	lab.reference_view=true
	lab.orient()
	lab.redraw()
	var full: int = lab.triangle_count()
	print("same overview without distance limits triangles ",full)
	lab.reference_view=false
	var costs := []
	for scale in [1.0,0.48,0.22,0.08]:
		lab.zoom=scale
		lab.orient()
		lab.redraw()
		while not lab.pending.is_empty():
			await process_frame
		await capture("lod"+str(lab.lod))
		var durations := []
		for frame in 120:
			var start := Time.get_ticks_usec()
			await RenderingServer.frame_post_draw
			durations.append(Time.get_ticks_usec()-start)
		durations.sort()
		print("LOD ",lab.lod," vegetation triangles ",lab.triangle_count()," individual ",lab.near_mesh.size()," median/p99 us ",durations[60]," ",durations[118])
		if lab.lod!=3-costs.size() or (lab.lod>=2 and not lab.near_mesh.is_empty()):
			push_error("unexpected detail tier")
			quit(1)
			return
		costs.append(lab.triangle_count())
	if costs[0]*10>=full or costs[0]>=150000 or costs[0]>=costs[1]:
		push_error("distant geometry budget")
		quit(1)
		return
	lab.zoom=0.08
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
	lab.zoom=0.075
	lab.orient()
	for z in [-36,0,36]:
		lab.focus=Vector3(12,0,z)
		lab.orient()
		lab.redraw()
		while not lab.pending.is_empty():
			await process_frame
		if lab.groups.size()>320 or lab.model.snapshot()!=state:
			push_error("detail streaming changed state or retained distant groups")
			quit(1)
			return
	lab.focus=Vector3.ZERO
	lab.zoom=1
	lab.orient()
	print("overview groups ",lab.groups.size())
	var started := Time.get_ticks_usec()
	lab.model.step(8)
	print("8 steps with process and transfer us ",Time.get_ticks_usec()-started)
	if lab.model.tick!=100008:
		quit(1)
		return
	lab.running=true
	var times := []
	for i in 180:
		var start := Time.get_ticks_usec()
		await RenderingServer.frame_post_draw
		times.append(Time.get_ticks_usec()-start)
	lab.running=false
	lab.finish()
	if lab.model.tick<=100008 or lab.model.error!="":
		quit(1)
		return
	times.sort()
	print("interactive frames 180 p99 us ",times[178]," tick ",lab.model.tick," peak ",OS.get_static_memory_peak_usage())
	print("SCENE PASS")
	quit()
