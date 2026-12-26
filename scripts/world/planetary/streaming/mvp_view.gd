extends Node3D
const Link = preload("surface_link.gd")
const Replica = preload("surface_replica.gd")
const Worker = Replica.Worker
const Chart = preload("res://scripts/world/earth/earth_voxel_map.gd")
var socket := StreamPeerTCP.new()
var link: Link
var replica := Replica.new()
var region := Vector4.ZERO
var atlas := Image.create(97,97,false,Image.FORMAT_RGF)
var texture: ImageTexture
var last_eye := Vector3.ZERO
var last_sent := 0
var initial := true
var token: String
var running := false
var start := 0
var dirty := false
var first_ms := -1
var trees_ms := -1
var full_ms := -1
var align_camera := false
var previous_us := 0
var frames := []
var publish_us := 0
var count := 0


func _ready() -> void:
	var args := OS.get_environment("DWS_PLANET_VIEW").split(",")
	token = args[1]
	replica.flight_mode = true
	add_child(replica)
	if not replica.setup() or socket.connect_to_host("127.0.0.1", int(args[0])) != OK:
		push_error("Planet preview connection failed")


func report() -> Dictionary:
	var ordered := frames.duplicate()
	ordered.sort()
	return {"started_ms": start, "pages": replica.active.size(), "wanted": replica.wanted.size(), "instances": count,
		"first_ms": first_ms, "plants_ms": trees_ms, "full_ms": full_ms, "publish_peak_us": publish_us,
		"frames": frames.size(), "frame_p99_ms": ordered[floori(ordered.size() * 0.99)] if not ordered.is_empty() else 0}


func _reset(now: int) -> void:
	start = now
	align_camera = true
	frames.clear()
	previous_us = 0
	publish_us = 0
	count = 0
	first_ms = -1
	trees_ms = -1
	full_ms = -1


func update_view(app) -> void:
	if app._flight == null or not is_instance_valid(app.char1_avatar_presentation):
		return
	if link == null:
		socket.poll()
		if socket.get_status() != StreamPeerTCP.STATUS_CONNECTED:
			return
		link = Link.new(socket)
		link.send({"hello": token})
	if initial:
		initial = false
		var args: Array[String] = ["earth","62.4","94.7","48"]
		app._command_free_camera(args)
	var now := Time.get_ticks_msec()
	var camera = app._flight
	var eye: Vector3 = app._range.anchor * camera.position
	var active: bool = app._mvp_spectator_enabled and not app._camera_moon and absf(camera.clearance_m) < 2000 and camera.position.length() > 4000
	var surface = app.earth_world._surface
	var ground: ShaderMaterial = surface.terrain.material_override
	if not link.flush() and link.failed:
		active = false
	var teleported := last_eye.distance_to(eye) > 500
	if active and (not running or teleported):
		_reset(now)
		running = true
		last_sent = 0
		transform = app._range.anchor.affine_inverse()
	if not active and running:
		running = false
		if link.flush():
			link.send({"leave": true})
		region = Vector4.ZERO
		ground.set_shader_parameter("planet_region", region)
	if active and frames.size() < 1800:
		var stamp := Time.get_ticks_usec()
		if previous_us > 0:
			frames.append((stamp - previous_us) / 1000.0)
		previous_us = stamp
	if now - last_sent >= (180 if active else 2000) and link.flush():
		var velocity := Vector3.ZERO if last_sent == 0 or teleported else (eye - last_eye) * (1000.0 / (now - last_sent))
		link.send({"eye":eye, "velocity":velocity} if active else {"leave":true})
		last_eye = eye
		last_sent = now
	var before := Time.get_ticks_usec()
	for i in 4:
		if not link.flush():
			break
		var msg := link.read()
		if msg.is_empty():
			break
		var receipt := replica.receive(msg)
		if msg.has("keys"):
			dirty = true
		if not receipt.is_empty():
			link.send(receipt)
			if receipt.key.w == Worker.OVERVIEW:
				dirty = true
			if receipt.key.w == Worker.GROVE and trees_ms < 0 and replica.active[receipt.key].get_child_count() > 0:
				trees_ms = now - start
		if Time.get_ticks_usec() - before > 2200:
			break
	if active and dirty:
		_upload(ground, eye)
		dirty = false
	var cell := Worker.Layers.Generator.address(eye, _level())
	var present := replica.active.has(Vector4i(cell.x, cell.y, cell.z, Worker.OVERVIEW))
	if active and present and region.w > 0:
		var axis := cell.x >> 1
		var uv := Vector2(eye[(axis+1)%3], eye[(axis+2)%3]) / absf(eye[axis])
		var pixel := ((uv + Vector2.ONE) * (0.5 * region.w) - Vector2(region.y, region.z)) * 32.0
		var index := Vector2i(pixel.round())
		if Rect2i(0, 0, 97, 97).has_point(index) and atlas.get_pixelv(index).g > 0:
			var distance := eye.length() - Chart.RADIUS - maxf(atlas.get_pixelv(index).r, 0.0)
			if align_camera:
				align_camera = false
				var correction: Vector3 = eye.normalized() * (camera.clearance_m - distance)
				camera.position += app._range.anchor.basis.inverse() * correction
				last_eye += correction
				print("PLANET_ALIGNMENT ", distance, " -> ", camera.clearance_m)
			else:
				camera.clearance_m = distance
			camera.near = clampf(0.1 + camera.clearance_m * 0.008, 0.1, 24000.0)
	if active and full_ms < 0 and present and first_ms >= 0 and replica.active.size() == replica.wanted.size():
		full_ms = Time.get_ticks_msec() - start
		for key in replica.active:
			if key.w == Worker.GROVE:
				for mesh in replica.active[key].get_children():
					count += mesh.multimesh.instance_count
		print("PLANET_VIEW ", report())
	replica.visible = active and region.w > 0
	if is_instance_valid(surface.cover):
		surface.cover.visible = not replica.visible
	if active:
		publish_us = maxi(publish_us, Time.get_ticks_usec() - before)


func _level() -> int:
	return clampi(roundi(log(Chart.RADIUS * 2 / 96.0) / log(2)), 0, 24)


func _upload(ground: ShaderMaterial, eye: Vector3) -> void:
	var level := _level()
	var centre := Worker.Layers.Generator.address(eye, level)
	var axis := (centre.x >> 1) + 1
	region = Vector4.ZERO
	atlas.fill(Color(0,0,0,0))
	for key in replica.heights:
		var x: int = key.y - centre.y + 1
		var y: int = key.z - centre.z + 1
		if key.x != centre.x or x < 0 or x > 2 or y < 0 or y > 2:
			continue
		var page: Dictionary = replica.heights[key]
		for j in 33:
			for i in 33:
				var p: Vector3 = page.origin + page.vertices[j * 33 + i]
				atlas.set_pixel(x * 32 + i, y * 32 + j, Color(p.length() - Chart.RADIUS,1,0))
		region = Vector4(axis if centre.x % 2 == 0 else -axis, centre.y-1, centre.z-1, 1 << level)
	if region.w > 0:
		if texture == null:
			texture = ImageTexture.create_from_image(atlas)
			ground.set_shader_parameter("planet_heights", texture)
		else:
			texture.update(atlas)
		if first_ms < 0:
			first_ms = Time.get_ticks_msec() - start
	ground.set_shader_parameter("planet_region", region)
