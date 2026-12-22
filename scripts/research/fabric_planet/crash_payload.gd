extends RefCounted
## Movements are resolved within captive bays at impact, in hull coordinates.
## Neither mounts nor the contents of a module have physics owners.
const NAMES := ["Двигатель","АКБ","Бак","Груз"]
const RESERVE := [46.0,32.0,39.0,52.0]
const MOUNT_WORK := [45.0,29.0,38.0,21.0]
const MODES := ["Штатные","Слабые","Усиленные"]
const FACTORS := [1.0,0.48,2.1]
const ENGINE := 0
const BATTERY := 1
const TANK := 2
const CARGO := 3
var modules := []
var kg := 0.0
var moment := Vector3.ZERO
var inertia := Vector3.ZERO
var elements := 0
var visits := 0
var strikes := 0
var failures := 0
var loose := 0
var drive := false
var leak := false
var isolated := false
var peak_shift := 0.0
var mount_mode := 0


func _init(kind: int, mounts := 0, cells := 64) -> void:
	mount_mode = mounts
	match kind:
		0:
			_add(CARGO,Vector3(0.12,0.86,0),Vector3(0.92,0.36,0.51),48,8,2)
		1:
			_add(ENGINE,Vector3(1.39,0.94,0),Vector3(0.78,0.41,0.96),160,4,4)
			_add(BATTERY,Vector3(0.51,0.88,0.31),Vector3(0.44,0.28,0.48),24,cells,2)
			_add(TANK,Vector3(-0.50,0.9,-0.18),Vector3(0.69,0.27,0.86),54,2,2)
			_add(CARGO,Vector3(-1.44,0.94,0),Vector3(0.63,0.36,1.03),80,8,2)
		2:
			_add(ENGINE,Vector3(-1.38,1.22,0),Vector3(1.24,0.68,1.10),480,8,6)
			_add(BATTERY,Vector3(0.01,1.12,0.43),Vector3(1.0,0.5,0.56),180,cells,4)
			_add(TANK,Vector3(0.01,1.12,-0.43),Vector3(1.0,0.53,0.56),260,2,4)
			_add(CARGO,Vector3(1.39,1.17,0),Vector3(1.16,0.64,1.18),320,16,4)
	drive = kind!=0


func _add(type: int, at: Vector3, size: Vector3, mass: float, count: int, mounts: int) -> void:
	# Sum equivalent subunits in parallel. Retain only the reduced module.
	var total := 0.0
	var strength := 0.0
	var reserve := 0.0
	var local_inertia := Vector3.ZERO
	var unit := size
	unit.x /= count
	for i in count:
		total += mass/count
		reserve += mass*RESERVE[type]/count
		var x := (i-0.5*(count-1))*unit.x
		local_inertia += box_inertia(mass/count,unit,Vector3.RIGHT*x)
	for i in mounts:
		strength += mass*MOUNT_WORK[type]*FACTORS[mount_mode]/mounts
	elements += count+mounts
	kg += total
	modules.append({"type":type,"at":at,"size":size,"kg":total,"limit":strength,
		"capacity":reserve,"wear":0.0,"damage":0.0,"offset":Vector3.ZERO,
		"clearance":Vector3(0.092,0.025,0.077),"inertia":local_inertia})


static func box_inertia(mass: float, size: Vector3, offset: Vector3) -> Vector3:
	var q := size*size/12.0+offset*offset
	return mass*Vector3(q.y+q.z,q.x+q.z,q.x+q.y)


func _reduce() -> void:
	moment = Vector3.ZERO
	inertia = Vector3.ZERO
	for m in modules:
		var pos: Vector3 = m.at+m.offset
		moment += m.kg*pos
		inertia += m.inertia+box_inertia(m.kg,Vector3.ZERO,pos)


func about(pivot: Vector3) -> Vector3:
	# Shift the cached diagonal inertia from the root to the group COM.
	var center := moment/kg
	return inertia-box_inertia(kg,Vector3.ZERO,center)+box_inertia(kg,Vector3.ZERO,center-pivot)


func install(stock: RefCounted) -> void:
	var root: Vector3 = stock.parts[0].at
	for m in modules:
		m.at -= root
	_reduce()
	stock.center = (stock.center*stock.kg+kg*root+moment)/(stock.kg+kg)
	stock.kg += kg


func impact(point: Vector3, normal: Vector3, specific: float, span: float) -> float:
	var used := 0.0
	var moved := false
	for m in modules:
		visits += 1
		var pos: Vector3 = m.at+m.offset
		var proximity := clampf(1.0-point.distance_to(pos)/(span*0.63),0.0,1.0)
		var q := specific*(0.36+0.64*proximity)
		var energy: float = m.kg*q
		# Axial restraint is strongest vertically. The tank and cargo have
		# transverse straps, the engine uses compliant vibration mounts.
		var factor := 0.66+0.31*absf(normal.y)
		if m.type>=TANK:
			factor += 0.18*absf(normal.z)
		var limit: float = m.limit*factor
		var load := maxf(0.0,energy-m.kg*6.0)
		var restraint := minf(load,limit*(1.0-m.wear))
		var attached: bool = m.wear<1.0
		m.wear = minf(1.0,m.wear+restraint/limit)
		if m.wear>=0.999999:
			m.wear = 1.0
			if attached:
				loose += 1
		var transferred := maxf(0.0,load-restraint)
		if m.wear==1.0 and transferred>0:
			# Resolve free travel and the stop in one event, without ticking
			# an internal rigid body while the vehicle moves or sleeps.
			var travel: Vector3 = -normal*minf(0.45,transferred/m.kg*0.014)
			var target: Vector3 = m.offset+travel
			var end := target.clamp(-m.clearance,m.clearance)
			var stop := clampf((target-end).length()/maxf(1e-12,travel.length()),0,1)
			if stop>0.0:
				strikes += 1
			transferred *= stop
			moved = moved or end!=m.offset
			m.offset = end
			peak_shift = maxf(peak_shift,end.length())
		var crush := minf(transferred,m.capacity*(1.0-m.damage))
		used += restraint+crush
		if m.damage<1.0:
			m.damage = minf(1.0,m.damage+crush/m.capacity)
			if m.damage>=0.999999:
				m.damage = 1.0
				failures += 1
				if m.type==TANK:
					leak = true
				if m.type==BATTERY:
					isolated = true
				if m.type!=CARGO:
					drive = false
	if moved:
		_reduce()
	return used


func report() -> Dictionary:
	var state := []
	for m in modules:
		state.append({"type":m.type,"kg":m.kg,"mount":m.wear,"damage":m.damage,
			"mm":[m.offset.x*1000,m.offset.y*1000,m.offset.z*1000]})
	return {"kg":kg,"elements":elements,"modules":state,"loose":loose,"failed":failures,
		"visits":visits,"drive":drive,"leak":leak,"isolated":isolated,"stops":strikes,"shift":peak_shift}
