extends "power_network.gd"
const Payload = preload("crash_payload.gd")
const Spec = preload("crash_material.gd")
const Layers = preload("crash_layers.gd")
const Cage = preload("crash_cage.gd")
const Catalog = preload("sheet_catalog.gd")
const PACK_J := 1440000.0
const RADIUS := 0.435
const FLAT_RADIUS := 0.34
const GAUGE := 0.0012
const MOTOR_W := 6000.0
var wheels := []
var parts := []
var cells := {}
var span := 4.4
var layers := Layers.new()
var battery: int
var axle := {}
var running := false
var wheels_live := []
var elastic := {}
var damage_j := {}
var pack_failed := false
var failed_motors := {}


func _piece(key: String,at: Vector3,size: Vector3,kg: float,style: String,parent: int,area: float) -> int:
	var mat := Spec.Kind.SHEET if style=="sheet" else Spec.for_style(style)
	var stock := Stock.STEEL
	if mat==Spec.Kind.SHEET or mat==Spec.Kind.ALLOY:
		stock = Stock.ALLOY
	if mat==Spec.Kind.GLAZING:
		stock = Stock.GLASS
	var id := device(key,at,size,kg,stock,style)
	if parent>=0:
		join_parts(parent,id,stock,area)
	var p: Dictionary = graph.parts[id]
	p.merge({"at":at,"style":style,"material":mat,"parent":parent,"side":signf(at.z)})
	parts.append(p)
	damage_j[id] = 0.0
	var shape: Shape3D
	if style=="wheel":
		var cylinder := ConvexPolygonShape3D.new()
		var ring := PackedVector3Array()
		for j in 20:
			for z in [-1,1]:
				ring.append(Vector3(RADIUS*cos(j*TAU/20),RADIUS*sin(j*TAU/20),z*size.z*0.5))
		cylinder.points = ring
		shape = cylinder
	else:
		var box := BoxShape3D.new()
		box.size = size
		shape = box
	var cell := Cage.new(p,shape,true)
	if mat==Spec.Kind.SHEET or mat==Spec.Kind.FRAME:
		var profile := Catalog.get_profile("iron" if mat==Spec.Kind.SHEET else "steel")
		var ref_mat := cell.material
		cell.material = Spec.new(profile.name,profile.dent,profile.bend,profile.tear,
			ref_mat.compliance,ref_mat.recovery,profile.travel_mm/1000.0,profile.flex)
	cells[id] = cell
	return id


func _sheet(key: String,at: Vector3,size: Vector3,parent: int) -> void:
	var surface := size.x*size.y*size.z/size[size.min_axis_index()]
	var kg: float = Catalog.get_profile("iron").density*GAUGE*surface
	_piece(key,at,size,kg,"sheet",parent,0.045)


func _init() -> void:
	var middle := _piece("core",Vector3(0,0.55,0),Vector3(1.48,0.22,1.55),120,"frame",-1,0)
	battery = _piece("battery",Vector3(0,0.81,0),Vector3(1.32,0.30,1.58),145,"battery",middle,1.7)
	storage(battery,PACK_J,PACK_J)
	for x: int in [-1,1]:
		var end := "front" if x>0 else "rear"
		var beam := _piece(end,Vector3(x*1.41,0.55,0),Vector3(1.34,0.22,1.25),70,"frame",middle,4.6)
		_sheet(end+"_cover",Vector3(x*1.45,1.02,0),Vector3(1.36,0.09,1.70),beam)
		_sheet(end+"_face",Vector3(x*2.06,0.83,0),Vector3(0.10,0.34,1.7),beam)
		_piece(end+"_bar",Vector3(x*2.16,0.53,0),Vector3(0.16,0.25,1.86),15,"bumper",beam,0.5)
		for z: int in [-1,1]:
			var suffix := end+("_r" if z>0 else "_l")
			var motor := _piece("motor_"+suffix,Vector3(x*1.39,0.54,z*0.742),Vector3(0.45,0.34,0.228),22,"motor",beam,0.62)
			drive(motor,MOTOR_W,0.90,18.0)
			enabled[motor] = false
			var wheel := _piece("wheel_"+suffix,Vector3(x*1.39,RADIUS,z*1.045),Vector3(0.87,0.87,0.36),23,"wheel",motor,0.76)
			wheels.append(wheel)
			axle[wheel] = motor
		_piece(end+"_glass",Vector3(x*0.74,1.425,0),Vector3(0.06,0.71,1.45),9,"screen",middle,0.045)
	for z: int in [-1,1]:
		_sheet("door_"+str(z),Vector3(0,1.122,z*0.795),Vector3(1.47,0.30,0.065),middle)
		_piece("glass_"+str(z),Vector3(0,1.518,z*0.754),Vector3(1.40,0.48,0.056),6,"screen",middle,0.045)
	_sheet("roof",Vector3(0,1.82,0),Vector3(1.62,0.09,1.65),middle)
	layers.compile(self,cells)
	compile()


func _power() -> void:
	wheels_live.clear()
	for id in wheels:
		var motor: int = axle[id]
		var attached: bool = owner[id]==owner[ids.core]
		if attached:
			wheels_live.append(id)
		var on: bool = running and attached and owner[motor]==owner[battery] and not pack_failed and not failed_motors.has(motor)
		if enabled[motor]!=on:
			enabled[motor] = on
			groups[owner[motor]].erase("plan")
	super._power()


func throttle(on: bool) -> void:
	if running!=on:
		running = on
		_power()


func damage(id: int,point: Vector3,ray: Vector3,joules: float,rubber := false) -> Dictionary:
	if not owner.has(id) or not is_finite(joules) or joules<=0 or not point.is_finite() or not ray.is_finite() or ray.is_zero_approx():
		return {}
	var p: Dictionary = parts[id]
	var cell: Cage = cells[id]
	var spec := cell.material
	var q: float = joules/p.kg
	var normal := ray.normalized()
	var rec: Dictionary = layers.records[id]
	var wheel: bool = p.style=="wheel"
	var direct := wheel and not rubber
	var prev := graph.broken
	if rubber:
		cell.compress(normal,sqrt(2*q))
		q = cell.transmitted(q,normal)
	var before: float = rec.pressure
	# A side hit on the exposed metal rim bypasses the pneumatic liner.
	if direct:
		rec.pressure = 0
	q = layers.route(id,q,normal,cell,groups[owner[id]].ids,false,p.kg,self)
	if before>0 and rec.pressure==0 and rubber:
		# Collapse only the tread cage. The rim has its own displacement field.
		for i in cell.N:
			var radial := cell.rest[i]*Vector3(1,1,0)
			cell._push(i,radial*(FLAT_RADIUS/RADIUS-1.0))
	if direct:
		rec.pressure = before
	if not rubber:
		cell.compress(normal,sqrt(2*q))
	elastic[id] = true
	if q>=spec.dent:
		cell.indent(point,normal,minf(1.0,q/spec.bend))
	if q>=spec.bend and not wheel:
		cell.bend(point,normal,p.size.length()*0.67,minf(0.19,0.034*q/spec.bend)*spec.flex)
	if cell.changed:
		cell.rebuild()
	damage_j[id] += maxf(0.0,q-spec.dent)*p.kg
	if motors.has(id) and damage_j[id]>p.kg*Payload.RESERVE[Payload.ENGINE]:
		failed_motors[id] = true
		_power()
	if id==battery and damage_j[id]>p.kg*Payload.RESERVE[Payload.BATTERY]:
		pack_failed = true
		enabled[id] = false
		groups[owner[id]].erase("plan")
		_power()
	var threshold: float = spec.tear*p.kg
	if wheel:
		threshold *= 1.35
	if damage_j[id]>threshold:
		# Only newly available fracture work loads the remaining interfaces.
		var excess: float = damage_j[id]-threshold
		damage_j[id] = threshold
		var uid: int = owner[id]
		var start := Time.get_ticks_usec()
		_partition(uid,graph.load_front(groups[uid].ids,point,normal,excess,id),start)
	for pane in layers.pending:
		var glass: Dictionary = layers.records[pane]
		# A pane stays a single cracked fragment. Excess work tears its seal.
		if owner[pane]!=owner[ids.core]:
			continue
		var work: float = (glass.glass-glass.fracture)*parts[pane].kg
		if work>0:
			strike(pane,work)
			glass.glass = glass.fracture
	layers.pending.clear()
	var title: String = "Резина" if rubber else spec.label
	match p.style:
		"battery": title = "Батарея"
		"motor": title = "Электромотор"
		"screen": title = "Стекло"
	return {"severed":graph.broken-prev,"puncture":before>0 and rec.pressure==0,
		"depth":maxf(cell.depth,cell.rim_depth),"material":title}
