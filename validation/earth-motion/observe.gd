extends SceneTree
## Passive observer for the regular graphical Earth client.
var app
var output: FileAccess
var latest := []
var body_frames: Array[Image] = []
var running_frames := 0


func _initialize() -> void:
	node_added.connect(_watch)
	change_scene_to_file.call_deferred(ProjectSettings.get_setting("application/run/main_scene"))


func _watch(node: Node) -> void:
	if node.name != "EarthRange":
		return
	app = node.get_parent()
	node_added.disconnect(_watch)
	output = FileAccess.open(OS.get_environment("DWS_PLAYTEST_DATA_ROOT") + "/motion.csv", FileAccess.WRITE)
	output.store_line("us,frame,dt,phase,yaw,cx,cy,cz,draw,pending,px,pz,x,z,vx,vz,sx,sz,corr,hard,tick,authority,miss")
	app.m3_multiplayer_client_runtime.prediction_updated.connect(_record)
	RenderingServer.frame_pre_draw.connect(_draw)
	if OS.get_environment("DWS_EARTH_BODY_TRIAL") == "1":
		RenderingServer.frame_post_draw.connect(_capture_body)


func _record(predicted: Dictionary, raw: Dictionary, report: Dictionary) -> void:
	if not raw.is_empty():
		latest = [predicted.position.x, predicted.position.z, raw.position.x, raw.position.z,
			raw.velocity.x, raw.velocity.z, app._m3_local_planar_position.x, app._m3_local_planar_position.y,
			report.corrections, report.hard_corrections, report.prediction_tick, report.last_authoritative_tick, report.history_miss_resets]


func _draw() -> void:
	if latest.is_empty() or not is_instance_valid(app) or root.get_camera_3d() == null:
		return
	var cam: Vector3 = app._range.to_local(root.get_camera_3d().global_position)
	output.store_csv_line(PackedStringArray([Time.get_ticks_usec(), Engine.get_process_frames(),
		app.get_process_delta_time(), app._automation_movement_updates,
		app.earth_explorer.get_surface_relative_yaw(), cam.x, cam.y, cam.z,
		Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
		app._buildings.towers.pending_count()] + latest))
	if Engine.get_process_frames() % 10 == 0:
		output.flush()


# Keep disk writes and PNG compression outside the measured run.
func _capture_body() -> void:
	if not is_instance_valid(app) or latest.is_empty() or app._automation_movement_updates != 1:
		return
	var avatar = app.char1_avatar_presentation
	if avatar == null or latest[5] < 5.9 or not app.earth_explorer.get_camera().current:
		running_frames = 0
		body_frames.clear()
		return
	running_frames += 1
	if running_frames <= 15:
		return
	body_frames.append(root.get_texture().get_image())
	if body_frames.size() < 60:
		return
	RenderingServer.frame_post_draw.disconnect(_capture_body)
	var folder := OS.get_environment("DWS_PLAYTEST_DATA_ROOT")
	var info := FileAccess.open(folder + "/body.csv", FileAccess.WRITE)
	info.store_line("first_frame,body_interp,camera_interp")
	info.store_csv_line(PackedStringArray([Engine.get_process_frames() - 59,
		int(avatar.is_physics_interpolated_and_enabled()),
		int(root.get_camera_3d().is_physics_interpolated_and_enabled())]))
	info.close()
	output.flush()
	for i in body_frames.size():
		if body_frames[i].save_png(folder + "/run-%04d.png" % i) != OK:
			push_error("Body frame write failed")
			return
	body_frames.clear()
	FileAccess.open(folder + "/body-ready", FileAccess.WRITE).close()
