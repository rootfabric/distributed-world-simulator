extends "res://tests/research/fabric_planet/rubble_bench_test.gd"


func same_values(a: Dictionary,b: Dictionary) -> bool:
	if a.size()!=b.size():
		return false
	for key in a:
		if not b.has(key) or absf(a[key]-b[key])>0.000001:
			return false
	return true


func facade() -> void:
	scene.reset(false)
	var b := scene.models[2]
	var w := b.walls[2]
	var uv := Vector2(3,1.5)
	check(b.impact(2,uv,24192),"steel facade hit")
	var point := Vector3(uv.x,uv.y,0.30)
	var pts := PackedVector3Array([point])
	w.slab.warp(pts)
	var expected: Vector3 = w.to_global(pts[0])
	var eye := w.to_global(point+Vector3.BACK)
	var end := w.to_global(point+Vector3.FORWARD)
	var original := Scene.Trace.new().cast([b],eye,end)
	check(original.get("kind")=="wall" and original.at.distance_to(expected)<0.001,"attached vertex")
	b._release_wall(2)
	b.step(1.0/60)
	var hit := Scene.Trace.new().cast([b],eye,end)
	check(hit.get("kind")=="active","released panel visible")
	var g: Dictionary = b.debris.active[hit.key]
	print("FACADE depth_mm=",1000*(point.z-pts[0].z)," jump_mm=",1000*hit.at.distance_to(expected)," material=",g.material_id," folded=",g.form!=null)
	check(g.form!=null and hit.at.distance_to(expected)<0.001,"dent survives release")
	check(absf(b.balance())<0.001,"mass on release")
	if g.form==null:
		return
	var start := w.to_global(Vector3(1.55,1.4,1))
	check(Scene.Trace.new().cast([b],start,start+Vector3.FORWARD*2).is_empty(),"open window")
	# Park in place to isolate the physics state change from falling.
	b._watch.clear()
	b.debris.park(b.debris.active.pop_back())
	hit = Scene.Trace.new().cast([b],eye,end)
	check(hit.kind=="parked" and hit.at.distance_to(expected)<0.001,"same dent in batch")
	# The source kernel may already tear individual cells on the second
	# hit. Compare it cell for cell, rather than demanding two large halves.
	var reference := Tower.Steel.new()
	reference.openings([Rect2i(9,10,15,14),Rect2i(40,10,15,14)])
	reference.strike(uv,24192)
	var parent: Tower.FragmentPanel = g.panel
	var initial: Dictionary = parent.source.strain.duplicate()
	for k in 2:
		var action := b.strike_visible(hit,Vector3.FORWARD,24192)
		reference.strike(uv,24192)
		var piece: Dictionary = b.debris.active[0]
		for candidate in b.debris.active:
			if candidate.kg>piece.kg:
				piece = candidate
		var s: Tower.Steel = piece.panel.source
		check(s.depth==reference.depth and same_values(s.offset,reference.offset),"same holes and dents as attached")
		check(same_values(s.strain,reference.strain) and parent.source.strain==initial,"independent local plastic work")
		check(absf(b.balance())<0.001,"mass after tear")
		print("STEEL ",k," ",action," missing cells=",s.depth.values().count(Tower.Slab.L))
		if k==0:
			hit = Scene.Trace.new().cast([b],eye,end)
			check(hit.get("kind")=="active" and hit.at.z<expected.z-0.05,"second hit deepens")
		else:
			check(action=="Разрыв стали" and s.depth.values().count(Tower.Slab.L)>420,"perforated steel")
			check(piece.kg>0.8*w.slab.material_kg,"main web survives local tear")
			for other in b.debris.active:
				check(other.material_id=="steel" and other.has("panel"),"child material grid")


func attached(is_deck: bool) -> void:
	scene.reset(false)
	var b := scene.models[2]
	var body: StaticBody3D = b.decks[4] if is_deck else b.ends[5].body
	var at := Vector3.ZERO if is_deck else Vector3(0,1,1.65)
	var ray := Vector3.DOWN if is_deck else Vector3.RIGHT
	var p := body.to_global(at)
	var from := p-ray*0.8
	var to := p+ray*0.8
	var hit := Scene.Trace.new().cast([b],from,to)
	check(hit.get("kind")==("deck" if is_deck else "end"),"attached target")
	check(b.strike_visible(hit,ray,24192)=="Изгиб стали","attached fold")
	var bent := Scene.Trace.new().cast([b],from,to)
	check((bent.at-hit.at).dot(ray)>0.05,"attached collision moved")
	if is_deck:
		b._drop_strips(4,1)
	else:
		b._release_above(0,0)
	b.step(1.0/60)
	var free := Scene.Trace.new().cast([b],from,to)
	check(free.kind=="active" and bent.at.distance_to(free.at)<0.001,"attached fold on release")
	check(absf(b.balance())<0.001,"attached mass")
	print("PANEL ",hit.kind," jump_mm=",1000*bent.at.distance_to(free.at))


func decks() -> void:
	scene.reset(false)
	for b in scene.models:
		b._drop_strips(4,1)
		b.step(1.0/60)
		print("DECK ",b.material_id," free=",b.debris.active.size())
		check(b.debris.active.size()==1,"no pre-cut on support loss")
		check(absf(b.balance())<0.001,"deck mass")
		var g: Dictionary = b.debris.active[0]
		var hit := {"kind":"active","key":0,"at":g.body.global_position}
		var action := b.strike_visible(hit,Vector3.DOWN,12000)
		var piece: Dictionary = b.debris.active[0]
		var s: Tower.Slab = piece.panel.source
		print("REHIT ",b.material_id," ",action," holes=",s.holes," cracks=",s.broken," kg=",piece.kg)
		if b.material_id=="steel":
			check(action=="Изгиб стали" and s.holes==0 and s.broken==0,"ductile deck")
		else:
			check(action=="Раскол обломка" and not s.bonds.is_empty(),"brittle local fracture")
			var expected := Tower.Slab.new(int(b.material_id=="stone"))
			expected.strike(Vector2(3,1.5),12000)
			check(s.depth==expected.depth and s.bonds==expected.bonds,"same fracture law as attached")
		check(absf(b.balance())<0.001,"rehit mass")


func rupture() -> void:
	scene.reset(false)
	var b := scene.models[2]
	var p: Vector3 = b.decks[4].global_position
	var hit := Scene.Trace.new().cast([b],p+Vector3.UP,p+Vector3.DOWN)
	check(b.strike_visible(hit,Vector3.DOWN,241920)=="Разрыв стали","attached overload")
	b.step(1.0/60)
	var piece: Dictionary = b.debris.active.front()
	var s: Tower.Steel = piece.panel.source
	check(s.holes>0 and piece.kg>b.deck_mass()*0.5,"roof web around bore")
	var center: Vector3 = piece.panel.local(Vector3(3,1.5,0.15))
	check(piece.form.trace.intersect_segment(center+Vector3.UP,center+Vector3.DOWN).is_empty(),"open trace")
	for box: AABB in piece.form.shapes:
		check(box.intersects_segment(center+Vector3.UP,center+Vector3.DOWN)==null,"open collider")
	var mesh = piece.form.mesh
	b._watch.remove_at(0)
	b.debris.park(b.debris.active.pop_front())
	b.debris.unpark(0)
	var woken: Dictionary = b.debris.active.back()
	b._monitor(woken)
	check(woken.panel==piece.panel and woken.form.mesh==mesh,"wake reuses compilation")
	check(woken.form.trace.intersect_segment(center+Vector3.UP,center+Vector3.DOWN).is_empty(),"wake retains hole")
	check(absf(b.balance())<0.001,"torn deck mass")


func sever() -> void:
	var slab := Tower.Slab.new()
	for y in Tower.Slab.NY:
		slab.bonds[Tower.Slab.edge(32,y,true)] = 1.0
	slab.bonds[Tower.Slab.edge(32,16,true)] = 0.99
	var panel := Tower.FragmentPanel.new(slab,slab.boxes)
	var result := panel.strike(Vector3(3,1.5,0.3),24192)
	check(result.panels.size()>=2,"two free islands even when both touch row zero")
	var left: Tower.FragmentPanel = result.panels[0]
	var right: Tower.FragmentPanel = result.panels[1]
	var a := Tower.Cut.bounds(left.spans)
	var b := Tower.Cut.bounds(right.spans)
	check(a.end.x<=b.position.x or b.end.x<=a.position.x,"no bridge across broken bonds")
	var next := left.strike(a.get_center(),24192)
	check(next.slab.mass<left.materialize().mass and next.slab.mass<slab.mass*0.5,"fragment cannot regrow sibling")


func stand() -> void:
	scene._samples()
	await settle()
	for b in scene.models:
		var g: Dictionary = b.debris.parked.front()
		check(g.has("panel"),"M uses the house panel model")
		var pixel := scene.camera.unproject_position(g.body.to_global(Vector3(-1.2,0.12,0)))
		scene._manual(pixel)
		await settle()
		var web: Dictionary = b.debris.parked.front()
		for part in b.debris.parked:
			if part.kg>web.kg:
				web = part
			check(part.has("panel") and part.material_id==b.material_id,"all children remain panels")
		var s: Tower.Slab = web.panel.source
		var far := Tower.Slab.cell(Vector2(4.5,1.5))
		check(s.surface(far)==Tower.Slab.D and not s.strain.has(far),"opposite side unchanged")
		if b.material_id=="steel":
			check(s is Tower.Steel and s.offset.size()>0 and not s.offset.has(far),"local steel dent")
		else:
			check(s.mass<s.material_kg and s.broken>0,"brittle plate crater")
		print("M ",b.material_id," ",scene.message," pieces=",b.debris.parked.size())
	check(scene.local_hits==3,"three manual hits")


func shallow_and_reverse() -> void:
	scene.reset(false)
	var b := scene.models[0]
	var roof: StaticBody3D = b.decks[0]
	var hit := {"kind":"deck","key":0,"at":roof.global_position}
	b.strike_visible(hit,Vector3.DOWN,12000)
	check(b.deck_losses==0 and b._deck_weight(0)<b.deck_mass(),"shallow crater retains support")
	check(absf(b.balance())<0.001,"net supported mass")
	b._release_above(0,0)
	b.step(1.0/60)
	check(absf(b.balance())<0.001,"net released mass")
	var sheet: Tower.FragmentPanel = Tower.FragmentPanel.blank("steel",b._deck_parts())
	var upper := sheet.strike(Vector3.ZERO,24192,Vector3.DOWN)
	var lower := sheet.strike(Vector3.ZERO,24192,Vector3.UP)
	for i in upper.slab.offset:
		check(absf(upper.slab.offset[i]+lower.slab.offset[i])<0.000001,"opposite face")
	var skin: Tower.FragmentPanel = lower.panels.front()
	skin.compile_piece([],Vector3.ZERO,Color.WHITE,false)
	var high := 0.0
	for shape: AABB in skin.shapes:
		high = maxf(high,shape.end.y)
	check(high>0.15,"signed collision shift")


func thin_chip() -> void:
	var piece := Tower.FragmentPanel.new(Tower.Slab.new(),[AABB(Vector3(0,0,0.25),Vector3(6,3,0.05))])
	var hit := piece.strike(Vector3(1,1.5,0.3),12000)
	var mass := 0.0
	for panel in hit.panels:
		for box: AABB in panel.spans:
			check(box.position.z>=0.24999,"no regrowth of the rear layer")
			mass += box.get_volume()*2400
	check(mass<2160 and mass>0,"thin chip mass")


func run() -> void:
	scene = Scene.new()
	root.add_child(scene)
	await physics_frame
	await facade()
	await decks()
	await rupture()
	sever()
	await attached(true)
	await attached(false)
	await stand()
	shallow_and_reverse()
	thin_chip()
	print("RELEASE failures=",errors)
	scene.free()
	quit(1 if errors else 0)
