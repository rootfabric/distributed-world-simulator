extends SceneTree
const Rig = preload("res://scripts/research/fabric_planet/crash_rig.gd")
var checks := 0
var errors := 0


func _initialize() -> void:
	call_deferred("run")


func check(ok: bool, title: String) -> void:
	checks += 1
	if not ok:
		print("FAIL ",title)
		errors += 1


func model(k: int, altitude: float, force: Vector3) -> Rig:
	var rig := Rig.new()
	root.add_child(rig)
	rig.setup(k,altitude,force,Vector3.ZERO,false)
	return rig


func run() -> void:
	for k in 3:
		var rig := model(k,6,Vector3.ZERO)
		var stock := rig.stock
		check(stock.kg==[70,1018,3152][k],"empty mass")
		check(stock.parts.size()==[13,16,25][k],"part count")
		var b = rig.bodies[0]
		for i in stock.parts.size():
			var p: Dictionary = stock.parts[i]
			check(p.parent<i and (p.parent>=0 or i==0) and p.work>0.0,"tree")
			check(b.shape_owner_get_owner(b.shape_find_owner(i)).position.is_equal_approx(p.at-stock.center),"shape map")
		await physics_frame
		rig.launch()
		rig.launch()
		for i in 160:
			rig.step(1.0/60)
			await physics_frame
			if rig.hits:
				break
		check(rig.lost==4 and rig.bodies.size()==5,"medium")
		check(rig.hits.size()==1 and rig.hits[0].surface=="Ground","ground")
		for id in rig.hits[0].broken:
			check(stock.parts[id].style==("pad" if k==2 else "wheel"),"first local loss")
		rig.free()
		await physics_frame

		# The same non-axial force on each empty body must give impulse / mass.
		var force := Vector3(1500,450,-900)
		rig = model(k,14,force)
		await physics_frame
		rig.launch()
		var v: Vector3 = force*0.2/stock.kg
		for i in 9:
			await physics_frame
		var actual: Vector3 = rig.bodies[0].linear_velocity
		check(absf(actual.x-v.x)<0.001 and absf(actual.z-v.z)<0.001,"lateral impulse")
		check(absf(actual.y-(v.y-9.81*9/60))<0.18,"gravity and vertical impulse")
		check(not rig.hits and rig.lost==0,"airborne")
		rig.free()
		await physics_frame

		# Isolate breakup from solver timing. Include rotation and translation.
		rig = model(k,10,Vector3.ZERO)
		b = rig.bodies[0]
		b.freeze = false
		b.rotation = Vector3(-0.3,0.27,0.8)
		b.linear_velocity = Vector3(3,1,2)
		b.angular_velocity = Vector3(0.1,-2,1)
		var before: Vector3 = b.linear_velocity*b.mass
		var center: Vector3 = b.position
		var at := {}
		for i in stock.parts.size():
			at[i] = b.transform*(stock.parts[i].at-b.pivot)
		b.impacts.append({"surface":"Ground","id":1,"point":stock.parts[1].at,"speed":27.0,"energy_v2":729.0})
		rig._impact(b)
		check(rig.lost>0,"breakup")
		var after := Vector3.ZERO
		var moment := Vector3.ZERO
		for chunk in rig.bodies:
			after += chunk.linear_velocity*chunk.mass
			moment += chunk.position*chunk.mass
			for id in chunk.ids:
				var now: Vector3 = chunk.transform*(stock.parts[id].at-chunk.pivot)
				check(now.distance_to(at[id])<1e-6,"continuous pose")
		check(after.distance_to(before)<0.001,"linear momentum")
		check((moment/stock.kg).distance_to(center)<1e-6,"center")
		rig.free()
		await physics_frame
	print("CRASH_TEST ",checks," errors ",errors)
	quit(int(errors>0))
