extends SceneTree
func _initialize():
	call_deferred("run")
func run():
	var lab = load("res://scenes/labs/ecology/eco_morph.tscn").instantiate()
	root.add_child(lab)
	var initial := var_to_bytes(lab.states)
	var first = lab.models[0].get_child(0).mesh
	lab.draw_all()
	if not first or first!=lab.models[0].get_child(0).mesh:
		quit(1)
		return
	for name in ["atlas","far","age","exposure","outline","wood","light","regrowth","recovery"]:
		if name=="wood":
			lab.action("Слои")
			lab.action("Скелет")
		if name=="far":
			lab.detail=false
			lab.draw_all()
		if name in ["age","exposure","outline"]:
			lab.detail=true
			lab.action("Слои")
		if name=="light":
			if initial!=var_to_bytes(lab.states):
				quit(1)
				return
			lab.action("Свет")
		if name=="regrowth":
			lab.action("После")
		if name=="recovery":
			lab.action("Скелет")
		await process_frame
		await RenderingServer.frame_post_draw
		if root.get_texture().get_image().save_png("res://artifacts/living/"+name+".png")!=OK:
			quit(1)
			return
	print("ATLAS PASS")
	quit()
