extends SceneTree
const Authority = preload("res://scripts/world/planetary/streaming/surface_authority.gd")
const Host = preload("res://scripts/world/planetary/streaming/mvp_host.gd")
const Logging = preload("res://scripts/world/earth/earth_logging.gd")
const View = preload("res://scripts/world/earth/earth_logging_view.gd")
const Replica = preload("res://scripts/world/planetary/streaming/surface_replica.gd")


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	var server := Authority.new()
	root.add_child(server)
	var host := Host.new()
	host.surface = server
	var profile := Authority.Worker.Layers.earth_overlay("drain 20260726")
	assert(server.setup(profile, ""))
	var eye := server.floor_at(Authority.Body.direction(62.4,94.7))
	var replica := Replica.new()
	root.add_child(replica)
	replica.flight_mode = true
	assert(replica.setup())
	for i in 1200:
		var now := Time.get_ticks_msec()
		server.landscape("test",eye,Vector3.ZERO,now)
		server.tick(now)
		var msg := server.pull("test")
		if not msg.is_empty():
			var receipt := replica.receive(msg)
			if not receipt.is_empty():
				assert(server.acknowledge("test", receipt))
				if receipt.key.w == Authority.Worker.GROVE:
					break
		await physics_frame
	assert(replica.wanted.size() == 98)
	var logbook := Logging.new()
	root.add_child(logbook)
	logbook.planet_source = host.nearby_trunks
	var chart := logbook.builder._map
	var local := chart.CENTER + chart.anchor.transposed() * eye
	logbook.update_players([local])
	assert(not logbook.active.is_empty())
	assert(not logbook.obstacles(chart).is_empty())
	await physics_frame
	await physics_frame
	var cell: Vector2i = logbook.active.keys()[0]
	var tree := logbook.tree_at(cell)
	var pose: Transform3D = tree.pose
	var up := chart.anchor * (pose.origin - chart.CENTER).normalized()
	var lat := rad_to_deg(asin(up.y))
	var lon := rad_to_deg(atan2(-up.z,up.x))
	print("TARGET ",cell, " ",lat - rad_to_deg(2.0/chart.SEA_R)," ",lon)
	var axes := pose.basis.orthonormalized()
	var start := pose.origin + axes.y + axes.z * 1.4
	var hits := 0
	while not logbook.falling.has(cell) and hits < 100:
		var hit := logbook.strike(start, -axes.z)
		assert(hit.get("cell") == cell)
		hits += 1
	assert(logbook.falling.has(cell))
	assert(logbook.active[cell].get_meta("half_height") < 1.0)
	var packet := logbook.tree_packet(cell)
	var view := View.new()
	root.add_child(view)
	view.receive(null, packet)
	assert(view.pieces.has(packet.id + "/root"))
	replica.replace_tree(cell)
	var folder := "user://planet-timber-test-" + str(Time.get_ticks_usec())
	assert(DirAccess.make_dir_recursive_absolute(folder) == OK)
	logbook.filename = folder.path_join("earth-timber-v1.bin")
	logbook.save()
	var restored := Logging.new()
	root.add_child(restored)
	assert(restored.open(folder))
	assert(restored.timber[cell].cut == logbook.timber[cell].cut)
	assert(restored.tree_at(cell).pose.origin.distance_to(pose.origin) < .001)
	DirAccess.remove_absolute(logbook.filename)
	DirAccess.remove_absolute(folder)
	print("EARTH_TIMBER_PASS pages=",replica.wanted.size()," nearby=",logbook.active.size()," hits=",hits)
	host.free()
	quit()
