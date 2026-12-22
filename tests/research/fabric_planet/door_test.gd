extends SceneTree
const Scene = preload("res://scripts/research/fabric_planet/door_range.tscn")
const Bench = preload("res://scripts/research/fabric_planet/door_bench.gd")
const Parts = Bench.Parts
const RIB := Vector3(0.82,0.69,0)
const GLASS := Vector3(1,1.4,0)
const LOW := Vector3(0.57,0.46,0)
const GRIP := Vector3(1.38,0.91,0)
var scene
var b: Bench
var checks := 0
var errors := 0


func _initialize() -> void:
	call_deferred("run")


func check(ok: bool,what: String) -> void:
	checks += 1
	if not ok:
		print("FAIL ",what)
		errors += 1


func ticks(n: int) -> void:
	for i in n:
		await physics_frame


func reset() -> void:
	scene.reset()
	b = scene.bench


func trace(at: Vector3,back := false) -> Dictionary:
	var ray := b.leaf.global_basis*(Vector3.BACK if back else Vector3.FORWARD)
	return b.pick(b.leaf.to_global(at)-ray*1.5,ray)


func fire(at: Vector3,energy := 274.4,back := false) -> String:
	var hit := trace(at,back)
	var ray := b.leaf.global_basis*(Vector3.BACK if back else Vector3.FORWARD)
	if not hit or not b.impact(hit,ray,energy,0.21 if energy>=1000 else 1.0):
		return ""
	return hit.part


func run() -> void:
	scene = Scene.instantiate()
	root.add_child(scene)
	b = scene.bench
	check(b.leaf is AnimatableBody3D and b.outer.patches.size()+b.inner.patches.size()==48,"compiled leaf")
	var start := Time.get_ticks_usec()
	await ticks(300)
	print("idle_us_per_frame=", (Time.get_ticks_usec()-start)/300.0," visits=",b.visits," mass=",b.mass())
	check(b.visits==0 and not b.outer.bakes and not b.inner.bakes,"cold idle")
	b.toggle_lock()
	b.toggle_door()
	await ticks(5)
	check(b.joint.locked and b.latched and b.joint.angle==0,"lock")
	b.toggle_lock()
	b.toggle_door()
	await ticks(135)
	check(not b.latched and b.joint.angle==b.OPEN and not b.is_physics_processing(),"open and settle")
	check(trace(RIB).part=="outer" and trace(RIB,true).part=="inner","rotated shell")
	check(fire(GLASS,72.0)=="glass" and b.glazing.cracked and not b.shards_kg,"crack")
	check(fire(GLASS)=="glass" and b.shards_kg>0 and b.parts.glass_col.disabled,"shatter")
	check(trace(GLASS).is_empty() and is_equal_approx(b.mass()+b.shards_kg,b.initial_kg),"clear aperture and mass")
	b.toggle_door()
	await ticks(135)
	check(b.latched and b.joint.angle==0 and not b.is_physics_processing(),"re-latch")
	reset()
	check(fire(GRIP,72.0)=="outer" and not b.jammed,"light hit")
	check(fire(GRIP)=="outer" and b.jammed,"pinch")
	b.toggle_door()
	await ticks(20)
	check(b.latched and b.joint.angle==0,"jam prevents opening")
	b.toggle_lock()
	check(fire(Parts.PINS[2])=="lock" and not b.jammed and not b.joint.locked and not b.latched,"destroy lock")
	await ticks(10)
	check(b.joint.angle>0,"impact opens")
	check(fire(Parts.PINS[0])=="hinge","tear top")
	await ticks(55)
	check(b.hinges()==1 and b.sag<0 and not b.free_body,"one hinge")
	check(fire(Parts.PINS[1])=="hinge" and b.free_body!=null,"release")
	if b.free_body:
		check(is_equal_approx(b.mass(),b.free_body.mass) and not is_instance_valid(b.leaf),"mass and one body")
		await ticks(360)
		var centre := b.free_body.transform*b.free_body.center_of_mass
		print("drop_y=",centre.y," sleeping=",b.free_body.sleeping," v=",b.free_body.linear_velocity)
		check(centre.y>0 and centre.y<0.75 and b.free_body.sleeping,"floor")
	reset()
	b.toggle_lock()
	for i in 2:
		check(fire(Parts.PINS[i])=="hinge","pin")
	await ticks(45)
	check(not b.free_body and not b.hinges() and b.latched and b.sag>0,"latch alone")
	b.toggle_door()
	check(not b.free_body,"locked latch")
	b.toggle_lock()
	b.toggle_door()
	check(b.free_body!=null,"last support released by hand")
	reset()
	fire(Parts.PINS[1])
	fire(Parts.PINS[0])
	fire(Parts.PINS[2])
	check(b.free_body!=null,"last support shot")
	reset()
	check(fire(RIB,8.0)=="outer" and b.outer.sheet.spring and not b.bend,"elastic only")
	await ticks(42)
	check(not b.outer.sheet.spring and not b.is_physics_processing(),"relaxed")
	check(fire(RIB)=="outer" and b.bend<0 and b.beam_work>0 and not b.inner.bakes,"beam takes work")
	check(b.parts.beam[3].col.position.z<0.012,"bend direction")
	check(trace(RIB).point.z>=b.parts.beam[3].col.position.z+0.026,"skin stops against beam")
	check(fire(RIB,1024.0)=="outer" and b.outer.sheet.lost>0 and not b.inner.sheet.lost,"beam shields")
	check(trace(RIB).get("part")=="beam","exposed beam")
	check(fire(RIB,1024.0)=="beam","direct beam hit")
	check(not b.beam_live and b.fragments.size()==1 and trace(RIB).get("part")=="inner","rib falls")
	reset()
	check(fire(RIB,274.4,true)=="inner" and b.bend>0 and b.parts.beam[3].col.position.z>0.012,"reverse bend")
	reset()
	check(fire(LOW,1024.0)=="outer" and b.outer.sheet.lost and b.inner.sheet.lost,"two skins")
	check(trace(LOW).is_empty() and trace(LOW,true).is_empty(),"hole is empty")
	check(is_equal_approx(b.initial_kg-b.mass(),b.outer.sheet.removed+b.inner.sheet.removed),"lost mass")
	for bolt in b.outer.sheet.bolts:
		fire(bolt.at,1024.0)
	check(b.outer.sheet.mass==0 and b.fragments.size()>0,"unbolted skin falls")
	scene._show()
	b = scene.bench
	await ticks(910)
	print("demo hits=",scene.hits," outer=",b.outer.sheet.lost," inner=",b.inner.sheet.lost," bend=",b.bend)
	check(scene.demo==0 and scene.hits==7 and b.free_body!=null and b.shards_kg>0 and not b.alive(2),"demo")
	var samples := {"dent":[],"through":[],"release":[]}
	for i in 20:
		reset()
		fire(RIB)
		samples.dent.append(b.last_us)
		fire(LOW,1024.0)
		samples.through.append(b.last_us)
		for id in [2,0,1]:
			fire(Parts.PINS[id])
		samples.release.append(b.last_us)
		check(b.free_body!=null and not b.outer.sheet.spring and not b.inner.sheet.spring,"release under load")
		await physics_frame
	for kind in samples:
		var seq: Array = samples[kind]
		seq.sort()
		print(kind," us n=20 median=",(seq[9]+seq[10])*0.5," p95=",seq[18]," max=",seq[19])
	scene.queue_free()
	await ticks(3)
	print("DOOR_TEST checks=",checks," errors=",errors)
	quit(int(errors!=0))
