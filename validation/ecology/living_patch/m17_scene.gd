extends SceneTree
func _initialize():
	call_deferred("run")

func capture(name: String):
	for frame in 3:
		await process_frame
		await RenderingServer.frame_post_draw
	if root.get_texture().get_image().save_png("res://artifacts/living/m17-"+name+".png")!=OK:
		push_error("capture failed")
		quit(1)

func run():
	var lab = load("res://scenes/labs/ecology/eco_alluvium.tscn").instantiate()
	root.add_child(lab)
	lab.set_process_unhandled_input(false)
	root.gui_disable_input=true
	if lab.model.data.is_empty():
		quit(1)
		return
	var rows := {}
	for line in FileAccess.get_file_as_string("res://artifacts/living/m17-main.csv").split("\n"):
		if line.get_slice(",",0).is_valid_int():
			rows[int(line.get_slice(",",0))]=line.split(",")
	for t in [0,512,4096,10000,20000,32000,50000,75000,100000,250000,500000,750000,990208,991744,994816,997888,999536,1000000]:
		if not lab.model.restore(FileAccess.get_file_as_bytes("res://artifacts/living/m17-main-%d.bin"%t)) or lab.model.tick!=t:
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
		if t in [20000,250000,1000000]:
			lab.top=true
			lab.orient()
			await capture("map"+str(t))
			lab.action("Влага",lab.play)
			await capture("water"+str(t))
			lab.action("Реки",lab.play)
			await capture("river"+str(t))
			lab.action("Реки",lab.play)
			lab.action("Наносы",lab.play)
			await capture("bed"+str(t))
			lab.action("Наносы",lab.play)
			lab.top=false
			lab.orient()
		if t in [20000,75000,990208,991744,994816,997888,999536,1000000]:
			lab.focus=Vector3(-3120,0,2160)
			lab.action("Срез",lab.play)
			while not lab.pending.is_empty():
				await process_frame
			await capture("section"+str(t))
			lab.focus=Vector3.ZERO
			lab.action("Срез",lab.play)
		if t in [75000,250000,1000000]:
			for spot in [["shore",2320,-1840],["stream",2480,400]]:
				lab.focus=Vector3(spot[1],0,spot[2])
				lab.zoom=0.017
				lab.orient()
				lab.redraw()
				await capture(spot[0]+str(t))
			lab.focus=Vector3.ZERO
			lab.zoom=1
			lab.orient()
		if lab.model.snapshot()!=bytes:
			push_error("render changed model")
			quit(1)
			return
	var previous: int = lab.terrain_id()
	if not lab.model.restore(lab.model.snapshot()) or previous==lab.terrain_id():
		push_error("terrain retained after same-seed restore")
		quit(1)
		return
	lab.redraw()
	if lab.land_seed!=lab.terrain_id():
		quit(1)
		return
	var warm := Time.get_ticks_usec()
	lab.redraw()
	print("cached rebuild us ",Time.get_ticks_usec()-warm," regenerated ",lab.rebuilt)
	if lab.rebuilt!=0:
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
	for scale in [1.0,0.19,0.015,0.006]:
		lab.focus=Vector3(-3120,0,2160) if scale<0.03 else Vector3.ZERO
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
	lab.zoom=0.006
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
	lab.focus=Vector3.ZERO
	lab.orient()
	lab.action("Полог",lab.play)
	await capture("lower")
	lab.action("Полог",lab.play)
	var state: PackedByteArray = lab.model.snapshot()
	if state!=mature:
		push_error("layer controls changed simulation")
		quit(1)
		return
	lab.zoom=0.006
	lab.orient()
	lab.paging=true
	for z in [-36,0,36]:
		lab.focus=Vector3(-3120,0,2160+z)
		lab.orient()
		lab.redraw()
		while not lab.pending.is_empty():
			await process_frame
		if lab.groups.size()>320 or lab.model.snapshot()!=state:
			push_error("detail streaming changed state or retained distant groups")
			quit(1)
			return
	print("offscreen parcels on disk ",lab.model.paged.size())
	if lab.model.paged.is_empty():
		quit(1)
		return
	lab.focus=Vector3.ZERO
	lab.zoom=1
	lab.orient()
	print("overview groups ",lab.groups.size())
	var started := Time.get_ticks_usec()
	lab.model.step(8)
	print("8 steps with process and transfer us ",Time.get_ticks_usec()-started)
	lab.redraw()
	print("incremental rebuild parcels ",lab.rebuilt)
	if lab.rebuilt>=10000 or lab.model.tick!=1000008:
		quit(1)
		return
	var inc_depth: PackedByteArray = lab.water_depth.get_data()
	var inc: Array = lab.prepare(false,true,Vector3.ZERO,false)
	lab.cache_key=[]
	var cold: Array = lab.prepare(false,true,Vector3.ZERO,false)
	if inc_depth!=lab.water_depth.get_data() or inc[1]!=cold[1] or inc[2].get_data()!=cold[2].get_data():
		push_error("cached scene diverged")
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
	if lab.model.tick<=1000008 or lab.model.error!="":
		quit(1)
		return
	times.sort()
	print("interactive frames 180 p99 us ",times[178]," tick ",lab.model.tick," peak ",OS.get_static_memory_peak_usage())
	print("SCENE PASS")
	quit()
