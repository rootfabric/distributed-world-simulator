extends RefCounted
## Piecewise transverse shear in the local rest frame. The longitudinal
## coordinate is invariant, so the inverse and each slice volume are exact.
const Imprint = preload("rubble_imprint.gd")
const Cut = preload("building_cut.gd")
const Target = preload("mono_target.gd")
const SPANS := 8
const FACES := [[0,2,6,4],[1,5,7,3],[0,4,5,1],[2,3,7,6],[0,1,3,2],[4,6,7,5]]
var imprint: Imprint
var origin := Vector3.ZERO
var retained := 1.0
var axis: int
var stations := PackedFloat64Array()
var shifts := PackedVector3Array()
var work := PackedFloat64Array()
var tear_limit: float
var mesh: ArrayMesh
var trace := TriangleMesh.new()
var hulls: Array[ConvexPolygonShape3D] = []


func _init(box: AABB) -> void:
	axis = box.size.max_axis_index()
	for i in SPANS+1:
		stations.append(box.position[axis]+box.size[axis]*i/SPANS)
	shifts.resize(SPANS+1)
	work.resize(SPANS+1)


func _span(x: float) -> int:
	return clampi(stations.bsearch(x)-1,0,SPANS-1)


func offset(p: Vector3) -> Vector3:
	var delta := _fold(p)
	if imprint!=null:
		delta.z += imprint.shift(p+origin)
	return delta


func rest_point(p: Vector3) -> Vector3:
	p -= _fold(p)
	if imprint!=null:
		p.z -= imprint.shift(p+origin)
	return p


func _fold(p: Vector3) -> Vector3:
	var x := p[axis]
	var i := _span(x)
	return shifts[i].lerp(shifts[i+1],clampf(inverse_lerp(stations[i],stations[i+1],x),0,1))


func copy_fold(source) -> void:
	tear_limit = source.tear_limit
	imprint = source.imprint
	origin = source.origin
	retained = source.retained
	axis = source.axis
	stations = source.stations.duplicate()
	shifts = source.shifts.duplicate()
	work = source.work.duplicate()


# Keep every original corner in the child and fill the longest gaps.
# Even after repeated cuts a short child has enough stations to bend.
func _inherit(source,box: AABB,centroid: Vector3) -> void:
	axis = source.axis
	stations = PackedFloat64Array([box.position[axis]])
	for x in source.stations:
		var local_x: float = x-centroid[axis]
		if local_x>box.position[axis]+0.00001 and local_x<box.end[axis]-0.00001:
			stations.append(local_x)
	stations.append(box.end[axis])
	while stations.size()<SPANS+1:
		var k := 0
		for i in stations.size()-1:
			if stations[i+1]-stations[i]>stations[k+1]-stations[k]:
				k = i
		stations.insert(k+1,(stations[k]+stations[k+1])*0.5)
	for i in stations.size():
		var point := centroid
		point[axis] += stations[i]
		shifts[i] = source._fold(point)
		var j: int = source._span(point[axis])
		var u := inverse_lerp(source.stations[j],source.stations[j+1],point[axis])
		var inherited := lerpf(source.work[j],source.work[j+1],clampf(u,0,1))
		work[i] = minf(inherited,source.tear_limit)*0.25


func bend(box: AABB,point: Vector3,dir: Vector3,specific: float,profile: Dictionary) -> bool:
	var load_j := maxf(0,specific-profile.dent)
	var limit: float = profile.tear-profile.dent
	tear_limit = limit
	var travel: float = profile.flex*profile.travel_mm*0.001
	var radius := box.size[axis]*0.46
	dir[axis] = 0
	var thin := box.size.min_axis_index()
	if thin==axis:
		thin = (axis+1)%3
	if absf(dir[thin])>0.2:
		# A broad face yields mainly along its normal.
		dir = Basis.IDENTITY[thin]*signf(dir[thin])
	elif dir.length_squared()<0.0001:
		dir[thin] = 1
	var torn := false
	for i in shifts.size():
		var weight := 1.0-smoothstep(0.0,radius,absf(stations[i]-point[axis]))
		var extra := weight*load_j
		work[i] += extra
		torn = torn or work[i]>=limit
		var amount := weight*minf(load_j/limit,1.0)
		if work[i]<profile.bend-profile.dent:
			amount *= 0.25
		shifts[i] = (shifts[i]+dir.normalized()*amount*travel).limit_length(travel)
	if imprint!=null:
		var k := _span(point[axis])
		var u := clampf(inverse_lerp(stations[k],stations[k+1],point[axis]),0,1)
		torn = torn or lerpf(work[k],work[k+1],u)+retained*imprint.prior(point+origin)>=limit
	return torn


# Compile only after a hit. Both children inherit the exact same fold at
# the tear. The new free edges release part of the stored plastic work.
func compile_piece(parts: Array,centroid: Vector3,tint: Color,torn: bool):
	var result = get_script().new(Cut.bounds(parts))
	if torn:
		result._inherit(self,Cut.bounds(parts),centroid)
		result.imprint = imprint
		result.retained = retained*0.25
	else:
		result.copy_fold(self)
		for i in stations.size():
			result.stations[i] -= centroid[axis]
	result.origin = origin+centroid
	var pts := PackedVector3Array()
	for box: AABB in parts:
		var low := box.position[axis]
		for i in range(1,SPANS+1):
			var high: float = box.end[axis] if i==SPANS else minf(box.end[axis],result.stations[i])
			if high>=box.end[axis]-0.000001:
				high = box.end[axis]
			if high>low+0.000001:
				var slice := box
				slice.position[axis] = low
				slice.size[axis] = high-low
				result._patch(slice,pts)
				low = high
			if low>=box.end[axis]:
				break
	result.mesh = Target._mesh(pts,tint)
	result.trace.create_from_faces(pts)
	return result


func _patch(box: AABB,pts: PackedVector3Array) -> void:
	if imprint==null or not imprint.region.intersects(Rect2(
			Vector2(box.position.x+origin.x,box.position.y+origin.y),Vector2(box.size.x,box.size.y))):
		_slice(box,pts)
		return
	var xs := imprint.cuts(box,origin,0)
	var ys := imprint.cuts(box,origin,1)
	for i in xs.size()-1:
		for j in ys.size()-1:
			var patch := AABB(Vector3(xs[i],ys[j],box.position.z),
				Vector3(xs[i+1]-xs[i],ys[j+1]-ys[j],box.size.z))
			_slice(patch,pts)


func _slice(box: AABB,pts: PackedVector3Array) -> void:
	var corners := PackedVector3Array()
	var lo := _fold(box.position)
	var hi := _fold(box.end)
	for i in 8:
		var p := box.position+box.size*Vector3(i&1,(i>>1)&1,(i>>2)&1)
		if imprint!=null:
			p.z += imprint.shift(p+origin)
		corners.append(p+(hi if i&(1<<axis) else lo))
	for face in FACES:
		for j in [0,1,2,0,2,3]:
			pts.append(corners[face[j]])
	var hull := ConvexPolygonShape3D.new()
	hull.margin = 0.001
	hull.points = corners
	hulls.append(hull)


func attach(body: PhysicsBody3D) -> void:
	var visible := MeshInstance3D.new()
	visible.mesh = mesh
	body.add_child(visible)
	for hull in hulls:
		var collider := CollisionShape3D.new()
		collider.shape = hull
		body.add_child(collider)
