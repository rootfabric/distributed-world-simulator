extends SceneTree
const Logging = preload("res://scripts/world/earth/earth_logging.gd")
const View = preload("res://scripts/world/earth/earth_logging_view.gd")
const Grove = Logging.Grove
const CELL := Vector2i(4,-12)


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	create_timer(45).timeout.connect(quit.bind(1))
	var server := Logging.new()
	root.add_child(server)
	var folder := OS.get_user_data_dir().path_join("wood-test-" + str(Time.get_ticks_usec()))
	assert(server.open(folder))
	var client := View.new()
	root.add_child(client)
	var grove := Grove.new()
	root.add_child(grove)
	grove.set_process(false)
	grove.bind(Grove.Soil.new())
	var origin: Vector3 = server.tree_at(CELL).pose.origin
	var home := origin + Vector3.BACK * 2.6
	var row := {"position":home,"transport_session_id":"test","orientation_yaw":0}
	var ground := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	shape.shape = BoxShape3D.new()
	shape.shape.size = Vector3(40,1,40)
	ground.add_child(shape)
	ground.position = origin - Vector3.UP * 0.5
	root.add_child(ground)
	server.update_players([home])
	await physics_frame
	await physics_frame
	for i in 2:
		var notice := server.act("a",row,-0.05,i+1,[],null,false)
		print(notice)
		assert(not notice.is_empty())
		assert(server.act("a",row,-0.05,i+1,[],null,false).is_empty())
		for change in server.changes:
			client.receive(grove,JSON.parse_string(JSON.stringify(change)))
		server.changes.clear()
		server.cooldown.clear()
	assert(server.falling.has(CELL) and client.pieces.size()==2)
	server.update_players([])
	assert(server.active.is_empty() and server.falling[CELL].freeze)
	var recovery := Logging.new()
	root.add_child(recovery)
	assert(recovery.open(folder))
	assert(recovery.falling[CELL].freeze)
	recovery.update_players([home])
	assert(recovery.falling[CELL].angular_velocity.length()>0.1)
	recovery.free()
	server.update_players([home])
	for i in 450:
		await physics_frame
	assert(server.falling.is_empty() and server.logs.size()==1)
	var late := View.new()
	root.add_child(late)
	for data in server.snapshot():
		late.receive(grove, JSON.parse_string(JSON.stringify(data)))
	assert(late.pieces.size()==2 and late.pieces.has("1"))
	var kg: float = server.logs[1].kg
	server.update_players([])
	assert(server.colliders.is_empty() and server.logs.size()==1)
	server.update_players([home])
	assert(server.colliders.size()==1)
	print(server.process_log(1,0,false))
	assert(server.logs.size()==2 and not server.logs.has(1))
	print(server.process_log(2,0,true))
	assert(server.logs.size()==9 and not server.logs.has(2))
	server.process_log(2,0,true)
	assert(server.logs.size()==9)
	var mass := server.sawdust
	for piece in server.logs.values():
		mass += piece.kg
	assert(is_equal_approx(kg,mass))
	for change in server.changes:
		client.receive(grove,JSON.parse_string(JSON.stringify(change)))
	assert(client.pieces.size()==10)
	var restored := Logging.new()
	root.add_child(restored)
	assert(restored.open(folder))
	assert(restored.logs == server.logs and restored.next_id == server.next_id)
	assert(restored.timber[CELL].cut == server.timber[CELL].cut)
	assert(restored.sawdust == server.sawdust)
	assert(restored.colliders.is_empty())
	restored.update_players([home])
	assert(restored.colliders.size()==9)
	assert(restored.obstacles(restored.builder._map).size()>9)
	DirAccess.remove_absolute(restored.filename)
	DirAccess.remove_absolute(folder)
	print("EARTH LOGGING PASS kg=",kg," accounted=",mass)
	quit()
