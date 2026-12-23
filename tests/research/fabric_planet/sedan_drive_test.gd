extends SceneTree
const RangeScene = preload("res://scripts/research/fabric_planet/sedan_range.tscn")
const Session = preload("res://scripts/research/fabric_planet/sedan_session.gd")
const Car = Session.Car
const SAVE := "user://fabric_sedan_test.bin"
var errors := 0
var checks := 0
var scene
var c: Car
var r: Session


func check(ok: bool,label: String) -> void:
	checks += 1
	if not ok:
		errors += 1
		print("FAIL ",label)


func ticks(n: int) -> void:
	for i in n:
		await physics_frame


func _initialize() -> void:
	call_deferred("run")


func run() -> void:
	scene = RangeScene.instantiate()
	root.add_child(scene)
	c = scene.rig
	r = scene.session
	var id: int = c.spec.doors[-1]
	var door: Car.Door = c.gates[id]
	var p := Vector3(0.74,0.50,0)
	var ray := Vector3.FORWARD
	if "--restore" in OS.get_cmdline_user_args():
		var data := Session.read_file(SAVE)
		check(r.restore(data),"restore")
		check(c.spec.reserve(c.spec.battery)==data.joules and not c.spec.wire_ok,"charge and wire")
		check(c.spec.owner[c.spec.cargo]!=0 and c.bodies.size()==2,"cargo")
		check(door.outer.sheet.lost and door.inner.sheet.lost,"saved tear")
		var hole := door.leaf.to_global(p)
		var dir := door.leaf.global_basis*ray
		check(c.pick(hole-dir*2,dir).get("id")!=id,"persistent aperture")
		check(door.glazing.cracked>0 and door.parts.glass.visible,"crack")
		r.command("observer","wire")
		r.command("observer","door",id)
		await ticks(135)
		check(door.joint.angle==door.OPEN and c.spec.wire_ok,"open after restore")
	else:
		await ticks(160)
		check(c.visits==0 and not c.is_physics_processing(),"parked")
		check(not r.command("driver","wire"),"authority")
		r.command("observer","lights")
		var start := c.spec.reserve(c.spec.battery)
		await ticks(60)
		var used := start-c.spec.reserve(c.spec.battery)
		check(absf(used-72)<2 and c.visits==0,"idle lamps")
		scene.held = {KEY_W:true}
		await ticks(120)
		check(c.speed()>3 and c.spec.watts==24072 and c.contacts==4,"drive")
		var axes := door.leaf.global_basis
		r.fire("observer",scene.flights,door.leaf.to_global(p),axes*ray,[0.5,260],true)
		await ticks(6)
		check(scene.hits==1 and door.outer.sheet.lost>0,"concurrent moving target")
		r.command("observer","wire")
		check(c.spec.watts==0 and c.speed()>2,"cut while driving")
		r.leave("observer")
		check(not r.command("observer","wire"),"leave")
		var snapshot := r.join("observer")
		check(not snapshot.wire and snapshot.damage==1,"rejoin")
		r.command("observer","wire")
		check(c.spec.watts==24072,"repair")
		scene.held = {KEY_A:true,KEY_W:true}
		await ticks(50)
		check(absf(c.main.rotation.y)>0.02,"steer")
		scene.held = {KEY_SPACE:true}
		await ticks(360)
		scene.held.clear()
		check(c.parked,"stop")
		scene.reset()
		c = scene.rig
		r = scene.session
		door = c.gates[id]
		check(r.command("observer","unload") and c.bodies.size()==2,"unload")
		var glass := door.leaf.to_global(Vector3(1,1.4,0))
		c.impact(c.pick(glass-ray*2,ray),ray,72,1)
		var at := door.leaf.to_global(p)
		c.impact(c.pick(at-ray*2,ray),ray,1024,0.21)
		check(r.delta().parts.size()==2 and r.delta().parts.size()==0,"sparse edits")
		r.command("observer","lights")
		await ticks(50)
		r.command("observer","wire")
		check(r.save_file(SAVE),"save")
	print("SEDAN_DRIVE checks=",checks," errors=",errors," charge=",c.spec.reserve(c.spec.battery)," holes=",door.outer.sheet.lost)
	scene.free()
	quit(int(errors>0))
