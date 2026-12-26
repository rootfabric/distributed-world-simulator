extends SceneTree
## Authority and replica share a process only for this demo. Mesh data and
## receipts cross a real loopback socket, using independent scene branches.
const Server = preload("res://scripts/world/planetary/streaming/surface_authority.gd")
const Client = preload("res://scripts/world/planetary/streaming/surface_replica.gd")
const Link = preload("res://scripts/world/planetary/streaming/surface_link.gd")
const Layers = Server.Worker.Layers
var server := Server.new()
var client := Client.new()
var camera := Camera3D.new()
var label := Label.new()
var listener := TCPServer.new()
var remote := StreamPeerTCP.new()
var down: Link
var back: Link
var point: Vector3
var up: Vector3
var speed := 40.0
var altitude := 320.0
var player := true
var keys := {}
var checking := false
var started := 0
var activated := 0
var first := 0
var support := 0
var ready := 0
var first_count := 0
var nonce := 1
var samples := []


func _initialize() -> void:
	call_deferred("boot")


func boot() -> void:
	var profiles: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(Layers.PROFILES))
	var args := OS.get_cmdline_user_args()
	checking = args.has("--check")
	var id := "earth"
	up = Layers.Generator.direction(62.4, 94.7)
	if args.size() == 3 and profiles.has(args[0]) and args[1].is_valid_float() and args[2].is_valid_float():
		id = args[0]
		up = Layers.Generator.direction(args[1].to_float(), args[2].to_float())
	elif not args.is_empty() and not checking:
		quit(1)
		return
	for node in [server, client, camera, label]:
		root.add_child(node)
	var profile: Dictionary = profiles[id].duplicate(true)
	if not profile.terrain.has("local_relief"):
		profile.terrain.local_relief = 1.0
	if up == Vector3.ZERO or not server.setup(profile) or not client.setup():
		quit(1)
		return
	point = server.floor_at(up)
	var east := up.cross(Vector3.UP if absf(up.y) < 0.95 else Vector3.RIGHT).normalized()
	var rotation := Basis(east, up, east.cross(up)).transposed()
	client.transform = Transform3D(rotation, -(rotation * point))
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color("162334")
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("dfecff")
	env.ambient_light_energy = 0.65
	camera.environment = env
	camera.near = 0.025
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-46, 28, 0)
	root.add_child(sun)
	label.position = Vector2(22, 22)
	label.add_theme_font_size_override("font_size", 18)
	label.add_theme_constant_override("outline_size", 6)
	if listener.listen(0, "127.0.0.1") != OK or remote.connect_to_host("127.0.0.1", listener.get_local_port()) != OK:
		quit(1)
		return
	started = Time.get_ticks_msec()


func restart(as_player: bool) -> void:
	server.release(str(nonce))
	nonce += 1
	client.clear_view()
	client.set_detail(false)
	player = as_player
	altitude = speed * 8
	started = Time.get_ticks_msec()
	activated = 0
	first = 0
	support = 0
	ready = 0


func _physics_process(delta: float) -> bool:
	if started == 0:
		return false
	var now := Time.get_ticks_msec()
	if checking and now - started > 20000:
		push_error("Streaming timeout " + str(server.stats))
		quit(1)
		return false
	if down == null:
		remote.poll()
		if not listener.is_connection_available() or remote.get_status() != StreamPeerTCP.STATUS_CONNECTED:
			return false
		down = Link.new(listener.take_connection())
		back = Link.new(remote)
		listener.stop()
	var before := Time.get_ticks_usec()
	var id := str(nonce)
	altitude = maxf(0, altitude - speed * delta)
	var plan := server.observe(id, player, point + up * altitude, -up * speed, now)
	if activated == 0 and not plan.is_empty():
		activated = now
	server.tick(now)
	for i in 3:
		down.server_step(server, id)
		back.client_step(client)
		if Time.get_ticks_usec() - before > 2500:
			break
	if down.failed or back.failed or server.stats.errors > 0:
		push_error("Stream failed " + str(server.stats))
		quit(1)
		return false
	if first == 0 and not client.active.is_empty():
		first = now - activated
	if player and support == 0 and server.can_land(id):
		support = now - activated
	if ready == 0 and client.active.size() == 29:
		ready = now - activated
	samples.append(Time.get_ticks_usec() - before)
	if samples.size() > 1800 and not checking:
		samples.clear()
	if checking and ready > 0 and (not player or support > 0):
		samples.sort()
		print("TCP role=", player, " first_ms=", first, " support_ms=", support, " full_ms=", ready,
			" altitude_m=", altitude, " p99_us=", samples[floori(samples.size() * 0.99)], " stats=", server.stats)
		if altitude <= 0 or (not player and server.stats.built != first_count):
			quit(1)
		elif player:
			first_count = server.stats.built
			samples.clear()
			restart(false)
		else:
			print("PLANET_STREAM_LAB_PASS")
			quit(0)
	return false


func _process(_delta: float) -> bool:
	if down == null or checking:
		return false
	for key in [KEY_R, KEY_S, KEY_D, KEY_1, KEY_2, KEY_3]:
		var pressed := Input.is_key_pressed(key)
		if pressed and not keys.get(key, false):
			if key == KEY_D:
				if ready > 0:
					client.set_detail(not client.detail)
			else:
				if key in [KEY_1, KEY_2, KEY_3]:
					speed = [12.0, 40.0, 160.0][key - KEY_1]
				restart(not player if key == KEY_S else player)
		keys[key] = pressed
	var distance := 3.0 if client.detail else 68.0 + 0.2 * altitude
	camera.position = Vector3(0.25, 0.86, 0.68) * distance
	camera.look_at(Vector3.ZERO)
	label.text = "PLANET-8   ·   %s    %s    %.0f м/с    %.1f м над целью\n" % [
		server._profile.body_id, "Игрок" if player else "Спектатор", speed, altitude]
	label.text += "Клиент %d / 29    Генерация %d    Диск %d    Память %d\n" % [
		client.active.size(), server.stats.built, server.stats.disk, server.stats.reuse]
	label.text += "Первый участок %d мс    Опора %s    Полный набор %d мс\n" % [
		first, ("%d мс" % support if support else "ожидание") if player else "только обзор", ready]
	label.text += "1–3 скорость    R повтор    S сменить роль    D ближняя сетка после загрузки"
	return false
