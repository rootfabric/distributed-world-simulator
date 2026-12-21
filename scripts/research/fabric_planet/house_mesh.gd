extends MultiMeshInstance3D
## A single draw batch per building. The blueprint and the geometry of
## debris are shared by the local district and the two-player client.
const Plan = preload("res://scripts/research/fabric_planet/house_plan.gd")
const CLAY := ["94402c","b45231","ad5032","b96540","913d2c","a44c32","a85a43"]
var plan: Plan
var intact := []
var colors := PackedColorArray()
var last_hp := PackedByteArray()
var cut := false


func setup(drawing: Plan) -> void:
	plan = drawing
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	var cube := BoxMesh.new()
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.roughness = 0.91
	cube.material = mat
	multimesh = MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_colors = true
	multimesh.mesh = cube
	multimesh.instance_count = plan.count
	for i in plan.count:
		var color := Color(CLAY[(i*19+floori(i/9.0))%CLAY.size()])
		match plan.kind[i]:
			Plan.STEP: color = Color("965932")
			Plan.BEAM: color = Color("e4b574")
			Plan.DECK: color = Color("ac967a" if i%2 else "bda88f")
			Plan.ROOF: color = Color("284859" if i%2 else "345868")
		colors.append(color)
		intact.append(_shape(plan.pose[i],i))
	restore()


func _shape(at: Transform3D, i: int) -> Transform3D:
	return at.scaled_local(plan.size[i]-Vector3(0.009,0.008,0.009))


func restore() -> void:
	for i in plan.count:
		multimesh.set_instance_transform(i,intact[i])
		multimesh.set_instance_color(i,colors[i])
	last_hp.clear()


func draw(r: Dictionary, hide_roof := false) -> void:
	var change_all := last_hp.is_empty() or cut!=hide_roof
	cut = hide_roof
	var n := 0
	for i in plan.count:
		var strength: int = r.hp[i]
		if strength==0 and i in r.taken:
			multimesh.set_instance_transform(i,Transform3D(Basis.IDENTITY.scaled(Vector3.ZERO),Vector3.ZERO))
		elif strength==0:
			var at := Transform3D(Basis.from_euler(r.poses[n+1]),r.poses[n])
			n += 2
			multimesh.set_instance_transform(i,_shape(at,i))
			multimesh.set_instance_color(i,colors[i].darkened(0.22))
		elif change_all or strength!=last_hp[i]:
			var hidden := hide_roof and plan.kind[i]==Plan.ROOF
			multimesh.set_instance_transform(i,Transform3D(Basis.IDENTITY.scaled(Vector3.ZERO),Vector3.ZERO) if hidden else intact[i])
			multimesh.set_instance_color(i,colors[i].darkened((100-strength)*0.007))
	last_hp = r.hp
