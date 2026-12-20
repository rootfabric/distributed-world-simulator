extends SceneTree

const View = preload("res://scripts/runtime/networked_gameplay/planet_duo/build_view.gd")
var scene: Node3D
var assertions := 0
var failures := 0
var frames := 0
var states := {}

func check(ok: bool, label: String) -> void:
	assertions += 1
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
	if frames == 17:
		# At minimum building range the roof is in reach at 5 m,
		# but its only support on the far edge lies 6 m away.
		states.P1.pos = Vector2(-10,-1)
		scene.shown.P1 = states.P1.pos
		scene.selected = 4
		scene.pitch = -atan(1.64 / 5.0)
		scene.heading = -PI / 2
	elif frames == 18:
		scene.shown.P1 = states.P1.pos
		scene.selected = 0
		scene.pitch = -0.38
		scene.heading = 0
	var solo := frames in [12, 32, 52, 72]
	states.P1.partner_online = frames != 32
	scene.building = not solo
	var show_objects := frames in [7,27,47,67]
	var mine: Dictionary = states.P1
	mine.ship_visible = show_objects
	mine.containers = {}
	mine.loose = []
	mine.placed = []
	if show_objects:
		mine.containers["container/west/-1"] = {"pos":Vector2(-9.78,-1),"deck":false}
		mine.loose.append({"pos":Vector2(-9,-2),"kind":"scrap","id":10,"deck":false})
		mine.placed.append({"pos":Vector2(-5,-2),"kind":"wall","id":11,"deck":false,
			"plan":{"cell":Vector2i(-5,-1),"piece":"wall","turn":0,"deck":false}})
	var actors: Dictionary = {"P1":mine} if solo else states.duplicate()
	if frames in [9,10]:
		var guest: Dictionary = states.P2.duplicate()
		guest.merge({"id":"P3", "cargo":"HELD", "pos":mine.pos + Vector2.LEFT},true)
		actors.P3 = guest
		if frames == 10:
			actors.erase("P2")
	scene.present(actors,delta,false)
	if frames in [9,10]:
		check(scene.companion == "P3" and scene.avatars.P3.visible, "nearest actor")
		check(scene._cells.P3.visible and scene.tags.P3.visible, "guest presentation")
	if frames == 11:
		check(scene.companion == "P2" and not scene.avatars.has("P3"), "guest left")
		check(not scene._cells.has("P3") and not scene.tags.has("P3"), "guest cleanup")
	if frames == 17:
		check(scene._plan.cell == Vector2i(-5,-1) and scene._plan.piece == "roof", "roof aim")
		scene._queue(false)
		check(scene.consume_placement().get("spec") == scene._plan, "let server resolve distant support")
	if show_objects or frames in [8,28,48,68]:
		check(scene._ship.visible == show_objects, "ferry interest")
		check(scene._containers.size() == int(show_objects), "container interest")
		check(scene._built.size() == int(show_objects), "building interest")
		check(scene._items.size() == int(show_objects), "loose item interest")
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
		print("Builder camera: %d assertions, %d failures" % [assertions,failures])
		quit(int(failures != 0))
	return false
