extends SceneTree
const Server = preload("res://scripts/world/planetary/streaming/surface_authority.gd")
const Client = preload("res://scripts/world/planetary/streaming/surface_replica.gd")
const Worker = Server.Worker
var failures := 0
var server: Server
var viewer: Client
var up := Worker.Layers.Generator.direction(62.4, 94.7)
var point: Vector3
var directory := "user://planet8-test-" + str(OS.get_process_id()) + "-" + str(Time.get_ticks_usec())
var timings := []


func check(ok: bool, what: String) -> void:
	if not ok:
		push_error(what)
		failures += 1


func _initialize() -> void:
	call_deferred("run")


func launch(profile: Dictionary) -> void:
	server = Server.new()
	viewer = Client.new()
	root.add_child(server)
	root.add_child(viewer)
	check(server.setup(profile, directory) and viewer.setup(), "init")
	point = server.floor_at(up)


func transfer(id: String, recipient: Client) -> void:
	var frame := server.pull(id)
	if not frame.is_empty():
		check(frame.get("part", PackedByteArray()).size() <= Server.CHUNK, "packet size")
		var receipt := recipient.receive(frame)
		if not receipt.is_empty():
			check(server.acknowledge(id, receipt), "receipt")


func settle(id: String, player: bool) -> bool:
	var start := Time.get_ticks_msec()
	while Time.get_ticks_msec() - start < 25000:
		var now := Time.get_ticks_msec()
		var before := Time.get_ticks_usec()
		server.observe(id, player, point + up * 80, -up * 25, now)
		server.tick(now)
		timings.append(Time.get_ticks_usec() - before)
		transfer(id, viewer)
		if viewer.active.size() == 29 and (not player or server.ready_for(id)):
			print("READY ", id, " ms=", now - start, " ", server.stats)
			return true
		await physics_frame
	return false


func run() -> void:
	var profiles: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(Worker.Layers.PROFILES))
	launch(profiles.earth)
	var now := Time.get_ticks_msec()
	check(server.predict(point + up * 300, -up * 10).is_empty(), "far slow")
	check(not server.predict(point + up * 300, -up * 100).is_empty(), "fast approach")
	var east := up.cross(Vector3.UP).normalized()
	var angled := server.predict(point + up * 120, east * 20 - up * 40)
	check(angled.landing.distance_to(point) > 40, "lateral prediction")
	check(server.predict(Vector3.INF, Vector3.ZERO).is_empty(), "invalid observer")
	server.observe("camera2", false, point, Vector3.ZERO, now)
	server.observe("camera", false, point, Vector3.ZERO, now)
	server.tick(now)
	check(server._wanted.size() == 29, "deduplicate")
	server.release("camera2")
	check(await settle("camera", false), "cold build")
	check(server._physics.is_empty() and not server.ready_for("camera"), "no spectator physics")
	check(server.stats.built == 29 and server.stats.errors == 0, "build once")
	var version := server.scope
	var old := viewer.active.size()
	var sent: int = server.stats.sent
	for i in 3:
		transfer("camera", viewer)
	check(server.stats.sent == sent, "no repeat")
	viewer.clear_view()
	check(await settle("player", true), "hot cache")
	check(server.stats.reuse >= old and server.stats.built == 29, "warm reuse")
	var ray := PhysicsRayQueryParameters3D.create(point + up, point - up)
	var hit := server.get_world_3d().direct_space_state.intersect_ray(ray)
	check(server.can_land("player") and not hit.is_empty() and hit.position.distance_to(point) < 0.2, "actual support")
	viewer.set_detail(true)
	check(viewer.detail, "fine window complete")
	now = Time.get_ticks_msec()
	var glide := server.observe("player", true, point + up * 6, east * 90 - up * 2, now)
	var level := Worker.Plants.level(server.body)
	var here := Server.Body.address(point, level)
	var there := Server.Body.address(glide.landing, level)
	check(here != there, "crossing fixture")
	var current := Vector4i(here.x, here.y, here.z, Worker.GROVE)
	var future := Vector4i(there.x, there.y, there.z, Worker.GROVE)
	check(server.views.player.support.has(current) and server.views.player.wanted.has(future), "both page owners")
	transfer("player", viewer)
	var overview := Vector4i(here.x, here.y, here.z, Worker.OVERVIEW)
	check(not viewer.detail and viewer.active[overview].visible, "overview until incoming window ready")
	var obstacle: StaticBody3D = server._physics[current].node
	check(obstacle.get_child_count() > 0, "interactive obstacles")
	server.tick(now + Server.TTL_MS + 1)
	check(not server._physics.is_empty() and server.views.is_empty(), "grace")
	server.tick(now + Server.TTL_MS + Server.GRACE_MS + 1, 50000)
	check(server._physics.is_empty(), "retire")
	transfer("player", viewer)
	check(viewer.active.is_empty(), "withdraw expired view")
	server.free()
	viewer.free()
	launch(profiles.earth)
	check(await settle("again", true), "restart")
	check(server.stats.disk == 29 and server.stats.built == 0, "disk reuse")
	var v := Worker.Volume.new(server.body)
	check(v.focus(point) and not v.dig(point - up * 0.2).is_empty(), "excavate")
	now = Time.get_ticks_msec()
	var next := server.floor_at((point + east * 350).normalized())
	server.observe("again", true, next, Vector3.ZERO, now)
	server.tick(now)
	check(server.set_snapshot(v.snapshot()) and version != server.scope, "version")
	check(not server.ready_for("again") and server._physics.is_empty(), "no stale support")
	check(await settle("again", true), "rebuild after edit")
	check(server.stats.stale > 0, "discard old revision in flight")
	var after := server.get_world_3d().direct_space_state.intersect_ray(ray)
	check(after.is_empty() and not server.can_land("again"), "old floor removed")
	server.free()
	viewer.free()
	for id in ["moon", "test_satellite", "test_planet"]:
		launch(profiles[id])
		check(await settle(id, true), "body " + id)
		server.free()
		viewer.free()
	timings.sort()
	print("SCHEDULER_US median=", timings[timings.size() >> 1], " p99=", timings[floori(0.99 * timings.size())], " max=", timings.back())
	var dir := DirAccess.open(directory)
	if dir != null:
		for file in dir.get_files():
			if file.ends_with(".bin"):
				dir.remove(file)
		DirAccess.remove_absolute(directory)
	if failures == 0:
		print("PLANET_STREAMING_PASS")
	quit(int(failures > 0))
