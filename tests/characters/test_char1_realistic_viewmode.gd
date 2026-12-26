extends SceneTree

# CHAR1 realistic avatar view-mode smoke: boots the real preview viewer,
# requires the real Quaternius asset path (FALLBACK is a FAIL here),
# and verifies third-person / first-person toggling plus semantic
# idle / walk / run locomotion through the production avatar host.
const ViewerScene = preload(
	"res://scenes/labs/character/char1_realistic_avatar_viewer.tscn"
)

const ACCEPTED_ASSET_MODES := [
	"QUATERNIUS_RETARGET",
	"QUATERNIUS_EMBEDDED",
]

var assertions := 0
var failures: Array[String] = []


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var viewer = ViewerScene.instantiate()
	get_root().add_child(viewer)
	for i in range(10):
		await process_frame
	_check(
		viewer.get_asset_mode() in ACCEPTED_ASSET_MODES,
		"real Quaternius asset mode active (got %s)" % viewer.get_asset_mode()
	)
	var initial_report: Dictionary = viewer.create_report()
	_check(
		String(initial_report.get("character_id", "")) == "character/quaternius/regular",
		"viewer starts on the real Quaternius character"
	)
	_check(
		String(initial_report.get("provider_id", "")) == "avatar/quaternius",
		"viewer starts on the avatar/quaternius provider"
	)
	_check(
		String(initial_report.get("view_mode", "")) == "THIRD_PERSON",
		"third-person is the start view mode"
	)
	_check(
		bool(initial_report.get("local_body_visible", false)),
		"local body is visible in third-person"
	)
	_capture("viewmode-third-person")
	_check(
		_image_has_visible_subject(),
		"character is visibly rendered in third-person"
	)

	viewer.toggle_view_mode()
	for i in range(4):
		await process_frame
	var fp_report: Dictionary = viewer.create_report()
	_check(
		String(fp_report.get("view_mode", "")) == "FIRST_PERSON",
		"toggle switches to first-person"
	)
	_check(bool(fp_report.get("first_person_mode", false)), "host reports first-person mode")
	_check(
		bool(fp_report.get("local_body_visible", false)),
		"local body is visible in first-person"
	)
	var engine_report: Dictionary = _engine_report(viewer)
	_check(
		bool(engine_report.get("head_suppressed", false)),
		"local head mask is active in first-person (CH5 bone-scale approach)"
	)
	_check(
		bool(engine_report.get("target_skeleton", false)),
		"full body skeleton stays present in first-person"
	)
	_check_first_person_meshes(viewer)
	viewer._hud_label.visible = false
	_capture("viewmode-first-person")
	for motion in ["idle", "walk", "run"]:
		viewer.set_semantic(motion)
		viewer.view_pitch = deg_to_rad(-84.0)
		for i in range(60):
			await process_frame
			if i >= 12 and i % 6 == 0:
				_check_body_frame(motion, i)
			if i == 30:
				_capture("body-" + motion)
		_check(bool(_engine_report(viewer).get("head_scale_preserved", false)),
			"%s keeps the Head bone at its authored scale" % motion)
		if motion == "run":
			_check(viewer._host.view_offset().z >= 0.34,
				"steady first-person camera clears running shoulders")

	# Observe the local first-person avatar from outside without releasing its
	# camera-only head mask. The full source mesh must still cast the shadow.
	viewer.set_semantic("idle")
	viewer.view_pitch = 0.0
	viewer.orbit_yaw = PI * 0.65
	viewer.orbit_pitch = -0.35
	viewer.orbit_distance = 4.8
	viewer._update_third_person_camera()
	viewer._third_person_camera.current = true
	for i in range(20):
		await process_frame
	_check_first_person_meshes(viewer)
	_check(_image_has_visible_shadow(), "full source renders a measurable shadow on the floor")
	_capture("shadow-first-person")

	viewer.toggle_view_mode()
	for i in range(4):
		await process_frame
	var back_report: Dictionary = viewer.create_report()
	_check(
		String(back_report.get("view_mode", "")) == "THIRD_PERSON",
		"toggle returns to third-person"
	)
	_check(
		bool(back_report.get("local_body_visible", false)),
		"local body is visible again after returning to third-person"
	)
	_check(
		not bool(_engine_report(viewer).get("head_suppressed", true)),
		"local head mask is released back in third-person"
	)
	_check_third_person_meshes(viewer)
	_capture("viewmode-third-person-restored")

	for semantic in ["walk", "run", "idle"]:
		viewer.set_semantic(semantic)
		for i in range(6):
			await process_frame
		var engine_semantic := String(_engine_report(viewer).get("current_semantic", ""))
		_check(
			engine_semantic == semantic,
			"semantic animation %s plays (engine reported %s)" % [semantic, engine_semantic]
		)

	viewer.toggle_view_mode()
	viewer.switch_character("character/procedural/standard")
	_check(
		bool(viewer.create_report().get("local_body_visible", false)),
		"changing avatar preserves local body in first-person"
	)
	viewer.switch_character("character/quaternius/regular")
	_check(
		bool(viewer.create_report().get("local_body_visible", false)),
		"Quaternius remains visible in first-person after hot-swap"
	)
	_check_first_person_meshes(viewer)
	viewer.toggle_view_mode()
	_check(
		bool(viewer.create_report().get("local_body_visible", false)),
		"real Quaternius body visible after hot-swap and return to third-person"
	)
	_finish(viewer)


func _avatar_engine(viewer):
	return viewer._host._active_presenter._engine


func _check_first_person_meshes(viewer) -> void:
	var engine = _avatar_engine(viewer)
	var report: Dictionary = engine.create_report()
	var bodies: Array = engine.get_first_person_body_meshes()
	var sources: Array = engine.get_shadow_source_meshes()
	_check(bodies.size() > 0, "real model has a filtered first-person body mesh")
	_check(sources.size() == bodies.size(), "each filtered body has a full shadow source")
	_check(int(report.get("first_person_body_triangles", 0)) > 1000,
		"filtered body retains substantial body geometry")
	_check(int(report.get("first_person_removed_triangles", 0)) > 100,
		"head and neck triangles are removed from the camera mesh")
	_check(bool(report.get("head_scale_preserved", false)),
		"head suppression never scales the Head bone")
	for index in range(bodies.size()):
		var body := bodies[index] as MeshInstance3D
		_check(body.is_visible_in_tree(), "filtered body is visible in first-person")
		_check(body.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF,
			"filtered body does not cast a headless shadow")
		_check(body.get_node_or_null(body.skeleton) == engine._target_skeleton,
			"filtered body shares the animated skeleton")
		_check_filtered_indices(engine, body)
		if index < sources.size():
			var source := sources[index] as MeshInstance3D
			_check(source.visible, "full shadow source stays visible in first-person")
			_check(source.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY,
				"full source casts the complete head-and-body shadow")
			_check(source.mesh != body.mesh, "filtering does not mutate the source mesh")
			_check(source.skin == body.skin, "filtered body and full shadow share the same Skin")
			_check(source.get_node_or_null(source.skeleton) == body.get_node_or_null(body.skeleton),
				"filtered body and full shadow resolve the same Skeleton3D")
	_check_head_accessory_shadows(engine, true)


func _check_third_person_meshes(viewer) -> void:
	var engine = _avatar_engine(viewer)
	_check(bool(engine.create_report().get("head_scale_preserved", false)),
		"third-person keeps the authored Head scale")
	for body in engine.get_first_person_body_meshes():
		_check(not body.visible, "filtered body is hidden in third-person")
	for source in engine.get_shadow_source_meshes():
		_check(source.visible, "full source is visible in third-person")
		_check(source.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_ON,
			"full source renders and casts shadows normally in third-person")
	_check_head_accessory_shadows(engine, false)


func _check_filtered_indices(engine, body: MeshInstance3D) -> void:
	var hidden_bones: Dictionary = engine._first_person_hidden_bone_set()
	var invalid_triangles := 0
	var triangle_count := 0
	for surface in range(body.mesh.get_surface_count()):
		var arrays: Array = body.mesh.surface_get_arrays(surface)
		var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
		var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
		for offset in range(0, indices.size(), 3):
			triangle_count += 1
			var invalid := false
			for corner in range(3):
				var vertex := indices[offset + corner]
				var hidden_influence := 0.0
				for lane in range(4):
					var weight_index := vertex * 4 + lane
					if hidden_bones.has(bones[weight_index]):
						hidden_influence += weights[weight_index]
				if hidden_influence > engine.FIRST_PERSON_HIDDEN_INFLUENCE:
					invalid = true
			if invalid:
				invalid_triangles += 1
	_check(triangle_count > 0, "filtered body contains indexed triangles")
	_check(invalid_triangles == 0,
		"no filtered triangle has a vertex dominated by head or neck bones")


func _check_head_accessory_shadows(engine, first_person: bool) -> void:
	var accessories: Array[GeometryInstance3D] = []
	_collect_head_accessories(engine, accessories)
	_check(not accessories.is_empty(), "separate face and eye meshes participate in the shadow check")
	for geometry in accessories:
		_check(geometry.visible, "head accessory remains visible to the shadow renderer")
		var expected := (
			GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
			if first_person
			else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		)
		_check(geometry.cast_shadow == expected,
			"head accessory uses the correct camera and shadow mode")


func _collect_head_accessories(node: Node, result: Array[GeometryInstance3D]) -> void:
	var token := String(node.name).to_lower()
	if node is GeometryInstance3D and (
		token.contains("head")
		or token.contains("face")
		or token.contains("eye")
		or token.contains("hair")
		or token.contains("visor")
	):
		result.append(node as GeometryInstance3D)
	for child in node.get_children():
		_collect_head_accessories(child, result)


func _engine_report(viewer) -> Dictionary:
	var report: Dictionary = viewer.create_report()
	var host_report: Dictionary = viewer._host.create_report()
	return host_report.get("presenter", {}).get("engine", report)


# Looking down at the uniform lab floor. Compare with the unobstructed
# corner, excluding the HUD. A visible parent alone proves nothing.
func _check_body_frame(motion: String, frame: int) -> void:
	var image := get_root().get_texture().get_image()
	var floor_color := image.get_pixel(4, 4)
	var upper := 0
	var lower := 0
	var samples := 0
	for y in range(0, image.get_height(), 6):
		for x in range(0, image.get_width(), 6):
			samples += 1
			var color := image.get_pixel(x, y)
			if absf(color.r - floor_color.r) + absf(color.b - floor_color.b) < 0.10:
				continue
			if y < 0.4 * image.get_height():
				upper += 1
			else:
				lower += 1
	_check(lower > samples * 0.015, "%s frame %d shows body" % [motion, frame])
	_check(upper < samples * 0.01 and lower < samples * 0.45,
		"%s frame %d keeps head, neck and shoulders out of the upper view" % [motion, frame])


func _capture(label: String) -> void:
	var output_dir := ProjectSettings.globalize_path("res://artifacts/char1-viewmode")
	DirAccess.make_dir_recursive_absolute(output_dir)
	var screenshot: Image = get_root().get_texture().get_image()
	screenshot.save_png(output_dir.path_join(label + ".png"))


func _image_has_visible_shadow() -> bool:
	var image := get_root().get_texture().get_image()
	if image == null or image.is_empty():
		return false
	var floor := image.get_pixel(int(image.get_width() * 0.1), int(image.get_height() * 0.55))
	var floor_level := floor.r + floor.g + floor.b
	var dark_pixels := 0
	for y in range(int(image.get_height() * 0.60), int(image.get_height() * 0.75), 4):
		for x in range(int(image.get_width() * 0.30), int(image.get_width() * 0.55), 4):
			var color := image.get_pixel(x, y)
			if color.r + color.g + color.b < floor_level * 0.65:
				dark_pixels += 1
	return dark_pixels >= 100


func _image_has_visible_subject() -> bool:
	var image := get_root().get_texture().get_image()
	if image == null or image.is_empty():
		return false
	var background := image.get_pixel(4, 4)
	var visible_pixels := 0
	for y in range(image.get_height() / 4, image.get_height() * 3 / 4, 6):
		for x in range(image.get_width() / 3, image.get_width() * 2 / 3, 6):
			var color: Color = image.get_pixel(x, y)
			var distance := (
				absf(color.r - background.r)
				+ absf(color.g - background.g)
				+ absf(color.b - background.b)
			)
			if distance > 0.24:
				visible_pixels += 1
	return visible_pixels >= 12


func _check(condition: bool, message: String) -> void:
	assertions += 1
	if not condition:
		failures.append(message)


func _finish(viewer) -> void:
	if viewer != null:
		viewer.queue_free()
	if failures.is_empty():
		print("CHAR1 VIEWMODE: PASS (%d assertions, 0 failures)" % assertions)
		quit(0)
	else:
		for failure in failures:
			push_error("[CHAR1 viewmode] " + failure)
		print("CHAR1 VIEWMODE: FAIL (%d assertions, %d failures)" % [assertions, failures.size()])
		quit(1)
