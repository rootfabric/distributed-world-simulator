extends "rock_stage.gd"
const Geometry = preload("lamp_body.gd")


func _prepare_lamp_stage() -> void:
	add_child(camera)
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.keep_aspect = Camera3D.KEEP_WIDTH
	get_viewport().msaa_3d = Viewport.MSAA_4X
	camera.size = 10.35
	camera.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	look = Vector3(0,1.54,0)
	yaw = 0.19
	pitch = 0.15
	distance = 10
	_orbit()
	_yard()
	add_child(player)
	for i in 3:
		sounds.append(_sound(i))
	add_child(ui)


func _yard() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color("263e54")
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("c6ddf9")
	env.ambient_light_energy = 0.52
	camera.environment = env
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-38,-55,0)
	sun.shadow_enabled = true
	sun.light_color = Color("bddaff")
	sun.light_energy = 0.62
	add_child(sun)
	var floor_body := StaticBody3D.new()
	var col := CollisionShape3D.new()
	col.shape = BoxShape3D.new()
	col.shape.size = Vector3(60,1,60)
	col.position.y = -0.5
	floor_body.add_child(col)
	add_child(floor_body)
	Geometry.block(self,Vector3(0,-0.51,0),Vector3(60,1,60),"334755")
	for i in range(-10,11):
		Geometry.block(self,Vector3(i,0,0),Vector3(0.009,0.002,18),"526673")
		Geometry.block(self,Vector3(0,0,i),Vector3(16,0.002,0.009),"526673")
		Geometry.block(self,Vector3(i*1.24,2,-3.8),Vector3(1.23,6,0.09),"1c3345" if i%2 else "203849")
	for y in [0.13,0.22,3.28]:
		Geometry.block(self,Vector3(0,y,-3.73),Vector3(26,0.021,0.018),"557080")
	for side in [-1,1]:
		for i in 9:
			Geometry.block(self,Vector3(side*1.28,0.002,0.24*i-0.85),Vector3(0.08,0.005,0.15),"e9a859")
