extends SceneTree

const Soil = preload("res://scripts/world/earth/earth_excavation.gd")
const Ground = preload("res://scripts/world/earth/earth_terrain_collider.gd")
const Relief = Soil.Relief


func _initialize() -> void:
	call_deferred("_check")


# A steep but smooth plane should fail even when the seed changes absolute
# elevation. Measure residual relief against a two-metre chord on a slope.
func _local_roughness(chart, xy: Vector2) -> float:
	var energy := 0.
	var count := 0
	for z in range(-32,33,2):
		var previous := 0.
		var older := 0.
		for x in range(-32,33):
			var h: float = chart.point(xy.x+x,0,xy.y+z).y
			if x >= -30:
				energy += (previous - .5*(older+h)) ** 2
				count += 1
			older = previous
			previous = h
	return sqrt(energy / count)


func _check_forest(soil: Soil, folder: String) -> void:
	const Logging = preload("res://scripts/world/earth/earth_logging.gd")
	const View = preload("res://scripts/world/earth/earth_logging_view.gd")
	var server := Logging.new()
	var view := View.new()
	var grove := Logging.Grove.new()
	root.add_child(server)
	root.add_child(grove)
	grove.set_process(false)
	grove.bind(soil)
	soil.surface_changed.connect(server.set_surface)
	var cell := Vector2i(55,0)
	while server.tree_at(cell).is_empty() and cell.y < 60:
		cell.y += 1
	var initial: Vector3 = server.tree_at(cell).pose.origin
	server.focus([initial])
	assert(server.active.has(cell))
	assert(soil.switch_surface("rock 77").is_empty())
	assert(server.active.is_empty())
	var tree := server.tree_at(cell)
	var point: Vector3 = tree.pose.origin
	assert(point.distance_to(initial) > .1 and absf(soil.distance(point)) < .001)
	server.focus([point])
	assert(server.active.has(cell))
	server.timber[cell] = Logging.Timber.new(tree)
	server.timber[cell].strike(server.timber[cell].step, 1e8)
	assert(server.timber[cell].cut > 0)
	var contacts := []
	server.add_surface_contacts(contacts)
	assert(contacts.has(point))
	view.receive(grove,server.tree_packet(cell))
	assert(grove.removed_trees.has(point))
	assert(server.open(folder))
	var id := server._add(Transform3D(Basis.IDENTITY,point),1.,30.,"oak")
	server._fall(cell,tree.pose,server.timber[cell],Vector3.RIGHT)
	var relative := soil.map.inverse(server.falling[cell].position)
	server.save()
	var restarted := Logging.new()
	root.add_child(restarted)
	assert(restarted.open(folder))
	assert(restarted.logs[id].at.origin.distance_to(initial) < .001)
	assert(restarted.builder._map.inverse(restarted.falling[cell].position).distance_to(relative) < .001)
	restarted.free()
	# Files written before the introduction of profiles used base elevation.
	var base := Logging.Grove.Map.new()
	base.relief = Relief.new("base 0")
	var file := FileAccess.open(server.filename,FileAccess.READ)
	var legacy: Dictionary = file.get_var(false)
	file.close()
	legacy.erase("surface")
	legacy.trees.clear()
	var coord := soil.map.inverse(point)
	legacy.logs[id].at.origin = base.point(coord.x,0.,coord.z)
	file = FileAccess.open(server.filename,FileAccess.WRITE)
	file.store_var(legacy,false)
	file.close()
	var migrated := Logging.new()
	assert(migrated.open(folder))
	assert(migrated.logs[id].at.origin.distance_to(initial) < .001)
	migrated.free()
	print("FOREST SURFACE PASS ", cell, " shift ", point.distance_to(initial))
	server.free()
	view.free()
	grove.free()
	assert(soil.switch_surface(Relief.DEFAULT).is_empty())


func _check() -> void:
	var soil := Soil.new()
	var folder := ProjectSettings.globalize_path("res://artifacts/relief-test-%s" % Time.get_ticks_usec())
	assert(soil.open(folder))
	_check_forest(soil,folder + "-timber")
	for bad in ["base 1","rock 09","rock -1","drain 2147483648","../ 3","drain +8","drain 8 foo"]:
		assert(not Relief.valid(bad))
	var chart = soil.map
	var p: Vector3 = chart.point(500,0,0)
	var spot: Vector2 = chart.geographic(46.584031766,8.02379994)
	var relief := _local_roughness(chart,spot)
	var feet_on_rock: Vector3 = chart.point(spot.x,0,spot.y)
	var local_up: Vector3 = chart.basis(spot.x,spot.y).y
	var contact := soil.trace(feet_on_rock + local_up, -local_up, 2.)
	assert(contact.distance_to(feet_on_rock) < .001)
	assert(soil.switch_surface("base 0").is_empty())
	var baseline := _local_roughness(chart,spot)
	assert(soil.switch_surface(Relief.DEFAULT).is_empty())
	print("RMS over 2m chord, base ",baseline," relief ",relief)
	assert(relief > maxf(.075,baseline*3.))
	assert(feet_on_rock.distance_to(chart.point(spot.x,0,spot.y)) < .0001)
	var t := Time.get_ticks_usec()
	var ground := Ground.new()
	root.add_child(ground)
	ground.setup()
	var count := ground.get_child_count()
	ground.focus_bodies([p,chart.point(-410,0,260)],soil)
	assert(ground.get_child_count() > count)
	var active := ground.get_child_count() - count
	ground.focus_bodies([],soil)
	assert(ground.get_child_count() == count)
	print("Active body shapes ",active," in ",(Time.get_ticks_usec()-t)/1000.," ms")

	for key in ["rock 77","base 0",Relief.DEFAULT]:
		assert(soil.switch_surface(key).is_empty())
		assert(chart.point(0,0,0).length() < .0001)
		for xy in [Vector2(500,0), Vector2(12000000,900), chart.geographic(89.99,32),
				chart.geographic(43.81,134.14),chart.geographic(-49.,-179.999)]:
			var feet: Vector3 = chart.point(xy.x,0,xy.y)
			assert(absf(soil.distance(feet)) < .0001)
			assert(chart.inverse(feet).distance_to(Vector3(xy.x,0,xy.y)) < .001)
		if key == "rock 77":
			assert(p.distance_to(chart.point(500,0,0)) > .1)
	assert(p.distance_to(chart.point(500,0,0)) < .00001)
	assert(soil.focus([p]) != "error")
	soil.rebuilt.connect(func(updated): ground.rebuild(updated, soil.tiles), CONNECT_ONE_SHOT)
	ground.focus_bodies([p],soil)
	assert(not ground._patches.is_empty())
	var packet := soil.dig("a",{"position":{"x":500.,"y":0.,"z":0.},
		"transport_session_id":"local","orientation_yaw":0.},-1.4,1)
	assert(packet.get("mode") == "cut")
	ground.focus_bodies([p],soil)
	assert(ground._patches.is_empty() and not ground._outer.is_empty())
	ground.focus_bodies([],soil)
	assert(ground.get_child_count() == count)
	var digest := soil.checksum
	assert(not digest.is_empty() and soil.distance(p) > .5)
	var q := Vector3i((p / Soil.Field.FINE).round())
	var observer := Soil.new()
	var previous := observer.field.sample(q)
	assert(soil.switch_surface("drain 444").is_empty())
	for frame in soil.join_frames():
		assert(observer.receive(frame))
	var fresh := Soil.new()
	assert(fresh.open("", "drain 444"))
	var expected := fresh.field.sample(q)
	print("Density before ", previous, " expected ", expected,
		" server ", soil.field.sample(q), " peer ", observer.field.sample(q))
	assert(absf(expected - previous) > .1)
	assert(soil.field.sample(q) == expected and observer.field.sample(q) == expected)
	assert(soil.focus([p]) != "error" and soil.revision == 0 and soil.checksum == "")
	assert(soil.switch_surface(Relief.DEFAULT).is_empty())
	assert(soil.focus([p]) == "changed" and soil.checksum == digest)
	var peer := Soil.new()
	peer.map.relief = Relief.new("base 0")
	for frame in soil.join_frames():
		assert(peer.receive(frame))
	assert(peer.map.relief.key == Relief.DEFAULT and peer.checksum == digest)
	var restored := Soil.new()
	assert(restored.open(folder))
	assert(restored.focus([p]) == "changed" and restored.checksum == digest)
	assert(restored.store.append(Vector3.ZERO))
	assert(restored.switch_surface("rock 878") == "PAD_EDITED")
	ground.free()
	print("EARTH_RELIEF_PASS ",digest)
	quit()
