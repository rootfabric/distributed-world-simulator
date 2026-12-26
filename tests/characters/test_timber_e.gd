extends SceneTree
const Logging = preload("res://scripts/world/earth/earth_logging.gd")

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	create_timer(10).timeout.connect(quit.bind(1))
	var server := Logging.new()
	root.add_child(server)
	var folder := OS.get_user_data_dir().path_join("wood-e-" + str(Time.get_ticks_usec()))
	assert(server.open(folder))
	server.update_players([Vector3.ZERO])
	var at := Transform3D(Basis(Vector3.BACK, PI / 2), Vector3(0, 1.65, -2))
	server._add(at, 1.0, 30.0, "oak")
	await physics_frame
	await physics_frame
	var row := {"position":Vector3.ZERO, "transport_session_id":"local", "orientation_yaw":0}
	var cut := server.act("a", row, 0, 1, [], null, false)
	print(cut)
	assert(server.logs.size() == 2)
	await physics_frame
	await physics_frame
	var result := server.act("a", row, 0, 2, [], null, false, "gather")
	print(result)
	assert(server.logs.size() == 1 and server.litres.a > 0)
	var litres: float = server.litres.a
	assert(server.act("a", row, 0, 2, [], null, false, "gather").is_empty())
	assert(server.logs.size() == 1 and server.litres.a == litres)
	DirAccess.remove_absolute(server.filename)
	DirAccess.remove_absolute(folder)
	print("TIMBER_E_AFTER_CHOP PASS")
	quit()
