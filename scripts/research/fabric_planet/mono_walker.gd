extends RefCounted
## Shared capsule and step test for both concrete ranges.


static func _block(parent: Node,at: Vector3,dims: Vector3,color: String) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = dims
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(color)
	mesh.material = mat
	node.mesh = mesh
	node.position = at
	parent.add_child(node)
	return node


static func setup(actor: CharacterBody3D) -> void:
	var capsule := CollisionShape3D.new()
	capsule.shape = CapsuleShape3D.new()
	capsule.shape.radius = 0.24
	capsule.shape.height = 1.72
	actor.add_child(capsule)
	_block(actor,Vector3.UP*0.17,Vector3(0.4,0.66,0.27),"ff9a24")
	_block(actor,Vector3.UP*0.26,Vector3(0.41,0.067,0.28),"eeeecc")
	_block(actor,Vector3.UP*0.64,Vector3(0.29,0.29,0.29),"e2ac77")
	_block(actor,Vector3.UP*0.78,Vector3(0.35,0.12,0.34),"e99121")
	for sign_x in [-1,1]:
		_block(actor,Vector3(sign_x*0.12,-0.49,0),Vector3(0.18,0.72,0.24),"233645")
		_block(actor,Vector3(sign_x*0.25,0.14,0),Vector3(0.10,0.52,0.19),"e98420")
	actor.collision_layer = 2
	actor.collision_mask = 1


static func walk(actor: CharacterBody3D,axis: Vector3,dt: float) -> void:
	var motion := axis.normalized()*2.8*dt
	var rise := Vector3.UP*0.24
	# Step over a low lip only with free headroom and a clear landing.
	if motion!=Vector3.ZERO and actor.test_move(actor.global_transform,motion):
		var high := actor.global_transform.translated(rise)
		if not actor.test_move(actor.global_transform,rise) and not actor.test_move(high,motion):
			actor.move_and_collide(rise)
	actor.move_and_collide(motion)
	actor.move_and_collide(Vector3.DOWN*0.25)
