extends RefCounted
## 3 x 3 x 3 material samples, X fastest. Rest coordinates stay in part space.
const N := 27
const MaterialSpec = preload("crash_material.gd")
const RIM_SCALE := Vector3(0.70,0.70,1.12)
const TYRE_FOLLOW := 0.22
var material: MaterialSpec
var calibrated := false
var tyre := {}
var carrier := Vector3.ZERO
var rim_set := PackedVector3Array()
var rim_depth := 0.0
var local_depth := 0.0
var peak_compression := 0.0
var rest := PackedVector3Array()
var offsets := PackedVector3Array()
var dents := PackedVector3Array()
var rim := PackedVector3Array()
var shift := Vector3.ZERO
var surface: Shape3D
var active_surface: Shape3D
var compression := Vector3.ZERO
var compression_steps := 0
var size: Vector3
var center: Vector3
var spring := Vector3.ZERO
var rate := Vector3.ZERO
var changed := false
var depth := 0.0
var severity := 0


func _init(p: Dictionary, original: Shape3D, materials := false, tyre_mode := MaterialSpec.Tyre.STANDARD) -> void:
	calibrated = materials
	material = MaterialSpec.profile(p.material if materials else MaterialSpec.Kind.UNIFORM)
	if materials and p.style=="wheel":
		tyre = MaterialSpec.tyre(tyre_mode)
		rim_set.resize(N)
	size = p.size
	center = p.at
	for z in [-1,0,1]:
		for y in [-1,0,1]:
			for x in [-1,0,1]:
				rest.append(Vector3(x,y,z)*size*0.5)
	offsets.resize(N)
	dents.resize(N)
	if original is ConvexPolygonShape3D:
		rim = original.points
	surface = original
	active_surface = original


func _layer(i: int, t: Vector3) -> Vector3:
	return offsets[i].lerp(offsets[i+1],t.x).lerp(offsets[i+3].lerp(offsets[i+4],t.x),t.y)


func displacement(point: Vector3) -> Vector3:
	var u := (point*2.0/size+Vector3.ONE).clamp(Vector3.ZERO,Vector3.ONE*2)
	var cell := u.floor().min(Vector3.ONE)
	var i := int(cell.x+3*cell.y+9*cell.z)
	var t := u-cell
	return _layer(i,t).lerp(_layer(i+9,t),t.z)


func _push(i: int, delta: Vector3) -> void:
	if delta.length_squared()<0.00000025:
		return
	offsets[i] += delta
	depth = maxf(depth,offsets[i].length())
	changed = true


func stroke(normal: Vector3) -> float:
	# Tread has more travel than the sidewall. Keep the wheel hub fixed.
	var clearance := lerpf(size.x*0.15,size.z*0.13,absf(normal.z))
	return clearance*tyre.stroke


func transmitted(specific: float, normal: Vector3) -> float:
	if tyre.is_empty():
		return specific
	var reserve := 16.0*pow(stroke(normal)/(size.x*0.15*0.76),2)
	return maxf(0.0,specific-reserve*tyre.get("reserve",1.0))


func rim_offsets() -> PackedVector3Array:
	var grid := rim_set.duplicate()
	for i in grid.size():
		grid[i] += carrier
	return grid


func indent(point: Vector3, normal: Vector3, fraction: float) -> void:
	# Limit local shortening to retain a material layer behind the dent.
	var wheel := not tyre.is_empty()
	var extent := size*RIM_SCALE if wheel else size
	var thickness := extent.dot(normal.abs())
	# For oblique hits the projected bounding-box width can be much
	# larger than the material path along the normal, especially for roofs.
	if calibrated:
		for axis in 3:
			if absf(normal[axis])>0.0001:
				thickness = minf(thickness,extent[axis]/absf(normal[axis]))
	var radius := maxf(0.09,extent.length()*0.46)
	var travel := minf(thickness*0.39,radius*0.49)*material.crush
	if wheel:
		point += normal*(size-extent).dot(normal.abs())*0.5
	for i in N:
		var r := center+rest[i]+offsets[i]-point
		if wheel:
			r = center+carrier+rest[i]*RIM_SCALE+rim_set[i]-point
		var radial := r.slide(normal).length()/radius
		var face := clampf(1.0-r.dot(normal)/thickness,0,1)
		var prior := rim_set[i] if wheel else dents[i]
		var room := maxf(0,travel-maxf(0,prior.dot(normal)))
		var push := normal*room*fraction*face*(0.08+0.92*exp(-2.7*radial*radial))
		if wheel:
			if push.length_squared()<0.00000025:
				continue
			rim_set[i] += push
			rim_depth = maxf(rim_depth,rim_set[i].length())
			push *= TYRE_FOLLOW
			changed = true
		if not wheel and push.length_squared()<0.00000025:
			continue
		dents[i] += push
		local_depth = maxf(local_depth,dents[i].length())
		_push(i,push)


func bend(point: Vector3, normal: Vector3, radius: float, amount: float) -> void:
	# A wheel follows its mount as a unit. Bending the chassis must not
	# plastically flatten an untouched tyre on the opposite side.
	if tyre:
		var distance := (center+carrier-point).length()/radius
		var move := normal*amount*pow(maxf(0.0,1.0-distance*distance),2)
		if move.length_squared()>=0.00000025:
			carrier += move
			for i in N:
				_push(i,move)
		return
	for i in N:
		var d := (center+rest[i]+offsets[i]-point).length()/radius
		var weight := pow(maxf(0.0,1.0-d*d),2)
		var room := maxf(0.0,radius*0.17-offsets[i].length())
		_push(i,normal*minf(room,amount*weight))


func rebuild() -> void:
	var pts := PackedVector3Array()
	if rim.is_empty():
		for i in N:
			pts.append(rest[i]+offsets[i])
	else:
		for v in rim:
			pts.append(v+displacement(v))
	# A convex combination stays inside even after an asymmetric dent.
	shift = Vector3.ZERO
	for p in pts:
		shift += p
	shift /= pts.size()
	for i in pts.size():
		pts[i] -= shift
	var convex := ConvexPolygonShape3D.new()
	convex.margin = 0.002
	convex.points = pts
	surface = convex
	active_surface = convex
	compression = Vector3.ZERO
	changed = false


func compress(normal: Vector3, speed: float) -> void:
	var limit := 0.04
	var amplitude := minf(speed*material.compliance,minf(size.dot(normal.abs())*material.compression_limit,limit))
	if tyre:
		limit = stroke(normal)
		amplitude = minf(speed*tyre.compliance,limit)
	spring = (spring+normal*amplitude).limit_length(limit)
	peak_compression = maxf(peak_compression,spring.length())
	rate = Vector3.ZERO


func relax(dt: float) -> bool:
	# Exact critically damped spring integrated at the fixed simulation step.
	var w: float = tyre.recovery if tyre else material.recovery
	var c := rate+spring*w
	var decay := exp(-w*dt)
	spring = (spring+c*dt)*decay
	rate = (rate-c*(w*dt))*decay
	if spring.length()<0.00012:
		spring = Vector3.ZERO
		rate = Vector3.ZERO
		return false
	return true


func update_compression() -> bool:
	# Preserve the permanent collider. Refit only in 3 mm increments,
	# while the joint itself continues to return smoothly.
	if spring==compression or (spring!=Vector3.ZERO and spring.distance_to(compression)<0.003):
		return false
	compression = spring
	if compression==Vector3.ZERO:
		active_surface = surface
		return true
	var axis := compression.normalized()
	var thickness := size.dot(axis.abs())
	var pts: PackedVector3Array
	if surface is ConvexPolygonShape3D:
		pts = surface.points
	else:
		for i in [0,2,6,8,18,20,24,26]:
			pts.append(rest[i])
	for i in pts.size():
		pts[i] -= compression*(pts[i].dot(axis)/thickness)
	var temp := ConvexPolygonShape3D.new()
	temp.margin = 0.002
	temp.points = pts
	active_surface = temp
	compression_steps += 1
	return true
