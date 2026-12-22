extends SceneTree
const Rig = preload("res://scripts/research/fabric_planet/layers_world.gd")
const Sheet = Rig.Sheet
var errors := 0
var checks := 0


func _initialize() -> void:
	call_deferred("run")


func check(ok: bool,label: String) -> void:
	checks += 1
	if not ok:
		errors += 1
		if errors<=8:
			print("FAIL ",label)


func snapshot(p: Sheet) -> Array:
	var result := []
	for part in p.patches:
		var surface := []
		var marks := []
		if part.model.mesh:
			surface = part.model.mesh.surface_get_arrays(0)
		if part.lines.mesh:
			marks = part.lines.mesh.surface_get_arrays(0)
		result.append([hash(surface),hash(marks),hash(part.faces)])
	return result


func compare_full(p: Sheet) -> void:
	# An intentionally forced global rebuild in tests only. Any missing seam,
	# normal, crack or detached island invalidation must be observable here.
	var before := snapshot(p)
	var kg := p.mass()
	var peak := p.peak
	for i in p.patches.size():
		p.dirty[i] = true
		p.line_dirty[i] = true
	p._compile()
	check(before==snapshot(p),"forced rebuild matches "+p.response)
	check(peak==p.peak and absf(kg-p.mass())<0.00001,"aggregates")


func stress() -> void:
	for name in ["glass","iron","card","stone"]:
		var p := Sheet.new(name)
		var far := p.patches.back() as Sheet.Patch
		var original := [far.model.mesh,far.collider.shape,far.lines.mesh]
		p.strike(Vector2(0.40,0.40),1200,false)
		check(p.last_rebuilt>0 and p.last_rebuilt<p.patches.size(),"local only")
		check(original==[far.model.mesh,far.collider.shape,far.lines.mesh],"far identity")
		compare_full(p)
		for i in 26:
			var at := Vector2(0.4*(1+(3*i)%6),0.4*(1+(2*i)%5))
			p.strike(at,67600 if i%3==0 else 43008,i%3==0)
			check(p.last_rebuilt<p.patches.size(),"no full rebuild")
			if i%5==0 or i==25:
				compare_full(p)
		check(p.fractures.size()<=8192,"fracture cap")
		p.free()


func island() -> void:
	var p := Sheet.new("iron")
	# A one-cell cut closes the last bridge around a large island.
	for x in range(7,41):
		for y in range(8,33):
			if (x in [7,40] or y in [8,32]) and not (x==8 and y==8):
				p._remove_cell(y*Sheet.NX+x)
	p._supported()
	p._compile()
	var inner := p.patches[2*Sheet.COLS+3]
	check(inner.collider.shape!=null,"island linked")
	p._remove_cell(8*Sheet.NX+8)
	p._supported()
	p._compile()
	check(p.lost==34*25 and inner.model.mesh==null and inner.collider.shape==null,"island removed")
	check(p.last_rebuilt<42,"island local")
	compare_full(p)
	p.free()


func run() -> void:
	var rig := Rig.new(true,[])
	root.add_child(rig)
	await physics_frame
	var front := rig.panels[0]
	var back := rig.panels[1]
	for x in [0.799,0.8,0.801]:
		var pos := Vector3(x,1.45,1.5)
		var hit := rig.pick(pos,Vector3.FORWARD)
		check(hit and hit.uid==0,"seam intact")
	var far := back.patches.back() as Sheet.Patch
	var old := far.mirror.mesh
	check(rig.fire(0,Vector2(0.8,1.2),1200),"corner")
	check(far.mirror.mesh==old and far.mirror.mesh==far.model.mesh,"preview identity")
	print("corner tiles ",front.last_rebuilt,"/",back.last_rebuilt)
	await physics_frame
	for dx in [-0.0001,0.0,0.0001]:
		var pos := Vector3(0.8+dx,1.45,1.5)
		var query := PhysicsRayQueryParameters3D.create(pos,pos+Vector3.FORWARD*3)
		var phys := rig.get_world_3d().direct_space_state.intersect_ray(query)
		var hit := rig.pick(pos,Vector3.FORWARD)
		check(phys and hit and phys.collider==front and phys.position.distance_to(hit.world)<0.0001,"seam dent")
	check(rig.fire(0,Vector2(0.8,1.2),67600,0.21),"corner tear")
	check(not rig.pick(Vector3(0.8,1.45,1),Vector3.FORWARD),"no phantom seam")
	compare_full(back)
	compare_full(front)
	rig.free()
	island()
	stress()
	for energy in [1200,43008,67600]:
		rig = Rig.new(true,[])
		root.add_child(rig)
		var counts := []
		for i in 6:
			check(rig.fire(0,Vector2(0.35+0.42*i,1.2),energy,0.21 if energy==67600 else 1.0),"series")
			counts.append([rig.panels[0].last_rebuilt,rig.panels[1].last_rebuilt])
		print("series ",energy," tiles ",counts)
		# A final rear-only hit leaves the facing as-is until its next
		# deformation, matching the original layer coupling.
		if rig.panels[0].support_dirty:
			check(rig.panels[0].last_rebuilt==0,"unmoved front on rear-only hit")
			check(rig.fire(0,Vector2(0.25,2.2),1200),"next front hit")
		compare_full(rig.panels[0])
		compare_full(rig.panels[1])
		rig.free()
	print("PATCH_TEST checks ",checks," errors ",errors)
	quit(int(errors>0))
