extends SceneTree
const View = preload("res://scripts/research/fabric_planet/mono_range.gd")
const Slab = View.Target.Slab
const CENTER := Vector2(3,1.125)
var errors := 0
var checks := 0


func _initialize() -> void:
	call_deferred("run")


func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		push_error(message)
		errors += 1


func verify(s: Slab) -> void:
	var total := 0.0
	var moment := Vector3.ZERO
	for box in s.boxes:
		var kg: float = box.get_volume()*Slab.RHO[s.kind]
		total += kg
		moment += box.get_center()*kg
	check(absf(total-s.mass)<0.0001,"compiled mass")
	check((moment-s.center*s.mass).length()<0.001,"compiled centroid")
	check(absf(s.mass+s.pieces_kg+s.dust_kg-s.material_kg)<0.0001,"accounting")
	check(s._components().is_empty(),"floating material")
	check(s._weights.is_empty(),"temporary detail retained")


func material_tests() -> void:
	var s := Slab.new()
	check(s.boxes.size()==1 and s.strain.is_empty() and s.depth.is_empty() and s.bonds.is_empty(),"sparse")
	check(s.mass==12960 and s.center==Vector3(3,1.5,0.15),"intact")
	check(not s.strike(Vector2(6,3),100) and not s.strike(CENTER,-1) and not s.strike(CENTER,INF),"invalid")
	s.strike(CENTER,24)
	check(s.mass==12960 and s.bonds.size()>0 and s.compiles==1,"weak impact")
	check(s.visits<64 and s.refined>0,"local refinement")
	var fresh := Slab.new()
	fresh.strike(CENTER,96)
	s.strike(CENTER,96)
	check(s.mass<fresh.mass and s.holes==0,"accumulation")
	verify(s)
	var stone := Slab.new(1)
	stone.strike(CENTER,2352)
	s = Slab.new()
	s.strike(CENTER,2352)
	check(stone.holes==0 and s.holes>0 and s.mass>11000,"different materials")
	print("COMPARE 2352 J concrete ",s.holes," stone ",stone.holes)
	# Sever a seam without deleting the cells. A single surviving bridge
	# must keep the upper half joined until its last link fractures.
	var seam := Slab.new()
	for x in Slab.NX-1:
		seam.bonds[Slab.edge(x,16,false)] = 1.0
	check(seam._components().is_empty(),"partial seam")
	seam.bonds[Slab.edge(Slab.NX-1,16,false)] = 1.0
	var pieces := seam._components()
	check(pieces.size()==1 and pieces[0].size()==Slab.N/2,"through crack")
	var cut := Slab.new()
	for x in [0.4,2.2,4.0,5.8]:
		check(cut.strike(Vector2(x,1.45),24192),"horizontal barrage")
		verify(cut)
	var largest := 0.0
	for group in cut.fallen:
		var kg := 0.0
		for box in group:
			kg += box.get_volume()*Slab.RHO[0]
		largest = maxf(largest,kg)
	check(largest>2000,"unsupported upper section")
	print("CUT largest kg ",largest," rooted kg ",cut.mass)
	for kind in 2:
		s = Slab.new(kind)
		var kg := 0.0
		var hits := 0
		var previous := s.mass
		for y in [1.125,0.24,1.85,2.82]:
			for x in [3.0,0.0,1.7,4.2,5.999]:
				var point := Vector2(x,y)
				if not s.strike(point,43008):
					continue
				hits += 1
				check(s.mass<=previous and s.mass>=0,"monotone")
				previous = s.mass
				verify(s)
				for group in s.chips+s.fallen:
					for box in group:
						kg += box.get_volume()*Slab.RHO[kind]
				check(absf(kg-s.pieces_kg)<0.001,"ejecta retained")
				if hits==1:
					check(s.broken>0 and s.holes>0,"crack propagation")
					var old := s.revision
					check(not s.strike(point,43008) and old==s.revision,"shot through a hole")
		print("MULTI ",kind," accepted ",hits," kg ",s.mass," loose ",kg," fines ",s.dust_kg)


func wait_for_rest(v: View) -> void:
	for i in 900:
		await physics_frame
		if not v._busy():
			break
	check(not v._busy(),"settle timeout")
	for t in v.panels:
		if t.kind>0:
			check(t.debris.active.is_empty(),"rigid bodies left")
			check(absf(t.slab.pieces_kg-t.debris.total())<0.001,"physical mass")
			for g in t.debris.parked:
				check(g.body is StaticBody3D,"uncompiled fragment")


func traverse(v: View) -> float:
	v.actor.position = Vector3(0,0.87,3.3)
	for j in 110:
		await physics_frame
		v.walk(Vector3.FORWARD,1.0/60)
	return v.actor.position.z


func run() -> void:
	material_tests()
	var v := View.new()
	root.add_child(v)
	await physics_frame
	var before := await traverse(v)
	check(before>0.50,"intact wall blocks")
	v.actor.position = Vector3(0,0.87,12)
	v.speed = 32
	v.choice = 2
	v._shoot(true,CENTER)
	check(v.schedule.active.size()==3,"volley")
	await wait_for_rest(v)
	var after := await traverse(v)
	check(after< -0.5,"walking through opening")
	print("WALK before ",before," after ",after)
	var t := v.panels[1]
	check(t.shell is StaticBody3D and t.slab.holes>0,"static after breach")
	var n := t.debris.parked.size()
	v._split()
	check(t.debris.active.size()==2 and t.debris.parked.size()==n-1,"split reactivates two")
	await wait_for_rest(v)
	check(t.debris.parked.size()==n+1,"split recompilation")
	var visits := v.schedule.visits
	var bakes := t.slab.compiles
	for i in 30000:
		v.schedule.step(1.0/60)
	check(v.schedule.visits==visits and t.slab.compiles==bakes,"sleep")
	v.reset()
	v.auto = true
	for i in 2200:
		await physics_frame
		if not v.auto:
			break
	check(v.stage==4 and not v.auto and not v._busy(),"demo handoff")
	print("DEMO ",v.status)
	print("MONO_TEST ",checks," errors ",errors)
	quit(int(errors>0))
