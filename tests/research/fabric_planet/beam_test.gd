extends SceneTree
const RangeScene = preload("res://scripts/research/fabric_planet/beam_range.tscn")
const Span = preload("res://scripts/research/fabric_planet/beam_span.gd")
const Body = preload("res://scripts/research/fabric_planet/beam_body.gd")
const MID := Span.LENGTH/2.0
const DT := 1.0/60
var rig
var errors := 0
var checks := 0


func _initialize() -> void:
	call_deferred("run")


func check(ok: bool,label: String) -> void:
	checks += 1
	if not ok:
		errors += 1
		print("FAIL ",label)


func sample(id: String,energy: float,x := MID) -> Span:
	var p := Span.new(id)
	check(p.impact(x,energy),"accepted")
	for j in 90:
		p.advance(DT)
	check(not p.moving and p.sag(0)==0 and p.sag(Span.N)==0,"settled with fixed ends")
	return p


func spectrum() -> void:
	for energy in rig.ENERGY:
		var values := []
		for id in rig.MATERIALS:
			var p := sample(id,energy)
			print("%s %d J %s elastic_mm=%.2f plastic_mm=%.2f dent_mm=%.2f lost_kg=%.2f" % [
				id,energy,p.state(),1000*p.last_rebound,1000*p.residual(),1000*p.max_dent(),p.removed*p.kg])
			values.append(p)
			if id == "stone":
				check(p.residual()==0,"brittle")
			if energy==300 and id!="stone":
				check(p.peak>0 and p.residual()==0 and p.max_dent()==0,"elastic return")
			for k in Span.N:
				check(is_equal_approx(p.sag(k),p.sag(Span.N-k)),"symmetry")
		if energy==3000:
			check(not values[0].removed and values[0].state()=="Трещины","cracked")
		if energy==9000:
			check(values[0].removed>0 and values[1].residual()>0 and values[2].residual()==0,"separate modes")
		if energy==18000:
			check(values[1].residual()>values[2].residual() and values[2].residual()>0,"yield order")
		if energy==32000:
			check(values[1].removed>0 and not values[2].removed,"iron fails first")
		if energy==56000:
			check(values[2].removed>0,"steel fails")
	var side := sample("iron",18000,0.8)
	print("iron 18000 J x=0.8 plastic_mm=%.2f"%(1000*side.residual()))
	check(side.residual()<sample("iron",18000).residual(),"closer to clamp")
	var left := sample("steel",56000)
	var right := sample("steel",56000)
	var prior := left.sag(40)
	check(not left.impact(MID,9000) and not left.impact(-1,9000),"void and outside")
	check(left.impact(1.4,9000) and right.impact(Span.LENGTH-1.4,9000),"cantilevers")
	check(left.sag(40)==prior,"no coupling after separation")
	for k in Span.N:
		check(is_equal_approx(left.sag(k),right.sag(Span.N-k)),"mirrored cantilever")


func ray(b: Body,x: float) -> Dictionary:
	var start := b.global_position+Vector3(x,0.3,0)
	var q := PhysicsRayQueryParameters3D.create(start,start+Vector3.DOWN*1.0,b.collision_layer)
	q.collide_with_bodies = true
	var exclude: Array[RID] = []
	for piece in b.fragments:
		exclude.append(piece.get_rid())
	q.exclude = exclude
	return b.get_world_3d().direct_space_state.intersect_ray(q)


func run() -> void:
	rig = RangeScene.instantiate()
	root.add_child(rig)
	await physics_frame
	rig.set_physics_process(false)
	spectrum()
	rig.level = 2
	var revisions := []
	for i in 3:
		var b: Body = rig.bodies[i]
		revisions.append(b.patch.revisions)
		for j in 3:
			rig.fire(i,MID)
	var begin := Time.get_ticks_usec()
	rig._physics_process(DT)
	print("9 projectiles first_step_us=",Time.get_ticks_usec()-begin)
	for i in 3:
		var b: Body = rig.bodies[i]
		check(b.patch.revisions==revisions[i]+1,"one bake per step")
		check(b.span.hits==[1,2,3][i],"launch order and recessed surface")
	rig._physics_process(DT)
	check(rig.bodies[1].span.hits==3,"last round reaches recessed surface")
	check(rig.misses==2,"through first hole")
	begin = Time.get_ticks_usec()
	for tick in 90:
		rig._physics_process(DT)
	print("90 settling steps_us=",Time.get_ticks_usec()-begin)
	await physics_frame
	await physics_frame
	for b in rig.bodies:
		var p: Span = b.span
		var count: int = b.patch.revisions
		var mass := (Span.N-p.removed)*p.kg
		for piece in b.fragments:
			mass += piece.mass
		print("3 x 9000 J %s plastic_mm=%.2f missing=%d bakes=%d" % [p.settings.id,1000*p.residual(),p.removed,count-1])
		check(absf(mass-Span.N*p.kg)<0.001,"mass ledger")
		check(b.patch.collider.shape.get_faces()==b.patch.faces,"mesh and collider")
		for i in Span.N:
			var x := (i+0.5)*Span.DX
			var hit := ray(b,x)
			if p.live[i]:
				check(hit.get("collider")==b and absf(hit.position.y-b.position.y-p.top(x))<0.0001,"surface")
			else:
				check(hit.get("collider")!=b,"hole")
		for tick in 120:
			rig._physics_process(DT)
		check(count==b.patch.revisions,"idle")
	var steel: Body = rig.bodies[2]
	check(steel.span.residual()==0 and steel.span.max_dent()>0,"multiple dents below bending threshold")
	var iron: Body = rig.bodies[1]
	check(iron.span.residual()>sample("iron",9000).residual(),"progressive bend")
	rig._reset()
	check(rig.misses==0 and rig.bodies[0].fragments.is_empty(),"reset")
	for n in [45,46,47,48]:
		rig._reset()
		for j in n:
			rig.fire(0,MID)
		var key := InputEventKey.new()
		key.pressed = true
		key.keycode = KEY_F if n%2 else KEY_SPACE
		rig._unhandled_input(key)
		check(rig.shots.size()==(48 if n==45 else n),"all lanes or none")
		if n==45:
			for j in 3:
				check(rig.shots[n+j].lane==j,"equal start")
	rig.free()
	print("BEAM checks=",checks," failures=",errors)
	quit(1 if errors else 0)
