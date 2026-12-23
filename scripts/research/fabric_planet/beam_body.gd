extends StaticBody3D
## One compiled surface and one collider per sample, even after a cut.
const Span = preload("beam_span.gd")
const Patch = preload("sheet_patch.gd")
const R := Span.SIDE*0.5
var span: Span
var patch: Patch
var paint := ShaderMaterial.new()
var ink := StandardMaterial3D.new()
var points := PackedVector3Array()
var normals := PackedVector3Array()
var colors := PackedColorArray()
var indices := PackedInt32Array()
var lines := PackedVector3Array()
var fragments: Array[RigidBody3D] = []


func _init(id: String) -> void:
	span = Span.new(id)
	paint.shader = preload("beam_finish.gdshader")
	paint.set_shader_parameter("stone",span.brittle)
	ink.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	ink.albedo_color = Color("231e19")
	patch = Patch.new(self,Vector2i.ZERO,paint)
	publish()


func _quad(a: Vector3,b: Vector3,c: Vector3,d: Vector3,color: Color) -> void:
	var i := points.size()
	var n := (c-a).cross(b-a).normalized()
	for v in [a,b,c,d]:
		points.append(v)
		normals.append(n)
		colors.append(color)
	indices.append_array(PackedInt32Array([i,i+1,i+2,i,i+2,i+3]))


func _section(i: int) -> PackedVector3Array:
	var x := Span.DX*i
	var y := -span.sag(i)
	var top := y+R-span.dent[i]
	return PackedVector3Array([Vector3(x,top,R),Vector3(x,y-R,R),Vector3(x,y-R,-R),Vector3(x,top,-R)])


func _crack(a: Vector3,b: Vector3,depth: float,seed: int) -> void:
	var p := a.lerp(b,0.5)+Vector3.BACK*0.002
	for j in 5:
		var q := p+Vector3(0.028*sin(4.2*j+seed),-depth/5.0,0)
		lines.append(p)
		lines.append(q)
		p = q


func publish() -> void:
	if not span.dirty:
		return
	span.dirty = false
	points.clear()
	normals.clear()
	colors.clear()
	indices.clear()
	lines.clear()
	var tint := Color(span.settings.tint)
	var broken := tint.lightened(0.3)
	for i in Span.N:
		if not span.live[i]:
			continue
		var a := _section(i)
		var b := _section(i+1)
		var wear := span.wear[i]/(span.profile.tear-span.profile.dent)
		var color := tint.darkened(minf(0.45,wear*0.6))
		if span.brittle:
			color = color.lightened(0.045+0.045*cos(i*4.1))
		for j in 4:
			var k := (j+1)%4
			_quad(a[j],b[j],b[k],a[k],color)
		if i == 0 or not span.live[i-1]:
			_quad(a[0],a[1],a[2],a[3],broken)
		if i == Span.N-1 or not span.live[i+1]:
			_quad(b[3],b[2],b[1],b[0],broken)
		if span.brittle and wear > 0.05 or wear > 0.68:
			_crack(a[0],b[0],(0.32+0.64*wear)*minf(a[0].y-a[1].y,b[0].y-b[1].y),i)
	patch.publish(points,normals,colors,indices)
	patch.publish_lines(lines,ink)
	for gap in span.scraps:
		_drop(gap.x,gap.y)
	span.scraps.clear()


func _drop(first: int, end: int) -> void:
	var piece := RigidBody3D.new()
	piece.mass = span.kg*(end-first)
	piece.position = Vector3((first+end)*Span.DX*0.5,0,0)
	var vertices := PackedVector3Array()
	for i in range(first,end+1):
		for point in _section(i):
			vertices.append(point-piece.position)
	var hull := ConvexPolygonShape3D.new()
	hull.points = vertices
	var shape := CollisionShape3D.new()
	shape.shape = hull
	piece.add_child(shape)
	var mesh := MeshInstance3D.new()
	mesh.mesh = _piece_mesh(vertices)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(span.settings.tint).darkened(0.22)
	mesh.material_override = mat
	piece.add_child(mesh)
	piece.collision_layer = collision_layer
	piece.collision_mask = collision_layer
	piece.add_collision_exception_with(self)
	add_child(piece)
	piece.linear_velocity = Vector3(0.1,-1.4,0.3)
	piece.angular_velocity = Vector3(0.4,0.1,1.8)
	fragments.append(piece)


static func _piece_mesh(vertices: PackedVector3Array) -> ArrayMesh:
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	tool.set_smooth_group(-1)
	for i in range(0,vertices.size()-4,4):
		for j in 4:
			var a := i+j
			var b := i+(j+1)%4
			for k in [a,a+4,b+4,a,b+4,b]:
				tool.add_vertex(vertices[k])
	var n := vertices.size()
	for k in [0,1,2,0,2,3,n-1,n-2,n-3,n-1,n-3,n-4]:
		tool.add_vertex(vertices[k])
	tool.generate_normals()
	return tool.commit()
