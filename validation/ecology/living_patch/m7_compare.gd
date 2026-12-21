extends SceneTree
const R = preload("res://scripts/research/ecology/v2/living_patch/record.gd")
func _initialize():
	call_deferred("run")

func run():
	var side := int(OS.get_cmdline_user_args()[0])
	var lab = load("res://scenes/labs/ecology/eco_grove_wide.tscn" if side==16 else "res://scenes/labs/ecology/eco_living_grove.tscn").instantiate()
	root.add_child(lab)
	var s := R.decode(FileAccess.get_file_as_bytes("res://artifacts/living/grove7-%d-160.bin"%side))
	var series := [s]
	if s.is_empty():
		quit(1)
		return
	for i in 12:
		series.append(lab.model.step(series.back(),true))
	var digest := R.checksum(R.encode(series.back()))
	for fast in [false,true]:
		lab.use_batches=fast
		lab.clear_meshes()
		lab.history.clear()
		var times := []
		for frame in series:
			lab.state=frame
			lab.publish()
			times.append(lab.render_ms)
			await RenderingServer.frame_post_draw
		var build_ms: int = times.pop_front()
		times.sort()
		print("batch ",fast," rebuild ",build_ms," updates ms ",times," median ",(times[5]+times[6])*0.5)
		if digest!=R.checksum(R.encode(series.back())):
			push_error("render mutated state")
			quit(1)
			return
	var chosen: Dictionary = lab.state.plants.filter(func(p):return p.has("crown"))[0]
	lab.selected=chosen.id
	lab.focus_plant()
	var node = lab.plants[chosen.id]
	if not node.get_child(0) is MeshInstance3D:
		quit(1)
		return
	lab.view(0)
	if not node.get_child(0) is MultiMeshInstance3D:
		quit(1)
		return
	lab.show_tier(0)
	if node.visible:
		quit(1)
		return
	lab.show_tier(-1)
	lab.view(3)
	lab.view(0)
	if digest!=R.checksum(R.encode(series.back())):
		quit(1)
		return
	print("COMPARE PASS")
	quit()
