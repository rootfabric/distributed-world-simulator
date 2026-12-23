extends RefCounted
const Paint = preload("ev_skin.gd")
const WIDTH := 1.64
const PINS := [Vector3(0,1.005,0.129),Vector3(0,0.43,0.129),Vector3(WIDTH,0.99,0.129)]
const WINDOW := [Vector3(0.045,1.141,0),Vector3(0.555,1.655,0),Vector3(1.49,1.655,0),
	Vector3(1.595,1.57,0),Vector3(1.595,1.176,0)]
const RIB_Y := 0.69
const RIB_KG := 5.5
const GLASS_KG := 4.8
const FRAME_KG := 8.5
const METAL := "334657"
const EDGE := "202e39"
const PIN := "5ee5cc"
const LOCK := "ffbe43"
var pins := PINS
var window := WINDOW
var body: Node3D
var glass: MeshInstance3D
var glass_col: CollisionShape3D
var beam := []
var bars := []
var mounts := []
var handle: MeshInstance3D


func _block(at: Vector3,size: Vector3,hex: String,kind: String) -> Dictionary:
	var col := CollisionShape3D.new()
	col.shape = BoxShape3D.new()
	col.shape.size = size
	col.position = at
	body.add_child(col)
	var model := Paint.box(body,at,size,hex)
	var part := {"col":col,"model":model,"kind":kind,"size":size}
	bars.append(part)
	return part


func bonded_trim(node: MeshInstance3D) -> void:
	var col := CollisionShape3D.new()
	var bounds := node.get_aabb()
	col.shape = BoxShape3D.new()
	col.shape.size = bounds.size
	col.position = node.transform*bounds.get_center()
	body.add_child(col)
	bars.append({"col":col,"model":node,"kind":"frame","size":bounds.size})


func _rail(a: Vector3,b: Vector3,height: float,depth: float,hex: String) -> void:
	var d := b-a
	var part := _block((a+b)/2,Vector3(d.length()+0.016,height,depth),hex,"frame")
	part.col.rotation.z = atan2(d.y,d.x)
	part.model.rotation.z = part.col.rotation.z


func _init(parent: Node3D,reverse_window := false,outline := []) -> void:
	body = parent
	if outline:
		window = outline
		pins = PINS.duplicate()
		for i in pins.size():
			pins[i].z = 0.06
	elif reverse_window:
		window = []
		for i in range(WINDOW.size()-1,-1,-1):
			var p: Vector3 = WINDOW[i]
			window.append(Vector3(WIDTH-p.x,p.y,0))
	for x in [0.03,WIDTH-0.03]:
		_block(Vector3(x,0.70,0),Vector3(0.054,0.89,0.16),METAL,"frame")
	_block(Vector3(WIDTH/2,0.269,0),Vector3(1.61,0.05,0.18),EDGE,"frame")
	_rail(window[0] if outline else Vector3(0.025,1.128,0),window[-1] if outline else Vector3(WIDTH-0.025,1.163,0),0.052,0.089 if outline else 0.183,EDGE)
	for i in window.size()-1:
		_rail(window[i],window[i+1],0.051,0.075,METAL)
		var a: Vector3 = window[i]
		var b: Vector3 = window[i+1]
		var trim := Paint.box(body,(a+b)*0.5+Vector3.BACK*0.04,Vector3(a.distance_to(b),0.012,0.009),"aabfc7")
		trim.rotation.z = atan2(b.y-a.y,b.x-a.x)
	_window()
	for i in 8:
		beam.append(_block(Vector3.ZERO,Vector3(0.2,0.105,0.054),"efae45","beam"))
	bend(0)
	for i in pins.size():
		var latch := i==2
		var pin: Vector3 = pins[i]
		var part := _block(pin,Vector3(0.12,0.116,0.092),EDGE if outline else (LOCK if latch else PIN),"lock" if latch else "hinge")
		part["index"] = i
		var plate: MeshInstance3D = part.model
		Paint.box(plate,Vector3(0,0,-0.074),Vector3(0.057,0.11,0.07),METAL)
		for y in [-0.032,0.032]:
			Paint.box(plate,Vector3(0,y,0.049),Vector3(0.074,0.009,0.006),EDGE)
		mounts.append(part)
	handle = Paint.box(mounts[2].model,Vector3(-0.181,0,0.116 if outline else 0.012),Vector3(0.25,0.041,0.055),EDGE)
	Paint.box(handle,Vector3(0,0.01,0.03),Vector3(0.223,0.012,0.006),"bbd6dc")


func _window() -> void:
	var vertices := PackedVector3Array()
	for i in range(1,window.size()-1):
		vertices.append_array(PackedVector3Array([window[0],window[i],window[i+1]]))
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	var normals := PackedVector3Array()
	normals.resize(vertices.size())
	normals.fill(Vector3.BACK)
	arrays[Mesh.ARRAY_NORMAL] = normals
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
	glass = Paint.mesh(body,mesh,Vector3.ZERO,"528ba6")
	var mat: StandardMaterial3D = glass.material_override
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color.a = 0.69
	glass_col = CollisionShape3D.new()
	glass_col.shape = ConcavePolygonShape3D.new()
	glass_col.shape.backface_collision = true
	glass_col.shape.set_faces(vertices)
	body.add_child(glass_col)


func crack(point: Vector3) -> void:
	var start := Vector2(point.x,point.y)
	for j in 11:
		var dir := Vector2.RIGHT.rotated(j*TAU/11+0.14)
		var length := 0.27+0.13*sin(j*3.8)
		for i in window.size():
			var a: Vector3 = window[i]
			var b: Vector3 = window[i-1]
			var edge = Geometry2D.segment_intersects_segment(start,start+dir*length,Vector2(a.x,a.y),Vector2(b.x,b.y))
			if edge!=null:
				length = start.distance_to(edge)
		if length<0.004:
			continue
		var line := Paint.box(glass,point+Vector3(dir.x,dir.y,0)*length*0.5,Vector3(length,0.003,0.011),"d9ffff",0.6)
		line.rotation.z = dir.angle()


func _axis(t: float,depth: float) -> Vector3:
	return Vector3(0.03+t*1.58,RIB_Y,0.012+depth*sin(PI*t))


func bend(depth: float) -> void:
	for i in beam.size():
		var a := _axis(i/8.0,depth)
		var b := _axis((i+1)/8.0,depth)
		var part: Dictionary = beam[i]
		var basis := Basis(Vector3.UP,atan2(a.z-b.z,b.x-a.x))
		part.col.transform = Transform3D(basis,(a+b)*0.5)
		part.model.transform = part.col.transform
		part.model.material_override.albedo_color = Color("efae45").lerp(Color("fa542c"),clampf(absf(depth)/0.085,0,1))


func remove(part: Dictionary) -> void:
	part.col.disabled = true
	part.model.visible = false


func pass_through(origin: Vector3,dir: Vector3,limit: float,only_beam := false) -> Dictionary:
	var result := {}
	var best := limit
	for part in bars:
		if part.col.get_parent()!=body or part.col.disabled or (only_beam and part.kind!="beam"):
			continue
		var inv: Transform3D = part.col.transform.affine_inverse()
		var p = AABB(-part.size/2,part.size).intersects_ray(inv*origin,inv.basis*dir)
		if p==null:
			continue
		var at: Vector3 = part.col.transform*p
		var d := origin.distance_to(at)
		if d<best:
			best = d
			result = {"part":part.kind,"point":at,"distance":d,"index":part.get("index",-1)}
	if glass.visible and not only_beam:
		for i in range(1,window.size()-1):
			var p = Geometry3D.ray_intersects_triangle(origin,dir,window[0],window[i],window[i+1])
			if p!=null and origin.distance_to(p)<best:
				best = origin.distance_to(p)
				result = {"part":"glass","point":p,"distance":best}
	return result
