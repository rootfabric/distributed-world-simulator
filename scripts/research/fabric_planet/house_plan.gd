extends RefCounted
## Immutable drawing shared by the hundred foundations. Part order is also
## support order. Each bearing needs at least one live part under it.
const ORIGIN := Vector2(-8,-6)
const W := 0.32
const H := 0.19
const T := 0.2
const ROWS := 12
const WIDTH := W*16
const DEPTH := W*12+T*2
const EAVES := ROWS*H
const SPANS := 8
const BRICK := 0
const BEAM := 1
const DECK := 2
const ROOF := 3
const STEP := 4
const PITCH := EAVES+0.2
const STREET := 6.4
var village := false
var upper := {}
var middle := []
var top := []
var neighbours := []
const MASS := [12,36,84]
const RADII := [0.10,0.16,0.21]
const SPEED := 10.0
const G := 9.81
const DT := 1.0/30.0
const FOUNDATION := Vector3(WIDTH+0.32,0.1,DEPTH+0.32)
const TILT := 0.39
var pose: Array[Transform3D] = []
var size := PackedVector3Array()
var kind := PackedByteArray()
var kg := PackedFloat64Array()
var limit := PackedFloat64Array()
var seats := []
var columns := {}
var cells := {}
var facade := PackedInt32Array()
var total := 0.0
var boxes := {}
var count := 0


func _part(k: int, at: Transform3D, dims: Vector3, mass: float, strength: float,
		bearings: Array, face := -1) -> int:
	var id := pose.size()
	pose.append(at)
	size.append(dims)
	kind.append(k)
	kg.append(mass)
	total += mass
	limit.append(strength)
	seats.append(bearings)
	facade.append(face)
	return id


func _wall(face: int, width: int, left: int, right: int, sill: int, beam: int) -> void:
	var side := face>=2
	for y in ROWS:
		for x in width:
			if x>=left and x<=right and y>=sill and y<beam:
				continue
			var lintel := y==beam and x>=left-1 and x<=right+1
			if lintel and x!=left-1:
				continue
			var span := right-left+3 if lintel else 1
			var along := (x+0.5*span-0.5*width)*W
			var p := Vector3(along,(y+0.5)*H,(DEPTH-T)*0.5*(1 if face==0 else -1))
			var dims := Vector3(span*W,H,T)
			if side:
				p = Vector3((WIDTH-T)*0.5*(1 if face==2 else -1),p.y,along)
				dims = Vector3(T,H,span*W)
			var seats_at := []
			if y>0:
				seats_at.append([cells[Vector3i(face,x,y-1)]])
				if lintel:
					seats_at.append([cells[Vector3i(face,x+span-1,y-1)]])
			var id := _part(BEAM if lintel else BRICK,Transform3D(Basis.IDENTITY,p),
				dims,6.0*span if lintel else 4.0,12500 if lintel else 4350,seats_at,face)
			for dx in span:
				cells[Vector3i(face,x+dx,y)] = id
			if not lintel:
				var key := Vector2i(face,x)
				if not columns.has(key):
					columns[key] = []
				columns[key].append(id)


func _init(settlement := false) -> void:
	village = settlement
	_wall(0,16,6,9,0,11)
	_wall(1,16,5,10,4,9)
	for face in [2,3]:
		_wall(face,12,4,7,4,9)
	if village:
		_storey()
	for i in SPANS:
		var x := (i-3.5)*W*2
		var supports := []
		for face in [0,1]:
			var pair := []
			for j in [2*i,2*i+1]:
				var id: int = (upper if village else cells)[Vector3i(face,j,ROWS-1)]
				if not pair.has(id):
					pair.append(id)
			supports.append(pair)
		var height := EAVES+(PITCH if village else 0.0)
		var slab := _part(DECK,Transform3D(Basis.IDENTITY,Vector3(x,height+0.1,0)),
			Vector3(W*2,0.2,DEPTH),140.0,10000,supports)
		top.append(slab)
		var run := DEPTH*0.5+0.22
		for sign_z in [-1,1]:
			var pos := Vector3(x,height+0.28+run*0.5*tan(TILT),sign_z*run*0.5)
			_part(ROOF,Transform3D(Basis(Vector3.RIGHT,TILT*sign_z),pos),
				Vector3(W*2,0.14,run/cos(TILT)),25.0,5000,[[slab]])
	if village:
		for id in kind.size():
			if kind[id]==BRICK:
				limit[id] = 12000
		for side in [-1,1]:
			_append_cottage(side)
	count = pose.size()


func _append_cottage(side: int) -> void:
	var other = get_script().new(false)
	var offset := pose.size()
	neighbours.append(offset)
	for i in other.count:
		var at: Transform3D = other.pose[i]
		at.origin.x += STREET*side
		var links := []
		for seat in other.seats[i]:
			var ids := []
			for id in seat:
				ids.append(id+offset)
			links.append(ids)
		_part(other.kind[i],at,other.size[i],other.kg[i],other.limit[i],links,other.facade[i])
	for key in other.columns:
		var col := []
		for id in other.columns[key]:
			col.append(id+offset)
		columns[Vector2i(key.x+side*40,key.y)] = col


func _storey() -> void:
	# A transverse internal wall carries the landing and an additional seat
	# under the floor. Leave a passage through its middle.
	var inner := {}
	for x in 16:
		if x in [7,8,9]:
			continue
		var col := []
		for y in ROWS:
			var at := Vector3((x-7.5)*W,(y+0.5)*H,-0.9)
			col.append(_part(BRICK,Transform3D(Basis.IDENTITY,at),Vector3(W,H,T),4,12000,
				[[col.back()]] if y else [],8))
		columns[Vector2i(8,x)] = col
		inner[x] = col.back()
	for i in SPANS:
		var bearings := []
		for face in [0,1]:
			var a: int = cells[Vector3i(face,2*i,ROWS-1)]
			var b: int = cells[Vector3i(face,2*i+1,ROWS-1)]
			bearings.append([a] if a==b else [a,b])
		var short := i==1
		if short:
			bearings[0] = [inner[2],inner[3]]
		elif i==6:
			bearings.append([inner[12],inner[13]])
		var center := Vector3((i-3.5)*2*W,EAVES+0.1,-1.46 if short else 0.0)
		middle.append(_part(DECK,Transform3D(Basis.IDENTITY,center),
			Vector3(W*2,T,1.32 if short else DEPTH),48 if short else 140,15000,bearings))
	# Carry the front wall across the stair opening on a separate sill.
	var sill := _part(BEAM,Transform3D(Basis.IDENTITY,Vector3(-1.6,EAVES+0.1,(DEPTH-T)*0.5)),
		Vector3(W*2,T,T),12,15000,[[cells[Vector3i(0,2,ROWS-1)],cells[Vector3i(0,3,ROWS-1)]]])
	var stair := []
	for i in 12:
		var pos := Vector3(-1.6,(i+1)*PITCH/13-0.06,1.73-i*0.22)
		stair.append(_part(STEP,Transform3D(Basis.IDENTITY,pos),Vector3(0.61,0.12,0.22),
			12,5000,[[stair.back()]] if i else []))
	# Keep IDs in dependency order when copying the upper wall courses.
	var lower := cells
	cells = upper
	var start := pose.size()
	for face in 4:
		_wall(face,16 if face<2 else 12,5 if face<2 else 4,10 if face<2 else 7,4,9)
		# Independent columns must never merge across the floor.
		for x in (16 if face<2 else 12):
			var key := Vector2i(face,x)
			var col: Array = columns[key]
			var split := 0
			while split<col.size() and col[split]<start:
				split += 1
			columns[key] = col.slice(0,split)
			columns[Vector2i(face+10,x)] = col.slice(split)
			var id: int = upper[Vector3i(face,x,0)]
			var strip := floori(x/2.0) if face<2 else (7 if face==2 else 0)
			seats[id] = [[sill if face==0 and strip==1 else middle[strip]]]
	cells = lower
	for i in range(start,pose.size()):
		pose[i] = pose[i].translated(Vector3.UP*PITCH)



func box(dims: Vector3) -> BoxShape3D:
	if not boxes.has(dims):
		var shape := BoxShape3D.new()
		shape.size = dims
		boxes[dims] = shape
	return boxes[dims]


# Ray for picking, or a swept sphere against the oriented part boxes.
# Refine corner contacts by minimising distance to the box on the segment.
func intersect(a: Vector3, b: Vector3, hp: PackedByteArray, radius := 0.0, debris := {}) -> Vector2:
	var first := 2.0
	var hit := -1
	var delta := b-a
	if delta.length_squared()<0.0000001:
		return Vector2(-1,first)
	var lo_bound := a.min(b)-Vector3.ONE*radius
	var hi_bound := a.max(b)+Vector3.ONE*radius
	for i in count:
		if hp[i]==0 and not debris.has(i):
			continue
		var at: Transform3D = pose[i] if hp[i] else debris[i]
		var c := at.origin
		var half := size[i]*0.5
		if hp[i] and kind[i]!=ROOF and (c.x+half.x<lo_bound.x or c.x-half.x>hi_bound.x or
				c.y+half.y<lo_bound.y or c.y-half.y>hi_bound.y or c.z+half.z<lo_bound.z or c.z-half.z>hi_bound.z):
			continue
		var start := at.basis.inverse()*(a-c)
		var d := at.basis.inverse()*delta
		var fraction := 0.0
		if radius == 0:
			var point = AABB(-half,size[i]).intersects_segment(start,start+d)
			if point == null:
				continue
			fraction = (point-start).dot(d)/d.length_squared()
		else:
			var lo := 0.0
			var hi := 1.0
			for j in 15:
				var mid := (hi+lo)*0.5
				var q := start+d*mid
				if d.dot(q-q.clamp(-half,half))>0:
					hi = mid
				else:
					lo = mid
			var p := start+d*hi
			if p.distance_squared_to(p.clamp(-half,half))>radius*radius:
				continue
			lo = 0
			for j in 15:
				var mid := (hi+lo)*0.5
				var q := start+d*mid
				if q.distance_squared_to(q.clamp(-half,half))<=radius*radius:
					hi = mid
				else:
					lo = mid
			fraction = hi
		if fraction < first:
			first = fraction
			hit = i
	return Vector2(hit,first)
