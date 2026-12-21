extends SceneTree
func _initialize():
	call_deferred("run")

func capture(name: String):
	for frame in 3:
		await process_frame
		await RenderingServer.frame_post_draw
	if root.get_texture().get_image().save_png("res://artifacts/living/m10-"+name+".png")!=OK:
		push_error("capture failed")
		quit(1)

func run():
	var lab = load("res://scenes/labs/ecology/eco_mosaic.tscn").instantiate()
	root.add_child(lab)
	for t in [0,40,80,120,180,240,320,450,600,1000,2000,3000,5000,10000]:
		if not lab.model.restore(FileAccess.get_file_as_bytes("res://artifacts/living/m10-v3-%d.bin"%t)) or lab.model.tick!=t:
			push_error("load "+str(t))
			quit(1)
			return
		var bytes: PackedByteArray = lab.model.snapshot()
		var start := Time.get_ticks_usec()
		lab.redraw()
		print(t," rebuild us ",Time.get_ticks_usec()-start)
		await capture(str(t))
		if t in [450,10000]:
			lab.top=true
			lab.orient()
			await capture("map"+str(t))
			lab.top=false
			lab.orient()
		if lab.model.snapshot()!=bytes:
			push_error("render changed model")
			quit(1)
			return
	lab.zoom=0.16
	lab.orient()
	await capture("detail")
	lab.action("Полог",lab.play)
	await capture("under")
	lab.action("Полог",lab.play)
	lab.zoom=1
	lab.orient()
	lab.running=true
	var times := []
	for i in 180:
		var start := Time.get_ticks_usec()
		await RenderingServer.frame_post_draw
		times.append(Time.get_ticks_usec()-start)
	lab.running=false
	lab.finish()
	times.sort()
	print("interactive frames 180 p99 us ",times[178]," tick ",lab.model.tick," peak ",OS.get_static_memory_peak_usage())
	print("SCENE PASS")
	quit()
