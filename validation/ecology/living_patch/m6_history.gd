extends SceneTree
const R = preload("res://scripts/research/ecology/v2/living_patch/record.gd")
const P = preload("res://scripts/research/ecology/v2/living_patch/patch.gd")

func _initialize():
	call_deferred("run")

func run():
	var lab = load("res://scenes/labs/ecology/eco_living_grove.tscn").instantiate()
	root.add_child(lab)
	var last := int(OS.get_cmdline_user_args()[0])
	for t in [16,71,72,120,131,160,180,220,480,1000,2000,3000]:
		if t>last:
			break
		var path := "res://artifacts/living/final6-8-%d.bin"%t
		var s := R.decode(FileAccess.get_file_as_bytes(path))
		if s.is_empty() or s.tick!=t or P.totals(s)!=s.initial:
			push_error(path)
			quit(1)
			return
		var habits := [0,0,0,0,0,0,0,0]
		var recent := [0,0,0]
		var mature_left := [0,0,0]
		var generation := [0,0,0]
		var living := 0
		var dry := 0
		for p in s.plants:
			habits[p.g.habit]+=1
			var tier := P.Grove.layer(p.g)
			if p.cell%8<4 and p.stage>=4:
				mature_left[tier]+=1
			generation[tier]=maxi(generation[tier],s.history[p.id].generation)
			if p.has("crown"):
				for w in p.crown.wood:
					living+=int(w.state=="live")
					dry+=int(w.state=="dry")
		for row in s.history:
			if row.born>t-100 and row.parent>=0:
				recent[P.Grove.layer(row.g)]+=1
		print(t," habits ",habits," mature_left ",mature_left," recent ",recent," generation ",generation," live ",living," dry ",dry)
		if t<1000:
			continue
		lab.clear_meshes()
		lab.history.clear()
		lab.state=s
		lab.last_perf={}
		lab.view(0)
		lab.publish()
		lab.ring.hide()
		await create_timer(0.5).timeout
		await RenderingServer.frame_post_draw
		if root.get_texture().get_image().save_png("res://artifacts/living/m6-8-%d.png"%t)!=OK:
			quit(1)
			return
	print("HISTORY PASS")
	quit()
