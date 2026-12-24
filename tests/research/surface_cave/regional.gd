extends SceneTree
const Lab = preload("res://scripts/research/surface_cave/regional_lab.gd")
const F = Lab.Region
var checks := 0
var failed := false


func check(ok: bool, reason: String) -> void:
	checks += 1
	if not ok:
		printerr("FAILED ",reason)
		failed = true


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var lab := Lab.new()
	root.add_child(lab)
	while lab.busy:
		await process_frame
	if not lab.failure:
		quit(1)
		return
	var f := lab.field
	var fall := lab.failure
	var source := f.heights.duplicate()
	var rock := f.rock.duplicate()
	check(lab.panel.sliders.size()==10 and lab.panel.modes.size()==9,"stage and parameter controls")
	check(f.outlet_area==F.N*F.N,"catchment area conservation")
	check(Array(f.channel).max()>1 and f.channel.count(0)>F.N*F.N*.5,"concentrated runoff")
	check(fall.mass>0 and is_equal_approx(fall.removed*2900.0,fall.mass),"mass conservation")
	check(fall.tested>=fall.pieces.size() and not fall.gravel.is_empty(),"support and scree")
	var units := 0
	for piece in fall.pieces:
		units += piece.units
	check(units==64*fall.removed,"quarter metre cells")
	for stage in range(1,10):
		lab.select(stage)
		check(lab.stage==stage and lab.material.get_shader_parameter("stage")==stage,"stage %d"%stage)
		check(lab.deposit.visible==(stage==9) and lab.collider.disabled==(stage<8),"layer visibility")
		check(lab.bodies.is_empty()==(stage<8),"body activation")
		check(f.heights==source and f.rock==rock,"same seed")
	check(lab.meshes[6]!=lab.meshes[7] and lab.meshes[7]!=lab.meshes[8],"distinct surfaces")
	await _motion(lab)
	var previous_pose: Transform3D = lab.bodies[0].transform
	var prev := 0
	var counts := []
	for k in [0,1,2,3,2,1,0]:
		lab.camera.position = Vector3.UP*[500,2000,18000,14500000][k]
		lab._update_lod(false)
		check(lab.lod==k and lab.surface.visible==(k!=3) and lab.cap.visible==(k==3),"LOD %d"%k)
		check(lab.bodies.is_empty()==(k>0) and lab.collider.disabled==(k>0),"LOD physics")
		if prev:
			check((lab.triangles<prev)==(counts.size()<=3),"LOD triangle budget")
		prev = lab.triangles
		counts.append(prev)
	check(lab.bodies[0].transform.is_equal_approx(previous_pose),"restore pose after orbit")
	print("LOD triangles ",counts)
	check(Lab.Lod.level(900,1)==1 and Lab.Lod.level(900,0)==0,"hysteresis")
	lab._flight(1.0)
	check(lab.camera.position.distance_to(lab.views[0][0])<.01,"landing position")
	lab.panel.sliders[F.EROSION].value = 0
	lab.panel.sliders[F.SCREE].value = 0
	lab.panel.sliders[F.RAIN].value = 0
	lab.apply_settings()
	while lab.busy:
		await process_frame
	check(f.settings[F.EROSION]==0 and f.local_seed==F.DEFAULT_SEED,"rebuild on same seed")
	check(lab.failure.gravel.is_empty() and Array(f.channel).max()==0,"disabled rain and talus")
	check(f.rock==rock and f.heights==source,"settings isolation")
	check(lab.meshes[6].surface_get_arrays(0)[0]==lab.meshes[7].surface_get_arrays(0)[0],"no erosion")
	lab.panel.reset()
	lab.panel.number.text = "20260727"
	lab.panel.dirty()
	lab.apply_settings()
	while lab.busy:
		await process_frame
	check(f.rock!=rock and f.heights==source,"new geology seed, same Earth")
	f.prepare(F.DEFAULT_SEED,F.DEFAULTS)
	check(f.rock==rock,"repeatable fields")
	var v := f.volume(true)
	var roots := Lab.Failure.anchor(v)
	var replay := Lab.Failure.new()
	replay.release(f,v,roots)
	check(replay.pieces==fall.pieces,"repeatable release")
	for piece in replay.pieces:
		var pt: Vector3 = piece.pose.origin
		var p := (roundi(pt.z)+F.R)*F.N+roundi(pt.x)+F.R
		check(not v.solid(p*F.H+floori(pt.y)-v.BOTTOM),"vacated voxel")
	print("REGIONAL checks=",checks," failed=",failed)
	lab.queue_free()
	await process_frame
	quit(1 if failed else 0)


func _motion(lab: Lab) -> void:
	var start := []
	for b in lab.bodies:
		start.append(b.position)
	for i in 180:
		await physics_frame
	var moved := 0
	var contacts := 0
	for i in lab.bodies.size():
		var b: Lab.Stone = lab.bodies[i]
		if b.contacts>0:
			contacts += 1
		if b.position.y<start[i].y-.1:
			moved += 1
		check(b.position.y>start[i].y-32,"no tunnelling")
	print("Motion ",moved," contacts ",contacts," / ",start.size()," kg ",lab.failure.mass)
	check(moved>0 and contacts>0,"gravity and rigid contact")
