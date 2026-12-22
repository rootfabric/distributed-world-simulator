extends Node3D
const Walker = preload("mono_walker.gd")


func bar(x: float,y: float,z: float,w: float,h: float,d: float,tint: String) -> void:
	Walker._block(self,Vector3(x,y,z),Vector3(w,h,d),tint)


func _ready() -> void:
	var floor_body := StaticBody3D.new()
	var col := CollisionShape3D.new()
	col.shape = BoxShape3D.new()
	col.shape.size = Vector3(140,1,140)
	col.position.y = -0.5
	floor_body.add_child(col)
	add_child(floor_body)
	bar(3,-0.52,0,140,1,140,"3b515e")
	for i in range(-14,15):
		bar(i,0,0,0.012,0.003,25,"536b79")
		bar(3,0,i,36,0.003,0.012,"536b79")
	for side in [-1,1]:
		bar(3,0.003,side*0.59,8.6,0.006,0.034,"ffc35b")
		bar(3+side*4.3,0.003,0,0.033,0.006,1.2,"ffc35b")
		for i in 12:
			bar(3+side*4.4,0.004,i*0.5-2,0.16 if i%2 else 0.29,0.004,0.027,"b4c5c8")
	for i in range(-9,10):
		bar(3+i*2,3,-5,1.98,6,0.22,"263944" if i%2 else "293e4c")
		bar(3+i*2+1,3,-4.84,0.04,6,0.15,"192a34")
	for y in [0.14,0.23,3.8]:
		bar(3,y,-4.82,38,0.035,0.05,"bc8030")
	for i in range(-24,25):
		bar(3+i*0.2,0.006,2.51,0.015,0.005,0.105 if i%5 else 0.20,"d1d5ce")
	bar(3,0.006,2.63,9.80,0.005,0.025,"d1d5ce")
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-48,-34,0)
	sun.light_color = Color("fff2da")
	sun.light_energy = 0.64
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 28
	add_child(sun)
