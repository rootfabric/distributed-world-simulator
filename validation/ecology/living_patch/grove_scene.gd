extends SceneTree
const Lab = preload("res://scenes/labs/ecology/eco_living_grove.tscn")
const Record = preload("res://scripts/research/ecology/v2/living_patch/record.gd")
func _initialize():
	call_deferred("run")
func run():
	var wide := OS.get_cmdline_user_args().has("--wide")
	var lab = load("res://scenes/labs/ecology/eco_grove_wide.tscn").instantiate() if wide else Lab.instantiate()
	root.add_child(lab)
	await create_timer(0.6).timeout
	var copy := Record.decode(Record.encode(lab.state))
	if wide and (lab.state.cells.size()!=256 or lab.state.plants.size()<=256 or lab.last_perf.allocations!=1):
		quit(1)
		return
	if copy!=lab.state or not lab.grove:
		push_error("grove restore")
		quit(1)
		return
	if DisplayServer.get_name()!="headless":
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png("res://artifacts/living/wide.png" if wide else "res://artifacts/living/grove.png")
	for tier in 3:
		lab.show_tier(tier)
		lab.select_depth(tier)
		for p in lab.state.plants:
			if lab.plants[p.id].visible!=(lab.Patch.Grove.layer(p.g)==tier):
				quit(1)
				return
	lab.show_tier(-1)
	lab.view(3)
	if lab.state!=copy:
		quit(1)
		return
	lab.intervene("clear")
	while lab.worker.is_started():
		await process_frame
	if lab.state.tick!=45 or not Record.valid(lab.state):
		quit(1)
		return
	print("GROVE SCENE PASS ",lab.state.plants.size()," ",lab.last_perf)
	quit()
