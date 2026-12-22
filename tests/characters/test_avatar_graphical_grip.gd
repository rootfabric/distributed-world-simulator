extends SceneTree

const Viewer = preload("res://scenes/labs/character/char1_realistic_avatar_viewer.tscn")
var failures: Array[String] = []
var viewer
var engine
var output := "res://artifacts/avatar-grip"

func _init() -> void:
	call_deferred("_run")

func _check(condition: bool, label: String) -> void:
	if not condition:
		failures.append(label)

func frame(label: String, count: int = 35) -> void:
	for i in count:
		await process_frame
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	_check(image.save_png(output.path_join(label + ".png")) == OK, label)
	var body: Dictionary = engine.body_pose.report()
	if label != "released":
		_check(body.grip == viewer.preview_grip and body.held, label + " visible")
		_check(body.fingers == (5 if body.grip == "lamp" else 10), label + " digits")
		for error in body.wrist_error_m.values():
			_check(error < 0.015, label + " wrist target")
	print(label, " ", engine.current_animation, " ", engine.body_pose.report(), " ", viewer._first_person_camera.position)

func _run() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(output))
	viewer = Viewer.instantiate()
	root.add_child(viewer)
	viewer._hud_label.visible = false
	viewer.toggle_view_mode()
	engine = viewer._host._active_presenter._engine
	_check(engine.asset_mode == "QUATERNIUS_RETARGET", "real UAL")
	for key in ["lamp", "shovel", "crate"]:
		viewer.preview_grip = key
		viewer.view_pitch = -0.89
		await frame(key)
		viewer.toggle_view_mode()
		await frame(key + "-external")
		viewer.toggle_view_mode()
		viewer.crouching = true
		viewer.lean = 1
		viewer.set_semantic("walk")
		await frame(key + "-low")
		viewer.crouching = false
		viewer.lean = 0
		viewer.set_semantic("idle")
	viewer.preview_grip = ""
	await frame("released")
	_check(not engine.body_pose.report().held, "released")
	for message in failures:
		push_error(message)
	print("GRAPHICAL_GRIP failures=", failures.size())
	viewer.queue_free()
	quit(int(not failures.is_empty()))
