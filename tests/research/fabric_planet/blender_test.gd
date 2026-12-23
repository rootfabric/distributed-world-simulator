extends SceneTree

const Scene = preload("res://scripts/research/fabric_planet/blender_range.tscn")
const Car = preload("res://scripts/research/fabric_planet/sedan_car.gd")
const SAVE := "user://fabric_blender_test.bin"
var errors := 0
var checks := 0
var scene


func _initialize() -> void:
	call_deferred("run")


func check(ok: bool,label: String) -> void:
	checks += 1
	if not ok:
		print("FAIL ",label)
		errors += 1


func ticks(n: int) -> void:
	for i in n:
		await physics_frame


func seams(c: Car) -> void:
	var worst := 0.0
	var door_gap := 0.0
	for e in [-1,1]:
		var end := "front" if e>0 else "rear"
		var lid: int = c.spec.ids[end+"_cover"]
		for s in [-1,1]:
			var wing: int = c.spec.ids["wing_"+end+("_l" if s<0 else "_r")]
			var d: Car.Door = c.gates[c.spec.ids["door%d_%d"%[s,e]]]
			for i in 65:
				var a: Vector3 = c.skins[wing].to_global(c.panels[wing].sheet.rest[24*65+i])
				var b: Vector3 = c.skins[lid].to_global(c.panels[lid].sheet.rest[(24*65 if s>0 else 0)+i])
				worst = maxf(worst,a.distance_to(b))
			for i in 25:
				var a: Vector3 = c.skins[wing].to_global(c.panels[wing].sheet.rest[65*i])
				var b := d.leaf.to_global(d.outer.sheet.rest[65*i+(64 if e*s>0 else 0)])
				door_gap = maxf(door_gap,a.distance_to(b))
			var outline: Array = d.parts.window
			var correct := true
			for i in range(1,outline.size()-1):
				var a: Vector3 = outline[i]-outline[0]
				var b: Vector3 = outline[i+1]-outline[0]
				correct = correct and a.cross(b).z < -1e-9
			check(correct,"side glass fan follows local winding")
			check(is_equal_approx(d.mass(),c.spec.parts[c.spec.ids["door%d_%d"%[s,e]]].kg),"door mass")
	print("wing_deck_max_mm=",worst*1000," door_wing_max_mm=",door_gap*1000)
	check(worst<0.00001 and door_gap<0.0061,"shared edges")


func run() -> void:
	var start := Time.get_ticks_usec()
	scene = Scene.instantiate()
	root.add_child(scene)
	var c: Car = scene.rig
	print("scene_cold_ms=",(Time.get_ticks_usec()-start)/1000.0," mass=",c.main.mass," hash=",c.body_hash())
	check(c.lyra and c.Lyra.pieces.size()==31 and c.body_hash().length()==64,"import")
	check(c.bodies.size()==1 and c.main.get_child_count()==43,"compiled")
	await ticks(120)
	check(c.visits==0 and not c.is_physics_processing(),"asleep")
	seams(c)
	var id: int = c.spec.doors[-1]
	var door: Car.Door = c.gates[id]
	var other := Car.new(10000,false,true)
	root.add_child(other)
	check(other.gates[id].outer.patches[0].model.mesh==door.outer.patches[0].model.mesh,"same panel shared")
	check(c.gates[c.spec.doors[0]].outer.patches[0].model.mesh!=door.outer.patches[0].model.mesh,"distinct profiles")
	other.free()
	c.operate(id)
	await ticks(136)
	check(door.joint.angle==door.OPEN and c.forms[id].global_position.z>1.5,"swing")
	c.operate(id)
	await ticks(136)
	check(door.latched,"latch")
	var point := door.leaf.to_global(Vector3(.74,.50,0))
	var h := c.pick(point+Vector3.BACK*2,Vector3.FORWARD)
	check(h.get("id")==id and h.get("part")=="outer","outer sheet")
	c.impact(h,Vector3.FORWARD,1024,.2)
	check(door.outer.sheet.lost>0 and door.inner.sheet.lost>0,"pierced")
	check(c.pick(point+Vector3.BACK*2,Vector3.FORWARD).get("id")!=id,"through aperture")
	check(scene.session.save_file(SAVE),"saved")
	var data: Dictionary = scene.Session.read_file(SAVE)
	scene.reset()
	data.body_hash = "mismatch"
	check(not scene.session.restore(data),"foreign geometry rejected")
	data.body_hash = scene.rig.body_hash()
	check(scene.session.restore(data) and scene.rig.gates[id].outer.sheet.lost>0,"restore")
	scene.reset()
	c = scene.rig
	var hood: int = c.spec.ids.front_cover
	var target: Vector3 = c.skins[hood].to_global(c.panels[hood].sheet.rest[12*65+32])
	h = c.pick(target+Vector3.UP*2,Vector3.DOWN)
	check(h.get("id")==hood and h.world.distance_to(target)<0.001,"imported hood")
	c.impact(h,Vector3.DOWN,3000,.2)
	check(c.panels[hood].sheet.lost>0 and not c.panels[c.spec.ids.roof].bakes,"local rebuild")
	print("hood_lost=",c.panels[hood].sheet.lost," hood_bakes=",c.panels[hood].bakes," roof_bakes=",c.panels[c.spec.ids.roof].bakes)
	scene.reset()
	c = scene.rig
	var charge := c.spec.reserve(c.spec.battery)
	scene.held = {KEY_W:true}
	await ticks(140)
	check(c.speed()>2 and c.spec.reserve(c.spec.battery)<charge,"drive")
	c.service("wire")
	await ticks(2)
	check(c.spec.watts==0,"power cut")
	for speed in [7,16,26,-16]:
		scene.reset()
		c = scene.rig
		var original := c.main.mass
		scene.launch_crash(absf(speed),speed<0)
		await ticks(112)
		var mass := c.loose_kg
		for body in c.bodies.values():
			mass += body.mass
		var hit := c.crash
		print("test=",speed," normal_mps=",hit.normal_speed," broken=",c.spec.graph.broken,
			" bodies=",c.bodies.size()," mass=",mass," work_j=",hit.spent," lost_j=",hit.joules,
			" peak_job_us=",hit.worst_us)
		check(is_equal_approx(original,mass) and hit.count==1 and not hit.pending and hit.spent<=hit.joules
			and hit.spent>0 and c.spec.graph.broken>0 and c.bodies.size()>1,"crash")
	scene.free()
	print("LYRA checks=",checks," errors=",errors)
	quit(int(errors>0))
