extends "res://tests/research/fabric_planet/rubble_bench_test.gd"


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
	check(b.strike_visible(hit,Vector3.FORWARD,24192)=="Изгиб стали","bends again")
	hit = Scene.Trace.new().cast([b],eye,end)
	check(hit.kind=="active" and hit.at.z<expected.z-0.05,"second hit deepens")
	print("SECOND depth_mm=",1000*(w.to_global(point).z-hit.at.z))
	check(b.strike_visible(hit,Vector3.FORWARD,24192)=="Разрыв стали","work from facade counts")
	check(b.debris.active.size()==2 and b.debris.splits==1,"tear once")
	for half in b.debris.active:
		check(half.material_id=="steel" and half.form.imprint!=null,"children retain stamp")
	check(absf(b.balance())<0.001,"mass after tear")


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
		print("REHIT ",b.material_id," ",action," bodies=",b.debris.active.size())
		check(action=={"stone":"Трещина","concrete":"Раскол обломка","steel":"Изгиб стали"}[b.material_id],"different response")
		check(absf(b.balance())<0.001,"rehit mass")


func rupture() -> void:
	scene.reset(false)
	var b := scene.models[2]
	var p: Vector3 = b.decks[4].global_position
	var hit := Scene.Trace.new().cast([b],p+Vector3.UP,p+Vector3.DOWN)
	check(b.strike_visible(hit,Vector3.DOWN,241920)=="Разрыв стали","attached overload")
	b.step(1.0/60)
	check(b.debris.active.size()==2,"tear before release")
	for g in b.debris.active:
		check(g.form!=null and g.form.work[g.form.work.size()/2]<50,"plastic work released")
	var a: Dictionary = b.debris.active[0]
	var other: Dictionary = b.debris.active[1]
	var axis: Vector3 = (other.body.position-a.body.position).normalized()
	var speed: float = axis.dot(other.body.linear_velocity-a.body.linear_velocity)
	var net: float = axis.dot(a.body.linear_velocity*a.kg+other.body.linear_velocity*other.kg)
	check(speed>0.1 and speed<=2.50001 and absf(net)<0.001,"opening impulse")
	print("OPEN speed=",speed," net=",net)
	check(absf(b.balance())<0.001,"torn deck mass")


func run() -> void:
	scene = Scene.new()
	root.add_child(scene)
	await physics_frame
	await facade()
	await decks()
	await rupture()
	await attached(true)
	await attached(false)
	print("RELEASE failures=",errors)
	scene.free()
	quit(1 if errors else 0)
