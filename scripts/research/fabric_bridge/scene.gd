extends Node2D
## Interactive orthographic survey of the same fixed-step world used by the tests.
const World = preload("res://scripts/research/fabric_bridge/world.gd")
const Wire = preload("res://scripts/research/fabric_bridge/wire.gd")
const PORT := 38761
const BLUE := Color("66dafa")
const GOLD := Color("ffc774")
const PALE := Color("e7f1f8")
const MUTED := Color("96adbd")
const RED := Color("ff796a")
var game = World.new()
var net = Wire.new()
var role := "solo"
var frame := {}
var positions := {}
var warning := ""
var last_input := 0
var sent := 0
var elapsed := 0.0
var message := ""
var flash := 0.0


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	if args.has("--bridge-host"):
		role = "host"
	elif args.has("--bridge-join"):
		role = "join"
	var data := World.F.bridge()
	for part in data.snapshot.parts:
		var p: Array = part.local_position_m
		positions[part.part_id] = Vector2(224 + p[0] * 72, 418 - p[1] * 72)
	if role == "join":
		if net.connect_local(PORT) != OK:
			warning = "Нет соединения с сервером"
		return
	if role == "host" and net.listen(PORT) != OK:
		warning = "Порт занят"
		return
	var started: Dictionary = game.start()
	if not started.success:
		warning = started.error_code
		return
	frame = game.view()


func _input(event: InputEvent) -> void:
	if not event is InputEventKey or not event.pressed or event.echo or frame.is_empty():
		return
	var commands := {KEY_1: "cut", KEY_2: "upgrade", KEY_3: "repair",
		KEY_R: "bank", KEY_C: "cargo"}
	if not commands.has(event.physical_keycode):
		return
	var action: String = commands[event.physical_keycode]
	if role == "join":
		_send(action, last_input)
	else:
		var result: Dictionary = game.command(action, 0)
		if action == "bank" and role == "solo":
			game.command(action, 1)
		if not result.success:
			message = "Состояние не изменилось" if result.error_code == "LAB_NO_CHANGE" else result.error_code
			flash = 2.0
		frame = game.view()


func _send(action: String, direction: int) -> void:
	if not frame.is_empty():
		net.connection.put_var({"direction": direction, "command": action,
			"revision": frame.revision, "epoch": frame.epoch})


func _physics_process(delta: float) -> void:
	elapsed += delta
	flash = maxf(0, flash - delta)
	queue_redraw()
	if not warning.is_empty():
		return
	var direction := int(Input.is_physical_key_pressed(KEY_D)) - int(Input.is_physical_key_pressed(KEY_A))
	if role == "join":
		if not Wire.poll(net.connection):
			warning = "Сервер недоступен. Откройте окно клиента заново."
			return
		while net.connection.get_available_packet_count() > 0:
			var received := Wire.read(net.connection)
			if not received.is_empty():
				frame = received
		if direction != last_input or Engine.get_physics_frames() % 12 == 0:
			_send("", direction)
		last_input = direction
		return
	net.directions[0] = direction
	if role == "solo":
		net.directions[1] = int(Input.is_key_pressed(KEY_RIGHT)) - int(Input.is_key_pressed(KEY_LEFT))
	else:
		net.accept(1)
		if net.peers.has(1):
			var peer: PacketPeerStream = net.peers[1]
			if not Wire.poll(peer):
				net.peers.erase(1)
				net.directions[1] = 0
			else:
				for i in 8:
					var packet := Wire.read(peer)
					if packet.is_empty():
						break
					Wire.apply_input(game, packet, 1, net.directions)
	var result: Dictionary = game.step(net.directions)
	if not result.success:
		warning = result.error_code
		return
	frame = game.view()
	if net.peers.has(1) and game.tick % 3 == 0:
		if net.peers[1].put_var(frame) != OK:
			net.peers.erase(1)
			net.directions[1] = 0


func _label(x: float, y: float, text: String, size: int, color := PALE) -> void:
	draw_string(ThemeDB.fallback_font, Vector2(x, y), text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, color)


func _landscape() -> void:
	draw_rect(Rect2(0, 0, 1600, 900), Color("0c1927"))
	for i in 64:
		draw_rect(Rect2(0, 125 + i * 9, 1600, 10), Color("193950").lerp(Color("cc9580"), float(i)/63))
	draw_circle(Vector2(1190, 295), 60, Color("ffddb0"))
	for layer in 3:
		var points := PackedVector2Array([Vector2(0,800)])
		for i in 101:
			var x := i * 16.0
			var y := 335 + 84 * layer + 53 * sin(x / 119 + layer * 2) + 32 * sin(x / 59 + layer) + 13 * sin(x / 18)
			points.append(Vector2(x,y))
		points.append(Vector2(1600,800))
		draw_colored_polygon(points, [Color("475971"), Color("30465b"), Color("1f3549")][layer])
	draw_rect(Rect2(0, 672, 1600, 110), Color("14354b"))
	for i in 68:
		var x := fposmod(i * 191 + elapsed * (10 + i % 11), 1600)
		var y := 679 + i * 17 % 84
		draw_line(Vector2(x, y), Vector2(x + 27 + i % 43, y), Color("2d566c"), 2)
	for edge in [0, 1600]:
		var sign_x := 1 if edge == 0 else -1
		var cliff := PackedVector2Array()
		for point in [Vector2(0,418), Vector2(224,418), Vector2(224,505), Vector2(179,558),
				Vector2(186,620), Vector2(110,725), Vector2(0,745)]:
			cliff.append(Vector2(edge + sign_x * point.x, point.y))
		draw_colored_polygon(cliff, Color("112435"))
		draw_line(cliff[0], cliff[1], Color("91a6a3"), 9)
	for i in 9:
		var x := 224 + 144 * i
		draw_line(Vector2(x, 618), Vector2(x, 630), MUTED, 2)
		_label(x - 8, 654, str(2 * i), 16, PALE)
	draw_line(Vector2(224, 624), Vector2(1376, 624), MUTED, 1)


func _bridge() -> void:
	for b in frame.bonds:
		var a: Vector2 = positions[b.part_a_id]
		var z: Vector2 = positions[b.part_b_id]
		if b.state == "BROKEN":
			draw_dashed_line(a, z, RED, 3.0, 8.0)
			draw_circle((a+z)/2, 7, RED)
			continue
		var force: float = frame.axial.get(b.bond_id, 0.0)
		var tint := BLUE if force >= 0 else GOLD
		var fraction := clampf(absf(force) / b.strength_n, 0, 1)
		var color := Color("55677a").lerp(tint, 0.4 + 0.6 * fraction)
		if not frame.supported:
			color = Color("465463")
		draw_line(a, z, Color("0b1a27"), 11.0, true)
		draw_line(a, z, color, 5.0 if b.metadata.area_m2 < 0.00015 else 8.0, true)
	for p in positions.values():
		draw_circle(p, 8, Color("0e2033"))
		draw_circle(p, 4, PALE)
	if frame.supported:
		draw_line(Vector2(224,416), Vector2(1376,416), Color("d4dedb"), 6)
	for i in 2:
		var p: Dictionary = frame.players[i]
		var foot := Vector2(224 + 72 * p.x, 413 - 72 * p.y)
		var color := BLUE if i == 0 else GOLD
		var stride := 9.0 * sin(p.x * 4.0)
		for side in [-1, 1]:
			draw_line(foot + Vector2(0,-23), foot + Vector2(stride * side,0), color, 6,true)
			draw_line(foot + Vector2(0,-41), foot + Vector2(-stride * side,-25), color, 5,true)
		draw_line(foot + Vector2(0,-45), foot + Vector2(0,-22), color, 13,true)
		draw_circle(foot + Vector2(0,-57), 10, color)
		draw_rect(Rect2(foot + Vector2(-49,-101), Vector2(98,30)), Color("102332"))
		_label(foot.x - 42, foot.y - 79, "%s   %d кг" % ["А" if i == 0 else "Б", p.kg], 17, color)


func _draw() -> void:
	_landscape()
	_label(50, 43, "FABRIC     /     ИСПЫТАНИЕ  02", 17, BLUE)
	_label(49, 94, "Ферменный мост", 37)
	if not warning.is_empty() or frame.is_empty():
		_label(480, 94, warning if not warning.is_empty() else "Подключение…", 22)
		return
	_bridge()
	_label(490, 44, "МАКС. НАГРУЗКА", 16, MUTED)
	_label(490, 91, "%.1f %%" % (100 * frame.peak) if frame.supported else "Нет опоры", 30, GOLD if frame.supported else RED)
	_label(811, 44, "КРИТИЧЕСКАЯ СВЯЗЬ", 16, MUTED)
	var critical: String = frame.critical
	if not frame.supported and not frame.events.is_empty():
		critical = frame.events.back().id
	_label(811, 90, critical.trim_prefix("bond/"), 26)
	_label(1190, 44, "РЕЖИМ    /    РЕВИЗИЯ", 16, MUTED)
	_label(1190, 90, "%s    /    %d" % [frame.mode, frame.revision], 24)
	_label(52, 168, "●  Растяжение", 19, BLUE)
	_label(245, 168, "●  Сжатие", 19, GOLD)
	_label(388, 168, "●  Обрыв", 19, RED)
	var mode := "Два игрока за одним экраном" if role == "solo" else ("Сервер · А" if role == "host" else "Клиент · Б")
	_label(1120, 168, mode, 19)
	draw_rect(Rect2(0, 774, 1600, 126), Color("0c1927"))
	var walking := "A / D   Игрок А      ← / →   Игрок Б" if role == "solo" else "A / D   Движение"
	_label(50, 819, walking + "        1   Снять раскос       2   Усилить крепление       3   Вернуть раскос", 22)
	_label(50, 866, "C   Груз  +320 кг       R   На берег", 21, MUTED)
	var hint := "Поставьте А в центр, снимите раскос и выведите Б на мост."
	if not frame.supported:
		hint = "Пролёт потерял опору. Нажмите 2, затем R и повторите проход."
	if flash > 0:
		hint = message
	_label(565, 866, hint, 20, PALE)
