extends "earth_pickaxe.gd"
## Uses the same hand reach and finger solver as the work tools.
const ORANGE := Color("ee711e")
const DARK := Color("263745")
const LIGHT := Color("66ffe1")
var kick := 0.0
var aim_pitch := 0.0
var muzzle := Node3D.new()


func _process(delta: float) -> void:
	kick = maxf(0.0,kick-delta*6.5)
	if not is_visible_in_tree():
		return
	var hand: Node3D = _host.get_socket(&"hand_right") if is_instance_valid(_host) else null
	var rig := hand.get_parent() as Skeleton3D if hand != null else null
	_model.visible = _first_person or rig != null
	var pose: Transform3D
	if _first_person:
		var grip := Vector3(0.245,-0.245,-0.49+kick*0.042)
		var facing := Basis(Vector3.UP,PI+0.10)*Basis(Vector3.RIGHT,-0.055-kick*0.17)
		pose = get_parent().global_transform*Transform3D(facing,grip)
	elif rig != null:
		var shoulder := rig.get_bone_global_pose(rig.find_bone("upperarm_r")).origin
		var facing := Basis(Vector3.RIGHT,-aim_pitch-kick*0.17)
		pose = rig.global_transform*Transform3D(facing,shoulder+facing*Vector3(0.035,-0.09,0.55))
	else:
		return
	global_transform = _fit_hand(rig,pose,0.0) if rig != null else pose


func _block(center: Vector3, size: Vector3, color: Color) -> void:
	var box := BoxMesh.new()
	box.size = size
	_part(box,0,color,color != ORANGE)
	_model.get_child(-1).position = center


func _ring(z: float, radius: float, depth: float, color: Color) -> void:
	_rod(-depth/2,depth/2,radius,color)
	var ring := _model.get_child(-1) as Node3D
	ring.rotation.x = PI/2
	ring.position = Vector3(0,0.115,z)


func _build() -> void:
	_rod(-0.093,0.09,RADIUS,DARK)
	_block(Vector3(0,-0.085,0),Vector3(0.053,0.016,0.068),ORANGE)
	_block(Vector3(0,0.073,0.075),Vector3(0.069,0.045,0.234),DARK)
	_block(Vector3(0,0.117,0.016),Vector3(0.089,0.073,0.124),ORANGE)
	_block(Vector3(0,0.115,-0.049),Vector3(0.074,0.057,0.016),DARK)
	for i in 3:
		_block(Vector3((i-1)*0.018,0.115,-0.058),Vector3(0.011,0.021,0.003),LIGHT)
	for side in [-1,1]:
		_block(Vector3(side*0.028,0.16,0.005),Vector3(0.014,0.018,0.046),DARK)
		_block(Vector3(side*0.028,0.162,-0.019),Vector3(0.006,0.007,0.003),LIGHT)
	_ring(0.165,0.043,0.19,STEEL)
	_ring(0.162,0.047,0.072,LIGHT)
	for i in 4:
		_ring(0.09+i*0.038,0.053,0.021,DARK)
	_ring(0.253,0.052,0.051,ORANGE)
	_ring(0.284,0.045,0.018,DARK)
	_ring(0.294,0.031,0.005,LIGHT)
	_block(Vector3(0,0.173,0.255),Vector3(0.01,0.018,0.014),LIGHT)
	_model.add_child(muzzle)
	muzzle.position = Vector3(0,0.115,0.30)
