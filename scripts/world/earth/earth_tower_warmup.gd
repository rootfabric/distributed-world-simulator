extends Node3D
## Exercise the actual Earth camera, lights, fog and shadow variants before
## first use. A separate viewport compiles a different GLES shader variant.
const Rounds = preload("earth_probe_view.gd")
const Target = preload("res://scripts/research/fabric_planet/mono_target.gd")


func _process(_delta: float) -> void:
	var camera := get_viewport().get_camera_3d()
	if camera==null:
		return
	set_process(false)
	# Both meshes fit between pixel centres. They are submitted for one
	# draw during loading and have neither physics bodies nor gameplay state.
	top_level = true
	var distance := maxf(1.0,camera.near*2.0)
	var at := camera.project_position(Vector2(8,8),distance)
	var pixel := camera.project_position(Vector2(9,8),distance).distance_to(at)
	global_transform = Transform3D(camera.global_basis.scaled(Vector3.ONE*pixel*0.2),at)
	var rounds := Rounds.new()
	add_child(rounds)
	rounds._sphere(Vector3.ZERO,0.5,Color.WHITE)
	var plate := MeshInstance3D.new()
	plate.mesh = Target._mesh(PackedVector3Array([
		Vector3(-1,-1,0),Vector3(0,1,0),Vector3(1,-1,0)
	]),Color("352f2b"))
	add_child(plate)
	RenderingServer.frame_post_draw.connect(queue_free,CONNECT_ONE_SHOT)
