extends SceneTree
func _initialize():
	call_deferred("run")
func run():
	var lab = load("res://scenes/labs/ecology/eco_morph.tscn").instantiate()
	root.add_child(lab)
	for name in ["atlas","wood","light"]:
		if name=="wood":
			lab.action("Скелет")
		if name=="light":
			lab.action("Свет")
		await process_frame
		await RenderingServer.frame_post_draw
		if root.get_texture().get_image().save_png("res://artifacts/living/"+name+".png")!=OK:
			quit(1)
			return
	print("ATLAS PASS")
	quit()
