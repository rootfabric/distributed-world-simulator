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
	check(world._surface.physics_interpolation_mode == Node.PHYSICS_INTERPOLATION_MODE_OFF, "terrain follows the render camera")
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
	check(camera.speed_mps() == 36.0, "start")
	camera.adjust_speed(-100)
	check(camera.speed_mps() > 0.0 and camera.speed_mps() < 1.0, "precision speed")
	camera.adjust_speed(100)
	check(camera.speed_mps() == Camera.MAX_SPEED, "max")
	camera.adjust_speed(-1)
	check(camera.speed_mps() < Camera.MAX_SPEED, "reverse at cap")
	var start := camera.transform
	var forward := -start.basis.z
	var wall := StaticBody3D.new()
	var collision := CollisionShape3D.new()
	collision.shape = BoxShape3D.new()
	wall.add_child(collision)
	wall.position = camera.position + forward * 2.0
	root.add_child(wall)
	await physics_frame
	camera.travel(Vector3.BACK * 2.0)
	var query := PhysicsPointQueryParameters3D.new()
	query.position = camera.global_position
	var space := camera.get_world_3d().direct_space_state
	check(not space.intersect_point(query).is_empty(), "inside solid wall")
	camera.travel(Vector3.FORWARD * 2.0)
	camera.travel(Vector3.BACK * 40.0)
	check(camera.clearance_m < -5.0, "cross terrain")
	check(camera.position.distance_to(start.origin + forward * 40.0) < 1e-6, "follow gaze")
	camera.travel(Vector3.FORWARD * 40.0)
	check(camera.position.distance_to(start.origin) < 1e-6, "back through terrain")

	# Joining two points on opposite sides of the globe must be a straight path.
	var center := anchor.affine_inverse() * Vector3.ZERO
	var to_center := start.basis.transposed() * (center - start.origin)
	to_center.z = -to_center.z
	camera.travel(to_center)
	check(camera.position.distance_to(center) < 1e-6, "reach center")
	check(absf(camera.clearance_m + world.get_planet_radius()) < 1e-6, "center readout")
	camera.travel(to_center)
	check(camera.position.distance_to(2.0 * center - start.origin) < 1e-6, "cross planet")
	check(camera.basis.is_equal_approx(start.basis), "no horizon rotation")

	camera.enter(body, eye, anchor, world)
	check(camera.speed_mps() == 36.0 and camera.clearance_m < 5.0, "re-entry")
	camera.travel(Vector3.UP * 99000000.0)
	check(camera.clearance_m > 66000000.0, "unbounded altitude")
	check(camera.basis.is_equal_approx(start.basis), "no automatic pitch")
	var climb := camera.position
	for i in 100:
		camera.travel(Vector3.BACK * 1000000.0)
	check(camera.position.distance_to(climb + forward * 100000000.0) < 1e-5, "no orbit")
	camera.turn(Vector2(600, -1400))
	var unrolled := camera.transform
	camera.roll(PI * 0.5)
	check(camera.basis.y.is_equal_approx(-unrolled.basis.x), "left bank around local gaze")
	check(camera.basis.z.is_equal_approx(unrolled.basis.z) and camera.position == unrolled.origin, "fixed gaze and position")
	camera.roll(-PI * 0.5)
	check(camera.transform.is_equal_approx(unrolled), "reverse bank")
	for i in 720:
		camera.roll(TAU / 720.0)
	check(camera.transform.is_equal_approx(unrolled), "continuous full roll")
	camera.roll(0.73)
	var turned := camera.transform
	check(absf(turned.basis.determinant() - 1.0) < 1e-8, "orthonormal")
	camera.travel(Vector3(3, 4, 5))
	var step := turned.basis.transposed() * (camera.position - turned.origin)
	check(step.distance_to(Vector3(3, 4, -5)) < 1e-6, "local controls after turn")
	check(body.position == Vector3.ZERO, "body parked")

	# On the far side a vertical gaze has no horizontal heading.
	body.position = center * 2.0
	eye.basis = Basis(Vector3.RIGHT, PI * 0.5)
	camera.enter(body, eye, anchor, world)
	check(camera.basis.is_finite() and camera.position.y < body.position.y, "far-side entry")
	print("EARTH_MVP_CAMERA ", "FAIL" if failed else "PASS")
	quit(int(failed))
