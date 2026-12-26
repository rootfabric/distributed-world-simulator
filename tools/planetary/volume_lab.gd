extends SceneTree
const Job = preload("volume_job.gd")
const Patch = preload("res://scripts/world/planetary/generation/terrain_patch.gd")
var job: Job
var task := -1
var camera := Camera3D.new()
var surface := MeshInstance3D.new()
var physics := StaticBody3D.new()
var collision := CollisionShape3D.new()
var label := Label.new()
var keys := {}
var saves := {}
var index := 0
var yaw := 0.4
var pitch := 0.78
var distance := 11.0
var checking := false
var active_check := false


func _initialize() -> void:
	call_deferred("_boot")


func _boot() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color("182431")
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("f8e9da")
	env.ambient_light_energy = 0.46
	camera.environment = env
	camera.near = 0.025
	var lamp := DirectionalLight3D.new()
	lamp.rotation_degrees = Vector3(-55, 25, 0)
	lamp.light_energy = 1.5
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.roughness = 0.97
	surface.material_override = mat
	physics.add_child(collision)
	for node in [camera, lamp, surface, physics, label]:
		root.add_child(node)
	label.position = Vector2(22, 16)
	label.add_theme_font_size_override("font_size", 18)
	label.add_theme_constant_override("outline_size", 6)
	checking = OS.get_cmdline_user_args().has("--check")
	load_site(0)


func load_site(next: int) -> void:
	if job != null and job.volume != null:
		saves[index] = job.volume.snapshot()
	index = next
	job = Job.new()
	job.configure(index)
	label.text = "Подготовка участка…"
	task = WorkerThreadPool.add_task(job.prepare.bind(index, saves.get(index, {})))


func publish() -> void:
	var data := job.result
	if not job.error.is_empty() or data.is_empty() or data.indices.is_empty():
		push_error("Volume failed: " + job.error)
		quit(1)
		return
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = data.vertices
	arrays[Mesh.ARRAY_INDEX] = data.indices
	arrays[Mesh.ARRAY_COLOR] = data.colors
	arrays[Mesh.ARRAY_NORMAL] = data.normals
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	surface.mesh = mesh
	collision.shape = Patch.collider(data)
	label.text = "%s    ·    Выемок %d\n1–4  участок    Стрелки  камера    + −  масштаб    ЛКМ  копать\nF5  сохранить    F9  загрузить" % [job.title, job.volume.revision]
	print("VOLUME_LAB_READY ", index, " triangles=", data.indices.size() / 3, " revision=", job.volume.revision)


func save_path() -> String:
	return "user://planet4_" + Job.SITES[index][0] + ".json"


func _process(delta: float) -> bool:
	if job == null:
		return false
	if task != -1:
		if not WorkerThreadPool.is_task_completed(task):
			return false
		WorkerThreadPool.wait_for_task_completion(task)
		task = -1
		publish()
	if checking:
		if not active_check:
			active_check = true
			verify()
		return false
	yaw += delta * (int(Input.is_key_pressed(KEY_RIGHT)) - int(Input.is_key_pressed(KEY_LEFT)))
	pitch = clampf(pitch + delta * (int(Input.is_key_pressed(KEY_UP)) - int(Input.is_key_pressed(KEY_DOWN))), -1.5, 1.55)
	distance = clampf(distance + 5 * delta * (int(Input.is_key_pressed(KEY_MINUS)) - int(Input.is_key_pressed(KEY_EQUAL) or Input.is_key_pressed(KEY_PLUS))), 0.35, 22.0)
	camera.position = Vector3(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch)) * distance
	camera.look_at(Vector3.ZERO)
	for key in [KEY_1, KEY_2, KEY_3, KEY_4, KEY_F5, KEY_F9, MOUSE_BUTTON_LEFT]:
		var pressed := Input.is_mouse_button_pressed(key) if key == MOUSE_BUTTON_LEFT else Input.is_key_pressed(key)
		var fresh: bool = pressed and not keys.get(key, false)
		keys[key] = pressed
		if fresh:
			act(key)
			break
	return false


func act(key: int) -> void:
	if key == MOUSE_BUTTON_LEFT:
		var mouse := root.get_mouse_position()
		var origin := camera.project_ray_origin(mouse)
		var end := origin + camera.project_ray_normal(mouse) * 60.0
		var hit := physics.get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(origin, end))
		if not hit.is_empty():
			task = WorkerThreadPool.add_task(job.excavate.bind(hit.position - hit.normal * 0.25))
	elif key == KEY_F5:
		var file := FileAccess.open(save_path(), FileAccess.WRITE)
		if file != null:
			file.store_string(JSON.stringify(job.volume.snapshot()))
			file.close()
			label.text += "\nСохранено"
	elif key == KEY_F9:
		if FileAccess.file_exists(save_path()):
			var data = JSON.parse_string(FileAccess.get_file_as_string(save_path()))
			if data is Dictionary and Job.Volume.new(job.volume.body).restore(data):
				saves[index] = data
				job = null
				load_site(index)
			else:
				label.text += "\nСохранение не подходит"
	else:
		load_site(key - KEY_1)


func verify() -> void:
	await physics_frame
	await physics_frame
	var faces := surface.mesh.get_faces()
	var hit := {}
	for i in range(0, faces.size(), 93):
		var a := faces[i]
		var normal := (faces[i + 2] - a).cross(faces[i + 1] - a).normalized()
		var pos := (a + faces[i + 1] + faces[i + 2]) / 3.0
		var ray := PhysicsRayQueryParameters3D.create(pos + normal * 0.2, pos - normal * 0.2)
		hit = physics.get_world_3d().direct_space_state.intersect_ray(ray)
		if not hit.is_empty() and job.volume.probe(job.frame * (hit.position - hit.normal * 0.25)).solid:
			break
		hit = {}
	if hit.is_empty():
		push_error("No solid face")
		quit(1)
		return
	if job.volume.revision == 0:
		task = WorkerThreadPool.add_task(job.excavate.bind(hit.position - hit.normal * 0.25))
	elif index < Job.SITES.size() - 1:
		load_site(index + 1)
	else:
		print("PLANET_VOLUME_LAB_PASS")
		quit(0)
	active_check = false


func _finalize() -> void:
	if task != -1:
		WorkerThreadPool.wait_for_task_completion(task)
