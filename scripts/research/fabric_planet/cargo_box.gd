extends Node3D
const Model = preload("cargo_model.gd")
const Geo = preload("lamp_body.gd")
const PALETTE := ["56dfbd","ffba58","aca0ff"]
var model: Model
var body := RigidBody3D.new()
var shape := BoxShape3D.new()
var shell := Node3D.new()
var lid: Node3D
var contents: MultiMeshInstance3D
var marker: MeshInstance3D
var render_shell := true
var opened := false
var tilted := false


func setup(policy: int, count: int, serial: int) -> void:
	model = Model.new(policy,count,serial)
	body.freeze = true
	body.center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	var collision := CollisionShape3D.new()
	collision.shape = shape
	body.add_child(collision)
	body.add_child(shell)
	add_child(body)
	apply()


func apply() -> void:
	var d := model.data
	if shape.size != d.extent or (render_shell and not lid):
		shape.size = d.extent
		if render_shell:
			_build(d.extent)
	body.mass = d.kg
	body.center_of_mass = d.center
	body.inertia = d.inertia
	set_tilt(tilted)
	if render_shell:
		marker.position = Vector3(d.center.x,d.center.y,d.extent.z*0.5+0.054)
		display(opened)


func _build(size: Vector3) -> void:
	for child in shell.get_children():
		child.free()
	var r := size*0.5
	var hue: String = PALETTE[model.mode]
	Geo.block(shell,Vector3(0,-r.y,0),Vector3(size.x,0.018,size.z),"56392e")
	for side in [-1,1]:
		Geo.block(shell,Vector3(r.x*side,0,0),Vector3(0.014,size.y,size.z),"915738")
		for j in 4:
			var y := size.y*((j+0.5)*0.25-0.5)
			Geo.block(shell,Vector3(0,y,r.z*side),Vector3(size.x,size.y/4-0.003,0.01),
				"af6841" if j%2 else "cb8251")
		Geo.block(shell,Vector3(0,0,r.z*side),Vector3(size.x-0.01,size.y,0.004),"533425")
		for x in [-1,1]:
			var p := Vector3(x*(r.x-0.06),0,r.z*side)
			Geo.block(shell,p,Vector3(0.065,size.y,0.025),"253746")
			for y in [-1,1]:
				Geo.block(shell,p+Vector3(0,y*(r.y-0.042),side*0.014),Vector3(0.02,0.02,0.009),"bac6c5")
	Geo.block(shell,Vector3(0,-r.y+0.02,0),Vector3(size.x+0.022,0.04,size.z+0.029),"233342")
	for side in [-1,1]:
		Geo.block(shell,Vector3(0,r.y-0.02,r.z*side),Vector3(size.x+0.022,0.04,0.029),"253746")
		Geo.block(shell,Vector3(r.x*side,r.y-0.02,0),Vector3(0.021,0.04,size.z),"253746")
	Geo.block(shell,Vector3(0,0.015,r.z+0.01),Vector3(0.23,0.095,0.025),"253746")
	Geo.block(shell,Vector3(0,0.015,r.z+0.023),Vector3(0.17,0.029,0.012),hue,0.3)
	lid = Node3D.new()
	lid.position = Vector3(0,r.y,-r.z)
	shell.add_child(lid)
	Geo.block(lid,Vector3(0,0.012,r.z),Vector3(size.x+0.026,0.026,size.z+0.035),"253746")
	for j in 5:
		Geo.block(lid,Vector3(0,0.03,(j+0.5)*size.z/5),Vector3(size.x,0.013,size.z/5-0.004),"bd7947")
	for x in [-1,1]:
		Geo.block(lid,Vector3(x*(r.x-0.06),0.035,r.z),Vector3(0.065,0.012,size.z),hue)
	marker = Geo.block(shell,Vector3.ZERO,Vector3.ONE*0.034,"ff6352",0.7)


func display(show_items: bool) -> void:
	opened = show_items
	lid.rotation_degrees.x = -82 if opened else 0
	if contents:
		contents.free()
	if not opened or model.data.blocks.is_empty():
		return
	var mesh := BoxMesh.new()
	mesh.size = Vector3.ONE
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mesh.material = mat
	var multi := MultiMesh.new()
	multi.transform_format = MultiMesh.TRANSFORM_3D
	multi.use_colors = true
	multi.mesh = mesh
	multi.instance_count = model.data.blocks.size()
	for i in multi.instance_count:
		var b: Array = model.data.blocks[i]
		multi.set_instance_transform(i,Transform3D(Basis.from_scale(b[1]*0.982),b[0]))
		multi.set_instance_color(i,Color(Model.COLORS[b[2]] if b[2] >= 0 else PALETTE[model.mode]))
	contents = MultiMeshInstance3D.new()
	contents.multimesh = multi
	body.add_child(contents)


func set_tilt(on: bool) -> void:
	tilted = on
	if render_shell:
		marker.visible = on
	body.rotation_degrees.z = -18 if on else 0
	body.position.y = 0.011 + (shape.size.y*cos(body.rotation.z)+shape.size.x*absf(sin(body.rotation.z)))*0.5
