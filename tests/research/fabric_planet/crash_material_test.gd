extends SceneTree
const Flex = preload("res://scripts/research/fabric_planet/crash_flex.gd")
const Spec = Flex.MaterialSpec
var checks := 0
var errors := 0


func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		errors += 1
		print("FAIL ",message)


func _initialize() -> void:
	call_deferred("run")


func same_panel(kind: Spec.Kind, speed: float) -> Dictionary:
	# Controlled input to the production impact path. Change only the material
	# of the same side panel. Keep geometry, connection, mass and contact fixed.
	var d := Flex.new()
	root.add_child(d)
	d.setup(1,8,Vector3.ZERO,Vector3.ZERO,false)
	var id := 5
	var cell: Flex.Cage = d.cells[id]
	check(d.stock.parts[id].style=="door","coupon location")
	cell.material = Spec.profile(kind)
	var b = d.bodies[0]
	b.freeze = false
	b.impacts.append({"id":id,"point":cell.center+Vector3.BACK*cell.size.z*0.5,
		"surface":"Barrier","normal":Vector3.FORWARD,"speed":speed,"energy_v2":speed*speed})
	d._impact(b)
	var info := {"profile":cell.material.label,"mps":speed,"stage":d.peak_stage,
		"dent_mm":cell.local_depth*1000,"elastic_mm":cell.peak_compression*1000,
		"bend_mm":d.frame_bend*1000,"lost":d.lost,"work":d.hits[0].work}
	check(info.dent_mm<=cell.size.z*500,"limited to panel thickness")
	print("PANEL ",JSON.stringify(info))
	d.free()
	return info


func drop(mode: Spec.Tyre, height: float) -> Dictionary:
	var d := Flex.new()
	d.tyre_mode = mode
	root.add_child(d)
	d.setup(1,height,Vector3.ZERO,Vector3.ZERO,false)
	check(d.stock.kg==1018 and d.cells.size()==16,"wheel mass counted once")
	var wheel: Flex.Cage = d.cells[3]
	var surface := wheel.surface
	await physics_frame
	d.launch()
	var first := false
	for j in 1200:
		d.step(1.0/60)
		if d.hits and not first:
			first = true
			check(d.hits.front().patches.size()==4,"four contact patches")
			check(wheel.compression.length()>0.0 and wheel.active_surface!=surface,"temporary squash")
			check(wheel.peak_compression<=wheel.stroke(Vector3.UP)+0.0001,"available travel")
		await physics_frame
		if not d.busy():
			break
	check(first and not d.busy() and not d.springs,"returns to rest")
	var mass := 0.0
	for b in d.bodies:
		mass += b.mass
		for i in b.ids.size():
			var owner_id: int = b.shape_find_owner(i)
			var id: int = b.part_by_owner[owner_id]
			check(d.shapes[id]==b.shape_owner_get_owner(owner_id),"stable shape")
			var cell: Flex.Cage = d.cells[id]
			check(d.shapes[id].shape==cell.surface and cell.compression==Vector3.ZERO,"permanent collider")
			if cell.tyre:
				for j in Flex.Cage.N:
					var radial: Vector3 = cell.offsets[j]-cell.carrier
					check(radial.distance_to(cell.rim_set[j]*Flex.Cage.TYRE_FOLLOW)<0.00051,"envelope follows rim")
	check(absf(mass-1018)<0.001,"mass balance after tear")
	check(wheel.rim_depth==0.0 or wheel.surface!=surface,"contour changed")
	check(d.tyre_set<d.rim_set or d.rim_set==0,"rubber recovers")
	for hit in d.hits:
		check(hit.tyre_work>=0 and hit.tyre_work+hit.joint_work<=hit.work+0.001,"work budget")
	var info := {"mode":Spec.TYRE_NAMES[mode],"height":height,"stage":d.peak_stage,
		"peak_mm":1000*d.peak_tyre,"contour_mm":1000*d.tyre_set,"rim_mm":1000*d.rim_set,
		"lost":d.lost,"impact_mps":d.hits[0].speed,"ticks":d.ticks}
	print("TYRE ",JSON.stringify(info))
	d.free()
	await physics_frame
	return info


func run() -> void:
	for kind in 3:
		var stock := Flex.Stock.new(kind)
		for part in stock.parts:
			check(part.material!=Spec.Kind.UNIFORM,"assigned profile")
			var mat = Spec.profile(part.material)
			check(0<mat.dent and mat.dent<mat.bend and mat.bend<mat.tear,"threshold order")
	for speed in [9.0,15.0,23.0]:
		var sheet := same_panel(Spec.Kind.SHEET,speed)
		var frame := same_panel(Spec.Kind.FRAME,speed)
		check(sheet.work==frame.work and sheet.stage>frame.stage,"material response")
		check(frame.dent_mm<sheet.dent_mm,"residual depth")
		check(frame.elastic_mm<sheet.elastic_mm,"elastic response")
	var gentle := await drop(Spec.Tyre.STANDARD,0.35)
	check(gentle.stage==1 and gentle.rim_mm==0,"gentle rebound")
	var standard := await drop(Spec.Tyre.STANDARD,6)
	var soft := await drop(Spec.Tyre.SOFT,6)
	var hard := await drop(Spec.Tyre.HARD,6)
	check(soft.impact_mps==standard.impact_mps and standard.impact_mps==hard.impact_mps,"equal speed")
	check(soft.peak_mm>standard.peak_mm and standard.peak_mm>hard.peak_mm,"tyre stroke")
	check(soft.rim_mm<standard.rim_mm and standard.rim_mm<hard.rim_mm,"rim protection")
	var heavy := await drop(Spec.Tyre.STANDARD,35)
	check(heavy.rim_mm>standard.rim_mm and heavy.lost==4,"overload")
	print("MATERIAL_TEST ",checks," errors ",errors)
	quit(int(errors>0))
