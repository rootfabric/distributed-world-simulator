extends Node3D
const P = preload("kart_shapes.gd")
const WHITE := "eee9d5"
const ORANGE := "f47926"
const BLUE := "244252"


func obstacle(at: Vector3,size: Vector3,ink: String) -> StaticBody3D:
	var b := StaticBody3D.new()
	b.position = at
	add_child(b)
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	col.shape = box
	b.add_child(col)
	P.box(b,Vector3.ZERO,size,ink)
	return b


func _cone(x: float,z: float) -> void:
	var base := Vector3(x,0,z)
	P.box(self,base+Vector3.UP*.028,Vector3(.41,.056,.41),BLUE)
	for i in 3:
		var cone := CylinderMesh.new()
		cone.bottom_radius = .159-.044*i
		cone.top_radius = cone.bottom_radius-.044
		cone.height = .16
		P.mesh(self,cone,base+Vector3.UP*(.13+.16*i),WHITE if i==1 else ORANGE)


func _ready() -> void:
	# The planet project has zero global gravity. Keep flat-ground gravity local.
	var gravity := Area3D.new()
	gravity.gravity_space_override = Area3D.SPACE_OVERRIDE_REPLACE
	gravity.gravity_direction = Vector3.DOWN
	gravity.gravity = 9.81
	var volume := CollisionShape3D.new()
	volume.shape = BoxShape3D.new()
	volume.shape.size = Vector3(200,200,200)
	gravity.add_child(volume)
	add_child(gravity)
	var sky := Sky.new()
	var gradient := ProceduralSkyMaterial.new()
	gradient.sky_top_color = Color("3978ad")
	gradient.sky_horizon_color = Color("d3e5eb")
	gradient.sky_curve = .28
	sky.sky_material = gradient
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("d8e9ff")
	env.ambient_light_energy = .34
	env.fog_enabled = true
	env.fog_density = .0025
	env.fog_light_color = Color("bdd3df")
	var world := WorldEnvironment.new()
	world.environment = env
	add_child(world)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-48,-38,0)
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 65
	sun.light_energy = .72
	add_child(sun)
	obstacle(Vector3(10,-.2,-12),Vector3(96,.4,64),"434c56")
	P.box(self,Vector3(10,-.3,-12),Vector3(500,.2,500),"cfaa7a")
	for side: int in [-1,1]:
		var edge := 10+side*47
		var z := -12+side*31
		obstacle(Vector3(edge,.47,-12),Vector3(.5,.94,62),WHITE)
		obstacle(Vector3(10,.47,z),Vector3(94,.94,.5),WHITE)
		for i in 16:
			P.box(self,Vector3(edge,.56,-42+4*i),Vector3(.53,.42,1.9),ORANGE)
		for i in 24:
			P.box(self,Vector3(-36+4*i,.56,z),Vector3(1.9,.42,.53),ORANGE)
		P.box(self,Vector3(9,.003,side*3.3),Vector3(62,.006,.095),WHITE)
		for i in 10:
			_cone(-20+i*6.5,side*3.52)
		for i in 13:
			P.box(self,Vector3(-20+5*i,.004,-22+side*3.3),Vector3(2,.008,.09),WHITE)
	# A clear slalom lane and a low divider for testing safe exits.
	for i in 5:
		_cone(10+i*6,1 if i%2 else -1)
	for i in 8:
		obstacle(Vector3(-6+i*4,.41,-10),Vector3(4,.82,.65),BLUE if i%2 else WHITE)
	for i in 12:
		for j in 2:
			P.box(self,Vector3(4+.54*j,.006,-2.97+.54*i),Vector3(.54,.01,.54),WHITE if (i+j)%2 else BLUE)
	for x in [-16,7,27]:
		for side: int in [-1,1]:
			P.box(self,Vector3(x,.009,.38*side),Vector3(1.21,.009,.15),WHITE).rotation.y = side*.68
	var rng := RandomNumberGenerator.new()
	rng.seed = 117
	for i in 56:
		var a := i*TAU/56
		var h := rng.randf_range(5,20)
		var rock := CylinderMesh.new()
		rock.radial_segments = 7
		rock.top_radius = rng.randf_range(2,10)
		rock.bottom_radius = rng.randf_range(14,26)
		rock.height = h
		P.mesh(self,rock,Vector3(10+90*cos(a),h*.5-2,-12+76*sin(a)),["894931","663e31","a46036"][i%3])
