extends Node3D
## Visual quarry scenery. Only the level apron bears rock fragments.
var rng := RandomNumberGenerator.new()
var art := SurfaceTool.new()


func _face(a: Vector3,b: Vector3,c: Vector3,paint: Color) -> void:
	for point in [a,c,b]:
		art.set_normal((b-a).cross(c-a).normalized())
		art.set_color(paint)
		art.add_vertex(point)


func _stone(position_: Vector3, size: Vector3, paint: Color) -> void:
	var count := 7
	var angle := rng.randf_range(0,6.28)
	var base := []
	var top := []
	for j in count:
		var a := angle+j*TAU/count
		var radial := Vector3(cos(a),0,sin(a))*rng.randf_range(0.8,1.14)
		base.append(position_+size*(radial-Vector3.UP*0.25))
		top.append(position_+size*(radial*rng.randf_range(0.58,0.87)+Vector3.UP*rng.randf_range(0.6,0.92)))
	for j in count:
		var k := (j+1)%count
		_face(base[j],top[j],top[k],paint.darkened(rng.randf_range(0,0.20)))
		_face(base[j],top[k],base[k],paint)
		_face(top[j],position_+Vector3.UP*size.y,top[k],paint.lightened(0.06))


func _ready() -> void:
	rng.seed = 1318
	var ground := StaticBody3D.new()
	var col := CollisionShape3D.new()
	col.shape = BoxShape3D.new()
	col.shape.size = Vector3(120,1,120)
	ground.add_child(col)
	ground.position.y = -0.5
	add_child(ground)
	var soil := MeshInstance3D.new()
	soil.mesh = PlaneMesh.new()
	soil.mesh.size = Vector2(120,120)
	var mat := ShaderMaterial.new()
	mat.shader = preload("rock_soil.gdshader")
	soil.material_override = mat
	add_child(soil)
	art.begin(Mesh.PRIMITIVE_TRIANGLES)
	for j in 135:
		var a := j*2.4
		var dir := Vector3(cos(a),0,sin(a))
		var height := rng.randf_range(0.4,3.05)+sin(3.0*a)*1.1
		var paint := Color("706156").lerp(Color("45505d"),rng.randf())
		_stone(dir*rng.randf_range(9,19),Vector3(2.5,maxf(0.5,height),2.3),paint)
		_stone(dir*rng.randf_range(24,39),Vector3(5,5+height*2.2,4),Color("495466"))
	for j in 570:
		var a := rng.randf_range(0,TAU)
		var r := rng.randf_range(1.29,8.1)
		var sz := rng.randf_range(0.012,0.061)*clampf(r*0.61,0.7,3.8)
		var tone := Color("67594b").lerp(Color("c9b79e"),rng.randf())
		_stone(Vector3(cos(a),0,sin(a))*r,Vector3(sz,sz*0.52,sz*0.82),tone)
	for j in 185:
		var a := rng.randf_range(0,TAU)
		var r := rng.randf_range(2.35,8.7)
		var pos := Vector3(cos(a),0,sin(a))*r
		for i in 25:
			var axis := Vector3(cos(i*2.4),0,sin(i*2.4))
			var root := pos+axis*rng.randf_range(0,0.19)
			var tip := root+Vector3.UP*rng.randf_range(0.08,0.32)+axis*0.10
			_face(root,root+axis.cross(Vector3.UP)*0.018,tip,Color("807738").lerp(Color("c7aa5e"),rng.randf()))
	var scene := MeshInstance3D.new()
	scene.mesh = art.commit()
	var paint := StandardMaterial3D.new()
	paint.vertex_color_use_as_albedo = true
	paint.vertex_color_is_srgb = true
	paint.cull_mode = BaseMaterial3D.CULL_DISABLED
	paint.roughness = 1.0
	scene.material_override = paint
	add_child(scene)
