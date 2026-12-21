extends SceneTree

const Viewer = preload("res://scenes/labs/character/char1_realistic_avatar_viewer.tscn")
var failures: Array[String] = []
var viewer
var engine
var output := "res://artifacts/avatar-motion"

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
	print(label, " ", engine.current_animation, " ", engine.body_pose.report(), " ", viewer._first_person_camera.position)

func _run() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(output))
	viewer = Viewer.instantiate()
	root.add_child(viewer)
	viewer._hud_label.visible = false
	viewer.toggle_view_mode()
	engine = viewer._host._active_presenter._engine
	_check(engine.asset_mode == "QUATERNIUS_RETARGET", "real UAL")
	viewer.view_pitch = -1.45
	await frame("standing")
	var eye: Vector3 = viewer._first_person_camera.position
	viewer.crouching = true
	await frame("crouch")
	_check(engine.current_animation == "Crouch_Idle", "crouch clip")
	_check(eye.y - viewer._first_person_camera.position.y > 0.55, "eye lowered")
	viewer.set_semantic("walk")
	await frame("low-step")
	_check(engine.current_animation == "Crouch_Fwd", "low step")
	viewer.lean = 1
	viewer.flashlight = true
	viewer.view_pitch = -0.35
	await frame("lean")
	_check(engine.body_pose.report().light, "lamp on")
	_check(viewer._first_person_camera.position.x < -0.12, "lean displaces eye")
	viewer.lean = 0
	viewer.crouching = false
	viewer.set_semantic("idle")
	viewer.view_pitch = 0.0
	await frame("held")
	var mount = engine.body_pose.lamp.get_parent()
	_check(mount == viewer._host.get_socket("hand_right"), "one hand mount")
	viewer.toggle_view_mode()
	await frame("external")
	_check(engine.body_pose.lamp.get_parent() == mount, "same grip")
	viewer.toggle_view_mode()
	viewer.view_pitch = -1.45
	viewer.jump_time = 1.0
	viewer._apply_semantic_motion()
	await frame("air", 24)
	_check(engine.current_animation == "Jump" and viewer._host.position.y > 0.5, "jump")
	viewer.flashlight = false
	await frame("land", 60)
	_check(not engine.body_pose.report().held and engine.current_animation == "Idle", "land and release")
	for message in failures:
		push_error(message)
	print("MOTION_LAMP failures=", failures.size())
	viewer.queue_free()
	quit(int(not failures.is_empty()))
