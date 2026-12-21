extends SceneTree

const Earth = preload("res://scripts/world/earth/earth_flight_world.gd")
const Camera = preload("res://scripts/world/earth/earth_mvp_free_camera.gd")
const Projector = preload("res://scripts/app/earth_surface_render_projector.gd")
var failed := false


func _initialize() -> void:
	_test.call_deferred()


func check(valid: bool, label: String) -> void:
	if not valid and not failed:
		push_error(label)
		failed = true


func _test() -> void:
	var world := Earth.new()
	world.render_enabled = false
	root.add_child(world)
	check(world.setup(), "world")
	var anchor := Projector.create_surface_anchor(world.get_surface_anchor())
	var eye := Camera3D.new()
	var body := Node3D.new()
	var camera := Camera.new()
	root.add_child(eye)
	root.add_child(body)
	var frame := Node3D.new()
	root.add_child(frame)
	frame.add_child(camera)
	if not InputMap.has_action("boost"):
		InputMap.add_action("boost")
	camera.enter(body, eye, anchor, world)
	check(camera.speed_mps() == 9.0, "start")
	camera.adjust_speed(-100)
	check(camera.speed_mps() > 0.0 and camera.speed_mps() < 1.0, "precision speed")
	camera.adjust_speed(100)
	check(camera.speed_mps() == Camera.MAX_SPEED, "max")
	camera.adjust_speed(-1)
	check(camera.speed_mps() < Camera.MAX_SPEED, "reverse at cap")
	camera.travel(Vector3.UP * 12000000.0)
	var start := camera.transform
	var radius := (anchor * camera.position).length()
	for i in range(1, 721):
		camera.travel(Vector3.BACK * (TAU * radius / 720.0))
		var pos := anchor * camera.position
		check(absf(pos.length() - radius) < 0.001, "orbit radius")
		check(camera.basis.is_finite() and absf(camera.basis.determinant()-1.0)<1e-8, "frame")
		check((anchor.basis * camera.basis.z).dot(pos.normalized()) > 0.999999, "nadir")
		if i == 360:
			check((pos + anchor * start.origin).length() < 0.001, "antipode")
	check(camera.position.distance_to(start.origin) < 0.001, "full orbit")
	check(camera.basis.is_equal_approx(start.basis), "heading after full orbit")
	camera.travel(Vector3.DOWN * 90000000.0)
	check(camera.clearance_m >= 0.999, "terrain floor")
	camera.enter(body, eye, anchor, world)
	check(camera.speed_mps() == 9.0 and camera.clearance_m < 5.0, "re-entry")
	camera.turn(Vector2(600, -400))
	camera.travel(Vector3.UP * 99000000.0)
	check(camera.clearance_m <= Camera.LIMIT, "maximum altitude")
	check(body.position == Vector3.ZERO, "body parked")
	print("EARTH_MVP_CAMERA ", "FAIL" if failed else "PASS")
	quit(int(failed))
