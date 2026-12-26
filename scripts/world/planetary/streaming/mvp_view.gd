extends Node3D
const Authority = preload("surface_authority.gd")
const Link = preload("surface_link.gd")
const Replica = preload("surface_replica.gd")
const Worker = Replica.Worker
const Chart = preload("res://scripts/world/earth/earth_voxel_map.gd")
var socket := StreamPeerTCP.new()
var link: Link
var replica := Replica.new()
var region := Vector4.ZERO
var atlas := Image.create(225,225,false,Image.FORMAT_RF)
var texture: ImageTexture
var last_eye := Vector3.ZERO
var last_sent := 0
var token: String
var port: int
var retry_at := 0
var arrival := Vector3.ZERO
var arrival_until := 0
var running := false
var start := 0
var dirty := false
var first_ms := -1
var trees_ms := -1
var full_ms := -1
var previous_us := 0
var frames := []
var publish_us := 0
var count := 0
var reduced := false


func _ready() -> void:
	var args := OS.get_environment("DWS_PLANET_VIEW").split(",")
	token = args[1]
	port = int(args[0])
	replica.flight_mode = true
	add_child(replica)
	if not replica.setup():
		push_error("Planet preview connection failed")


func report() -> Dictionary:
	var ordered := frames.duplicate()
	ordered.sort()
	var crowns := 0
	if replica.is_visible_in_tree():
		for holder in replica.trailing.values():
			for cell in holder.get_meta("trunks"):
				if not replica.replaced.has(cell):
					crowns += 1
	return {"started_ms": start, "trailing": replica.trailing.size(), "retained_trees": crowns, "pages": replica.active.size(), "wanted": replica.wanted.size(), "instances": count,
		"first_ms": first_ms, "plants_ms": trees_ms, "full_ms": full_ms, "publish_peak_us": publish_us,
		"frames": frames.size(), "frame_p99_ms": ordered[floori(ordered.size() * 0.99)] if not ordered.is_empty() else 0}


func _reset(now: int) -> void:
	start = now
	frames.clear()
	previous_us = 0
	publish_us = 0
	count = 0
	first_ms = -1
	trees_ms = -1
	full_ms = -1


func follow_arrival(point: Vector3) -> void:
	# F2 is acknowledged before the regional replica replaces the old avatar pose.
	arrival = point
	arrival_until = Time.get_ticks_msec() + 10000


func update_view(app) -> void:
	if app._flight == null or not is_instance_valid(app.char1_avatar_presentation):
		return
	# The host expires silent peers during polygon warmup. Connect only
	# once the avatar can send its first view, and renew expired sessions.
	if link != null and link.failed:
		link = null
		socket = StreamPeerTCP.new()
		last_sent = 0
		running = false
	if link == null:
		socket.poll()
		if socket.get_status() in [StreamPeerTCP.STATUS_NONE, StreamPeerTCP.STATUS_ERROR]:
			if Time.get_ticks_msec() >= retry_at:
				retry_at = Time.get_ticks_msec() + 2000
				socket = StreamPeerTCP.new()
				socket.connect_to_host("127.0.0.1", port)
			return
		if socket.get_status() != StreamPeerTCP.STATUS_CONNECTED:
			return
		link = Link.new(socket)
		link.send({"hello": token})
	var now := Time.get_ticks_msec()
	var camera = app._flight
	var flying: bool = app._mvp_spectator_enabled
	var local: Vector3 = camera.position if flying else app._range.to_local(app.char1_avatar_presentation.global_position)
	if flying or local.distance_to(arrival) < 100.0:
		arrival_until = 0
	elif now < arrival_until:
		local = arrival
	var eye: Vector3 = app._range.anchor * local
	var active: bool = not app._seeing_moon() and (not flying or absf(camera.clearance_m) < 2000) and local.length() > 4000
	var surface = app.earth_world._surface
	var ground: ShaderMaterial = surface.terrain.material_override
	ground.set_shader_parameter("planet_material",active)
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
	replica.flight_eye = eye
	var before := Time.get_ticks_usec()
	for i in 4:
		if not link.flush():
			break
		var msg := link.read()
		if msg.is_empty():
			break
		if msg.has("keys") and not replica.scope.is_empty() and msg.scope != replica.scope:
			replica.clear_view()
			_reset(now)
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
	if active and full_ms < 0 and present and first_ms >= 0 and replica.active.size() == replica.wanted.size():
		full_ms = Time.get_ticks_msec() - start
		for key in replica.active:
			if key.w == Worker.GROVE:
				for mesh in replica.active[key].get_children():
					count += mesh.multimesh.instance_count
		print("PLANET_VIEW ", report())
	# Withdraw batches progressively as the distant canopy fills the centre.
	var fraction := 1.0 - smoothstep(650.0,950.0,float(camera.clearance_m)) if flying else 1.0
	if fraction < 1.0 or reduced:
		for holder in replica.active.values() + replica.trailing.values():
			if holder.has_meta("trunks"):
				for child in holder.get_children():
					var batch: MultiMesh = child.multimesh
					var limit := roundi(batch.instance_count * fraction) if fraction < 1.0 else -1
					if batch.visible_instance_count != limit:
						batch.visible_instance_count = limit
		reduced = fraction < 1.0
	replica.visible = active and (region.w > 0 or not replica.trailing.is_empty())
	if is_instance_valid(surface.cover):
		surface.cover.planet_active = active
	if active:
		publish_us = maxi(publish_us, Time.get_ticks_usec() - before)


func _level() -> int:
	return clampi(roundi(log(Chart.RADIUS * 2 / 96.0) / log(2)), 0, 24)


static func page_image(offsets: PackedFloat32Array, face: int, source: int) -> Image:
	if source == face:
		return Image.create_from_data(33,33,false,Image.FORMAT_RF,offsets.to_byte_array())
	var across_u := ((face >> 1) + 1) % 3 == (source >> 1)
	var reverse := face % 2 == source % 2
	var result := PackedFloat32Array()
	for y in 33:
		for x in 33:
			var u := 32-y if reverse and not across_u else y
			var v := 32-x if reverse and across_u else x
			result.append(offsets[v*33+u])
	return Image.create_from_data(33,33,false,Image.FORMAT_RF,result.to_byte_array())


func _upload(ground: ShaderMaterial, eye: Vector3) -> void:
	var level := _level()
	var centre := Worker.Layers.Generator.address(eye, level)
	var axis := (centre.x >> 1) + 1
	region = Vector4.ZERO
	atlas.fill(Color(0,0,0,0))
	for y in 7:
		for x in 7:
			var cell := Authority.fold_page(centre + Vector3i(0,x-3,y-3),level)
			var key := Vector4i(cell.x,cell.y,cell.z,Worker.OVERVIEW)
			if not replica.heights.has(key):
				continue
			var page: Dictionary = replica.heights[key]
			if not page.has(centre.x):
				page[centre.x] = page_image(page.offsets, centre.x, cell.x)
			atlas.blit_rect(page[centre.x], Rect2i(0,0,33,33), Vector2i(x,y) * 32)
			region = Vector4(axis if centre.x % 2 == 0 else -axis, centre.y-3, centre.z-3, 1 << level)
	if region.w > 0:
		if texture == null:
			texture = ImageTexture.create_from_image(atlas)
			ground.set_shader_parameter("planet_heights", texture)
		else:
			texture.update(atlas)
		if first_ms < 0:
			first_ms = Time.get_ticks_msec() - start
	ground.set_shader_parameter("planet_region", region)
