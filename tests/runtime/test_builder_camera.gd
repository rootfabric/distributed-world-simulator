extends SceneTree

const View = preload("res://scripts/runtime/networked_gameplay/planet_duo/build_view.gd")
var scene: Node3D
var failures := 0
var frames := 0
var states := {}

func check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		printerr("[FAIL] ", label)


func _initialize() -> void:
	call_deferred("_begin")

func _begin() -> void:
	scene = View.new()
	root.add_child(scene)
	root.size = Vector2i(800, 520)
	if not scene.setup("P1"):
		quit(1)
		return
	for p in ["P1","P2"]:
		states[p] = {"id":p, "owner":"A", "pos":Vector2(-7.2, -1 if p=="P1" else 1), "seq":1,
			"epoch":1, "cargo":"SOURCE", "phase":"LOAD", "layout":0, "online":true, "free_away":false,
			"source_x":-9.0, "ship_x":0.0, "direction":1, "target":Vector2(-9,1), "scrap":36,
			"kits":0,"placed":[],"loose":[],"notice":"","interact":false}

func _process(delta: float) -> bool:
	if states.is_empty():
		return false
	frames += 1
	if frames % 20 == 1:
		scene.set_camera_mode(not scene.first_person,false)
	for s in states.values():
		s.seq += 1
		s.pos.x = -7.2 + 0.1 * sin(frames/25.0)
	var solo := frames in [12, 32, 52, 72]
	states.P1.partner_online = frames != 32
	scene.building = not solo
	scene.present({"P1":states.P1} if solo else states,delta,false)
	if solo:
		check(not scene.avatars.P2.visible and not scene.tags.P2.visible, "out of interest")
		check(not scene.shown.has("P2"), "forget hidden position")
		var label := "вне видимости" if states.P1.partner_online else "вышел"
		check(label in scene._notice.text, "distinguish hidden from disconnected")
	if frames % 20 == 15:
		var first := frames % 40 == 15
		check(scene.first_person == first, "camera mode")
		check(scene.avatars.P1.visible != first and scene.tags.P1.visible != first, "local model")
		check(scene.avatars.P2.visible and scene.tags.P2.visible, "other player")
		check(not scene.camera.is_physics_interpolated_and_enabled(), "render-time camera")
		check(scene._plan.cell == Vector2i(-7, -5 if first else -3), "projected tile")
		scene._queue(false)
		check(scene.consume_placement().get("spec") == scene._plan, "preview matches command")
	if frames >= 80:
		print("Builder camera: 36 assertions, %d failures" % failures)
		quit(int(failures != 0))
	return false
