extends StaticBody3D
## Fixed rim, material coordinates in XY, permanent deflection along -Z.
const Spec = preload("crash_material.gd")
const NX := 56
const NY := 48
const P := 0.05
const THICKNESS := 0.006
const W := NX*P
const H := NY*P
const STRIDE := NX+1
const N := STRIDE*(NY+1)
const FINISH = preload("sheet_finish.gdshader")
var profile: Spec
var steel: bool
var density: float
var work := PackedFloat64Array()
var depth := PackedFloat64Array()
var torn := PackedByteArray()
var faces := PackedVector3Array()
var model := MeshInstance3D.new()
var collider := CollisionShape3D.new()
var paint := ShaderMaterial.new()
var hits := 0
var bakes := 0
var lost := 0
var peak := 0.0
var last := "Целый"


func _init(hard: bool) -> void:
	steel = hard
	# Gameplay profiles, J/kg of the affected patch, not engineering grades.
	profile = Spec.new("Сталь",10,43,195,0,0,0.34,0.85) if hard else Spec.new("Железо",4,21,100,0,0,0.40,1.0)
	density = 7850.0 if hard else 7870.0
	work.resize(N)
	depth.resize(N)
	torn.resize(NX*NY)
	add_child(model)
	add_child(collider)
	paint.shader = FINISH
	paint.set_shader_parameter("steel",steel)
	model.material_override = paint
	_compile()
	bakes = 0


func mass() -> float:
	return (NX*NY-lost)*P*P*THICKNESS*density


func _supported() -> void:
	# Remove islands disconnected from the clamped perimeter after a tear.
	var seen := PackedByteArray()
	seen.resize(NX*NY)
	var stack: Array[int] = [0]
	seen[0] = 1
	while stack:
		var i: int = stack.pop_back()
		for j in [i-1,i+1,i-NX,i+NX]:
			if j<0 or j>=NX*NY or seen[j] or torn[j]:
				continue
			if abs(i%NX-j%NX)>1:
				continue
			seen[j] = 1
			stack.append(j)
	for i in seen.size():
		if not seen[i] and not torn[i]:
			torn[i] = 1
			lost += 1


func strike(at: Vector2,energy: float,compact: bool) -> void:
	hits += 1
	var radius := 0.21 if compact else clampf(0.40+0.0028*sqrt(energy),0.40,0.68)
	var specific := energy/(PI*radius*radius*density*THICKNESS)
	if specific<=profile.dent:
		last = "Упругий отклик"
		return
	var before := lost
	var severity := 0.0
	# Stable variation by impact site and grade, independent of shot order.
	var phase := 4.0*sin(at.x*9+at.y*3+int(steel))
	var lobes := 5+int(steel)+int(compact)
	var r := Vector2.ONE*radius
	var lo := Vector2i(((at-r)/P).floor()).max(Vector2i.ONE)
	var hi := Vector2i(((at+r)/P).ceil()).min(Vector2i(NX-1,NY-1))
	for y in range(lo.y,hi.y+1):
		for x in range(lo.x,hi.x+1):
			var delta := Vector2(x,y)*P-at
			var angle := delta.angle()
			var petal := 0.5+0.5*cos(lobes*angle+phase+0.8*sin(3.0*angle))
			var d := delta.length()/radius
			if specific>profile.tear:
				d *= 1.0+(0.38 if compact else 0.19)*petal
			if d>=1.0:
				continue
			var i := y*STRIDE+x
			var weight := (1.0-d*d)**2
			if compact:
				weight *= weight
			var local := specific*weight-profile.dent
			if local<=0:
				continue
			work[i] += local
			severity = maxf(severity,work[i])
			var yield_ratio := work[i]/(profile.bend-profile.dent)
			var bend := 0.104*profile.flex*pow(yield_ratio,0.58)
			var limit := profile.crush*(0.50 if compact else 1.0)
			# A folded lip near fracture. Radial variation keeps attached petals.
			var fold := smoothstep(0.50,1.2,work[i]/profile.tear)*petal*0.095
			depth[i] = maxf(depth[i],minf(limit,bend)+fold)
	if severity==0:
		last = "Упругий отклик"
		return
	for y in range(lo.y,mini(NY-1,hi.y+1)):
		for x in range(lo.x,mini(NX-1,hi.x+1)):
			var id := y*NX+x
			if torn[id]:
				continue
			var i := y*STRIDE+x
			var strain := (work[i]+work[i+1]+work[i+STRIDE]+work[i+STRIDE+1])*0.25
			var delta := (Vector2(x,y)+Vector2.ONE*0.5)*P-at
			var strength := 1.0+0.32*cos(lobes*delta.angle()+phase)+0.08*sin(id*1.7)
			if strain>profile.tear*strength:
				torn[id] = 1
				lost += 1
	if lost>before:
		_supported()
		last = "Разрыв"
	else:
		last = "Изгиб" if severity>=profile.bend-profile.dent else "Вмятина"
	_compile()


func _compile() -> void:
	var points := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	points.resize(N)
	normals.resize(N)
	colors.resize(N)
	peak = 0.0
	for i in N:
		var x := i%STRIDE
		var y := i/STRIDE
		points[i] = Vector3(x*P,y*P,-depth[i])
		# Inset sharp corners at the tear only. The collider and mesh
		# share these edge vertices, including the exposed metal lip.
		var edge := 0.0
		if lost and x>0 and x<NX and y>0 and y<NY:
			var j := x+y*NX
			var a := torn[j-NX-1]
			var b := torn[j-NX]
			var c := torn[j-1]
			var d := torn[j]
			if a+b+c+d in [1,2,3]:
				edge = 1.0
				var direction := 1.0 if a+b+c+d==1 else -1.0
				points[i] += Vector3(b+d-a-c,c+d-a-b,0)*P*0.22*direction
		var dx := depth[i+int(x<NX)]-depth[i-int(x>0)]
		var dy := depth[i+STRIDE*int(y<NY)]-depth[i-STRIDE*int(y>0)]
		normals[i] = Vector3(dx,dy,2*P).normalized()
		colors[i] = Color(minf(work[i]/profile.tear,1.0),depth[i],edge)
	var indices := PackedInt32Array()
	for id in torn.size():
		if torn[id]:
			continue
		var i := id+id/NX
		indices.append_array(PackedInt32Array([i,i+STRIDE,i+1,i+1,i+STRIDE,i+STRIDE+1]))
	faces.resize(indices.size())
	for n in indices.size():
		faces[n] = points[indices[n]]
		peak = maxf(peak,depth[indices[n]])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = points
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
	model.mesh = mesh
	var shape := ConcavePolygonShape3D.new()
	shape.backface_collision = true
	shape.set_faces(faces)
	collider.shape = shape
	bakes += 1


func contact(origin: Vector3,ray: Vector3,reach: float) -> Vector3:
	var box := AABB(Vector3(0,0,-peak-0.0001),Vector3(W,H,peak+0.0002))
	if is_finite(reach) and box.intersects_segment(origin,origin+ray*reach)==null:
		return Vector3.INF
	if box.intersects_ray(origin,ray)==null:
		return Vector3.INF
	var nearest := Vector3.INF
	var best := (reach+0.000001)**2
	for i in range(0,faces.size(),3):
		var p = Geometry3D.ray_intersects_triangle(origin,ray,faces[i],faces[i+1],faces[i+2])
		if p!=null and origin.distance_squared_to(p)<best:
			best = origin.distance_squared_to(p)
			nearest = p
	return nearest
