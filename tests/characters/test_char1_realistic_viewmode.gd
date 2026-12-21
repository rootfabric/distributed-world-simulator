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
	viewer.toggle_view_mode()
	_check(
		bool(viewer.create_report().get("local_body_visible", false)),
		"real Quaternius body visible after hot-swap and return to third-person"
	)
	_finish(viewer)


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
	_check(upper < samples * 0.06 and lower < samples * 0.45,
		"%s frame %d leaves room to see ground" % [motion, frame])


func _capture(label: String) -> void:
	var output_dir := ProjectSettings.globalize_path("res://artifacts/char1-viewmode")
	DirAccess.make_dir_recursive_absolute(output_dir)
	var screenshot: Image = get_root().get_texture().get_image()
	screenshot.save_png(output_dir.path_join(label + ".png"))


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
