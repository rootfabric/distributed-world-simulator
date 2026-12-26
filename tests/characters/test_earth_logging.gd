extends SceneTree
const Logging = preload("res://scripts/world/earth/earth_logging.gd")
const View = preload("res://scripts/world/earth/earth_logging_view.gd")
const Grove = Logging.Grove
const CELL := Vector2i(4,-12)


class Ground:
	var map = Grove.Map.new()
	func trace(eye: Vector3, ray: Vector3, reach: float) -> Vector3:
		return eye + ray * reach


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
	var chart := Grove.Map.new()
	var trunk_height: float = server.active[CELL].get_child(0).shape.height
	assert(_has_trunk_box(server, chart))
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
	assert(server.active[CELL].get_child(0).shape.height < trunk_height)
	assert(_has_trunk_box(server, chart))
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
	server.colliders[1].transform = Transform3D(Basis(Vector3.RIGHT,PI/2),origin+Vector3(5,2,-2))
	server.logs[1].bark = Grove.BIRCH
	print(server.process_log(1,0,false))
	assert(server.logs.size()==2 and not server.logs.has(1))
	print(server.process_log(2,0,true))
	assert(server.logs.size()==9 and not server.logs.has(2))
	server.process_log(2,0,true)
	assert(server.logs.size()==9)
	for i in 300:
		await physics_frame
		if i % 4 == 0:
			server.update_players([home])
	for id in server.logs:
		assert(server.colliders[id] is RigidBody3D)
		var height: float = server.logs[id].at.origin.y - origin.y
		print(id," height ",height," sleeping ",server.colliders[id].sleeping)
		assert(height > 0 and height < 0.5)
	server.update_players([])
	assert(server.colliders.is_empty())
	var mass := server.sawdust
	for piece in server.logs.values():
		mass += piece.kg
	assert(is_equal_approx(kg,mass))
	for change in server.changes:
		client.receive(grove,JSON.parse_string(JSON.stringify(change)))
	assert(client.pieces.size()==10)
	assert(client.loose.size() == 9 and not client.loose.has("2"))
	for id in client.loose:
		var row_view: Dictionary = client.loose[id]
		var eye: Vector3 = row_view.at.origin + Vector3.UP * 1.5
		assert(not client.pickup_prompt(eye,Vector3.DOWN,INF).is_empty())
		assert(client.pickup_prompt(eye,Vector3.DOWN,0.01).is_empty())
		assert(client.pickup_prompt(eye + Vector3.UP * 5,Vector3.DOWN,INF).is_empty())
	var log_mesh: ArrayMesh = client.pieces["3"].mesh
	assert(log_mesh.get_surface_count()==2)
	assert(log_mesh.surface_get_material(0).albedo_texture == Grove.TEMPLATES[Grove.BIRCH].surface_get_material(0).albedo_texture)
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
	var soil := Ground.new()
	var cast := {"eye":origin + Vector3.RIGHT * 6 + Vector3.UP,"ray":Vector3.DOWN + Vector3.BACK,"limit":1.0}
	assert(restored.build_wall("a",cast,soil,[],{}) == "Нужно 40 л древесины")
	var expected: float = restored.logs[4].kg * 2
	assert(not restored.collect("a",4).is_empty())
	assert(is_equal_approx(restored.litres.a,expected))
	assert(restored.collect("b",4).is_empty() and not restored.litres.has("b"))
	expected += restored.logs[3].kg * 2
	assert(not restored.collect("a",3).is_empty())
	assert(is_equal_approx(restored.litres.a,expected))
	assert(restored.build_wall("a",cast,soil,[cast.eye+cast.ray],{}) == "Здесь стоит игрок")
	assert(is_equal_approx(restored.litres.a,expected))
	print(restored.build_wall("a",cast,soil,[],{}))
	assert(is_equal_approx(restored.litres.a,expected-40))
	var id := restored.next_id
	assert(restored.logs[id].wall and restored.collect("a",id).is_empty())
	await physics_frame
	await physics_frame
	assert(restored.build_wall("a",cast,soil,[],{}) == "Место занято")
	assert(is_equal_approx(restored.litres.a,expected-40))
	var loaded := Logging.new()
	root.add_child(loaded)
	assert(loaded.open(folder))
	assert(loaded.logs[id].wall and loaded.litres==restored.litres and not loaded.logs.has(4))
	loaded.update_players([home])
	var oak := loaded._add(Transform3D(Basis.IDENTITY,origin),1.0,30.0,"oak")
	assert(not loaded.collect("b",oak).is_empty())
	assert(is_equal_approx(loaded.litres.b,40.0))
	assert(loaded.inventory("b").kg == 30.0)
	assert(loaded.stock.b.oak == 30.0)
	assert(loaded.stock.a == restored.stock.a)
	assert(loaded._consume_panel("b") == 30.0)
	assert(loaded.inventory("b").kg == 0.0)
	print("LUMBER PASS litres=",expected," remainder=",loaded.litres.a)
	DirAccess.remove_absolute(restored.filename)
	DirAccess.remove_absolute(folder)
	print("EARTH LOGGING PASS kg=",kg," accounted=",mass)
	quit()


func _has_trunk_box(server: Logging, chart) -> bool:
	var body: StaticBody3D = server.active[CELL]
	var cylinder: CylinderShape3D = body.get_child(0).shape
	var center: Vector3 = chart.inverse(body.position)
	for box: AABB in server.obstacles(chart):
		if box.get_center().is_equal_approx(center):
			return is_equal_approx(box.size.y, cylinder.height) and is_equal_approx(box.size.x, 2*cylinder.radius + 0.5)
	return false
