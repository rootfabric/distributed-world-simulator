extends "res://tests/research/earth_flight/test_earth_fabric_space.gd"


func run() -> void:
	root.add_child(server)
	server.setup(true)
	server.bind_terrain(soil)
	server.enable_objects()
	Buildings.Movement.earth_floor = soil
	var space = server.objects
	var speeds := []
	for cargo in [0.0, 24.0, 0.0]:
		space.reconcile({CRATE:{"at":Transform3D(Basis.IDENTITY, Vector3(-5,50,-7)),
			"key":"crate", "launch":0, "extra_kg":cargo}})
		var body: RigidBody3D = space.bodies[CRATE].body
		body.linear_velocity = Vector3.ZERO
		body.sleeping = false
		await physics_frame
		await physics_frame
		for tick in 10:
			body.apply_central_force(Vector3.RIGHT * 28.0)
			await physics_frame
		speeds.append(body.linear_velocity.x)
		space.reconcile({})
		await physics_frame
	print("28 N for 10 frames, dry / loaded / dry m/s ", speeds)
	check(speeds[1] > 0 and absf(speeds[0] / speeds[1] - 7.0) < 0.01, "inverse mass")
	check(is_equal_approx(speeds[0], speeds[2]), "unloaded speed")
	server.free()
	quit(int(failed))
