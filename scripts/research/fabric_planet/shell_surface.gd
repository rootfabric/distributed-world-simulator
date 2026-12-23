extends RefCounted
## Structured material coordinates. The sampler can supply any non-degenerate
## rectangular patch in 3D, including a curved boundary around a wheel arch.
const Catalog = preload("sheet_catalog.gd")
const Graph = preload("fracture_graph.gd")
const NX := 64
const NY := 24
const W := NX+1
const N := W*(NY+1)
const SIDE := 8
const COLS := NX/SIDE
const COUNT := COLS*(NY/SIDE)
const GAUGE := 0.0008
const BOLT_R := 0.045
var material: Dictionary
var thickness: float
var rest := PackedVector3Array()
var pos := PackedVector3Array()
var plastic := PackedVector3Array()
var spring := {}
var work := PackedFloat64Array()
var live := PackedByteArray()
var kg := PackedFloat64Array()
var bolts := []
var mount := Graph.new()
var dirty := {}
var releases := []
var original := 0.0
var mass := 0.0
var shed := 0.0
var removed := 0.0
var lost := 0
var peak := 0.0
var last := ""
var anchor_count := 0
var revision := 0


static func fender(u: float,v: float) -> Vector3:
	var t := 4.0*u
	var x: float
	var y: float
	if t<1.0:
		x = lerpf(-1.34,-0.51,t)
		y = 0.32+0.29*pow(t,9)
	elif t<=3.0:
		var angle := (t-1.0)*PI/2
		x = -0.51*cos(angle)
		y = 0.61+0.51*sin(angle)
	else:
		x = lerpf(0.51,1.34,t-3.0)
		y = 0.34+0.27*pow(4-t,9)
	var top := 1.54-0.084*x*x-0.042*x
	var shoulder := smoothstep(0.66,1.0,v)
	var z := 0.183+0.093*sin(v*PI)-0.052*x*x-0.31*shoulder
	z += 0.034*exp(-v*19.0)-0.013*exp(-pow((v-0.63)*32,2))
	x = lerpf(x,(u-0.5)*2.68,smoothstep(0,1,v)*0.46)
	x *= 1-0.035*pow(1-v,3)-0.016*shoulder
	return Vector3(x,lerpf(y,top,v)+0.056*sin(v*PI),z)


func _init(sample := Callable(),grade := "steel",gauge := GAUGE) -> void:
	material = Catalog.get_profile(grade)
	thickness = gauge
	assert(gauge>0 and material.response=="metal")
	for y in NY+1:
		for x in W:
			var u := float(x)/NX
			var v := float(y)/NY
			rest.append(sample.call(u,v) if sample.is_valid() else fender(u,v))
	pos = rest.duplicate()
	plastic.resize(N)
	work.resize(N)
	live.resize(NX*NY)
	live.fill(1)
	for cell in NX*NY:
		var i := vertex(cell)
		var area := ((rest[i+1]-rest[i]).cross(rest[i+W]-rest[i]).length()+
			(rest[i+1]-rest[i+W+1]).cross(rest[i+W]-rest[i+W+1]).length())*0.5
		assert(area>0.0000001)
		kg.append(area*thickness*material.density)
		original += kg[cell]
	mass = original
	for patch in COUNT:
		dirty[patch] = true
	mount.add_part(Vector3.ZERO,original)
	for cell in [4+4*NX,59+4*NX,5+16*NX,58+16*NX]:
		var i := vertex(cell)
		var at := (rest[i+1]+rest[i+W])*0.5
		var normal := (rest[i+1]-rest[i]).cross(rest[i+W]-rest[i]).normalized()
		var support := mount.add_part(at-normal*0.03,0.12)
		mount.connect_parts(0,support,at,normal,0.1,{"opening":1650.0,"shear":2050.0,"grain":0.0})
		bolts.append({"cell":cell,"at":at,"normal":normal})
	anchor_count = bolts.size()


static func vertex(cell: int) -> int:
	return cell+cell/NX


static func patch_id(cell: int) -> int:
	return (cell%NX)/SIDE+(cell/NX)/SIDE*COLS


func _mark(i: int) -> void:
	var x := i%W
	var y := i/W
	for py in range(maxi(0,y-2)/SIDE,mini(NY-1,y+1)/SIDE+1):
		for px in range(maxi(0,x-2)/SIDE,mini(NX-1,x+1)/SIDE+1):
			dirty[py*COLS+px] = true


func _unbolt(index: int) -> void:
	var bond: Dictionary = mount.bonds[index]
	if bond.damage>=1:
		return
	bond.damage = 1.0
	mount.broken += 1
	anchor_count -= 1


func attached(index: int) -> bool:
	return mount.bonds[index].damage<1.0


func _remove(cell: int) -> void:
	live[cell] = 0
	mass -= kg[cell]
	dirty[patch_id(cell)] = true


func _flood(seed: int,seen: PackedByteArray) -> PackedInt32Array:
	var cells := PackedInt32Array([seed])
	seen[seed] = 1
	var cursor := 0
	while cursor<cells.size():
		var c := cells[cursor]
		cursor += 1
		for other: int in [c-1,c+1,c-NX,c+NX]:
			if other<0 or other>=live.size() or seen[other] or not live[other]:
				continue
			if absi(other%NX-c%NX)>1:
				continue
			cells.append(other)
			seen[other] = 1
	return cells


func partition() -> void:
	# Only on topology changes. A single intact bolt can carry an island.
	var seen := PackedByteArray()
	seen.resize(live.size())
	for n in bolts.size():
		var c: int = bolts[n].cell
		if not live[c]:
			_unbolt(n)
		if attached(n) and not seen[c]:
			_flood(c,seen)
	for c in live.size():
		if not live[c] or seen[c]:
			continue
		var cells := _flood(c,seen)
		var total := 0.0
		for id in cells:
			total += kg[id]
			_remove(id)
		shed += total
		releases.append({"cells":cells,"mass":total})
	mass = 0.0 if not anchor_count else maxf(0,mass)


func _move(i: int) -> void:
	pos[i] = rest[i]+plastic[i]+spring.get(i,Vector3.ZERO)
	_mark(i)


func relax(dt: float) -> void:
	for i in spring.keys():
		var offset: Vector3 = spring[i]*exp(-26.0*dt)
		if offset.length()<0.0002:
			spring.erase(i)
		else:
			spring[i] = offset
		_move(i)


func strike(at: Vector3,direction: Vector3,energy: float,compact: bool,bolt := -1) -> bool:
	if not at.is_finite() or not direction.is_finite() or direction.is_zero_approx() or energy<=0 or not is_finite(energy) or mass<=0:
		return false
	var ray := direction.normalized()
	var before := anchor_count
	var holes := lost
	if bolt>=0:
		if bolt>=bolts.size() or not attached(bolt):
			return false
		var edge: Dictionary = mount.bonds[bolt]
		var ratio: float = edge.damage+energy/mount.cost(edge,ray)
		last = "Болт повреждён"
		if ratio>=1:
			_unbolt(bolt)
			last = "Болт сорван"
			partition()
		else:
			edge.damage = ratio
		revision += 1
		return true
	var radius := 0.145 if compact else 0.275
	var q: float = energy/(PI*radius*radius*material.density*thickness)
	var changed := {}
	var maximum := 0.0
	# Material work is cumulative. Distances are taken on the current
	# surface so later hits follow an already displaced lip.
	for i in N:
		var d := pos[i].distance_squared_to(at)/(radius*radius)
		if d>=1:
			continue
		var local := q*(1-d)*(1-d)
		var fatigue := maxf(0.0,local-material.dent)
		work[i] += fatigue
		maximum = maxf(maximum,work[i])
		var elastic := 0.018*minf(1.0,local/material.dent)*(1-d)
		if elastic>0.0002:
			spring[i] = ray*elastic
		if fatigue>0:
			var fold: float = 0.063*material.flex*pow(fatigue/(material.bend-material.dent),0.72)
			var limit: float = material.travel_mm*0.001
			plastic[i] = (plastic[i]+ray*minf(0.17,fold)).limit_length(limit)
			peak = maxf(peak,plastic[i].length())
			var x := i%W
			var y := i/W
			for cy in range(maxi(0,y-1),mini(y+1,NY)):
				for cx in range(maxi(0,x-1),mini(x+1,NX)):
					changed[cy*NX+cx] = true
		_move(i)
	for c in changed:
		if not live[c]:
			continue
		var i := vertex(c)
		if (work[i]+work[i+1]+work[i+W]+work[i+W+1])*0.25>=material.tear:
			_remove(c)
			removed += kg[c]
			lost += 1
	for n in bolts.size():
		if not attached(n):
			continue
		var cell: int = bolts[n].cell
		var i := vertex(cell)
		if not live[cell] or ((plastic[i+1]+plastic[i+W])*0.5).length()>0.032:
			_unbolt(n)
	if lost!=holes or before!=anchor_count:
		partition()
	last = "Упругий прогиб"
	if maximum>0:
		last = "Вмятина" if maximum<material.bend else "Складка"
	if lost>holes:
		last = "Сквозной разрыв"
	if before!=anchor_count:
		last += "  ·  отрыв крепления"
	revision += 1
	return true
