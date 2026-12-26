extends SceneTree
const Authority = preload("res://scripts/world/planetary/streaming/surface_authority.gd")
const Host = preload("res://scripts/world/planetary/streaming/mvp_host.gd")
const Logging = preload("res://scripts/world/earth/earth_logging.gd")
const View = preload("res://scripts/world/earth/earth_logging_view.gd")
const Replica = preload("res://scripts/world/planetary/streaming/surface_replica.gd")


func _initialize() -> void:
	run.call_deferred()


func check_edges() -> void:
	const Flight = preload("res://scripts/world/planetary/streaming/mvp_view.gd")
	var offsets := PackedFloat32Array()
	for i in 33*33:
		offsets.append(i)
	for face in 6:
		for side in [-1,1]:
			for along_u in [true,false]:
				var border := 0 if side < 0 else 127
				var page := Vector3i(face,border,64) if along_u else Vector3i(face,64,border)
				var seen := {}
				for i in range(-3,4):
					for j in range(-3,4):
						var other := Authority.fold_page(page+Vector3i(0,i,j),7)
						assert(Authority.Body.center(other,7) != Vector3.ZERO)
						seen[other] = true
				assert(seen.size() == 49)
				var step := Vector3i(0,side,0) if along_u else Vector3i(0,0,side)
				var folded := Authority.fold_page(page+step,7)
				var image := Flight.page_image(offsets,face,folded.x)
				var x := 0 if side > 0 else 32
				var value := int(image.get_pixel(x if along_u else 16,16 if along_u else x).r)
				var edge := 32 if face % 2 == 0 else 0
				assert(value == (edge*33+16 if along_u else 16*33+edge))


func run() -> void:
	check_edges()
	var server := Authority.new()
	root.add_child(server)
	var host := Host.new()
	host.surface = server
	var profile := Authority.Worker.Layers.earth_overlay("drain 20260726")
	assert(server.setup(profile, ""))
	var seam := Authority.Body.direction(0,45)
	server.nearby_trunks(seam, 0)
	var faces := {}
	for key in server._trunk_interest:
		faces[key.x] = true
	assert(faces.size() == 2 and server._trunk_interest.size() == 9)
	server.tick(2000)
	assert(server._trunk_interest.is_empty())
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
