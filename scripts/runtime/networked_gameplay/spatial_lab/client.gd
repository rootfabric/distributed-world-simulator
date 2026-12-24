extends SceneTree

const Wire = preload("res://scripts/runtime/networked_gameplay/spatial_lab/wire.gd")
const Board = preload("res://scripts/runtime/networked_gameplay/spatial_lab/board.gd")
var wire := Wire.new()
var actor := OS.get_environment("LAB_ROLE")
var auto := true
var board: Node2D
var action := ""
var plan := ""
var to_east := true
var pause := false
var last := -1
var corner := Vector2i(-1, -1)
var selection := ""
var held := false

func _initialize() -> void:
	if not wire.connect_local():
		quit(2)
		return
	if DisplayServer.get_name() == "headless":
		while exchange():
			pass
		quit()
		return
	root.title = "Шахта • " + actor
	board = Board.new()
	root.add_child(board)

func _process(_delta: float) -> bool:
	if board == null:
		return true
	wire.socket.poll()
	if wire.socket.get_status() != StreamPeerTCP.STATUS_CONNECTED:
		return true
	if Input.is_action_just_pressed("ui_cancel"):
		return true
	if Input.is_physical_key_pressed(KEY_F):
		auto = true
	for binding in [[KEY_E, "dig"], [KEY_R, "craft"], [KEY_B, "build"], [KEY_Q, "box"]]:
		if Input.is_physical_key_pressed(binding[0]):
			action = binding[1]
			auto = false
	if actor == "P1" and board.frame.get("mode") == "manual":
		var pressed := Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT)
		if pressed and not held and board.frame.get("phase", "") == "AB":
			var pos := root.get_mouse_position() - Vector2(20, 44)
			if Rect2(0, 0, 6 * 89, 4 * 79).has_point(pos):
				var cell := Vector2i(pos / Vector2(89, 79))
				if corner.x < 0:
					corner = cell
				else:
					var region := PackedStringArray()
					for x in range(mini(corner.x, cell.x), maxi(corner.x, cell.x) + 1):
						for y in range(mini(corner.y, cell.y), maxi(corner.y, cell.y) + 1):
							region.append("%d-%d" % [x, y])
					selection = ",".join(region)
					corner = Vector2i(-1, -1)
				board.corner = corner
		held = pressed
		if Input.is_physical_key_pressed(KEY_Z):
			plan = "split"
		if Input.is_physical_key_pressed(KEY_X):
			plan = "merge"
	if actor == "P1" and board.frame.get("live", false):
		if Input.is_physical_key_pressed(KEY_H):
			plan = "heat"
		if Input.is_physical_key_pressed(KEY_J):
			plan = "cool"
	if wire.socket.get_available_bytes() >= 4:
		return not exchange()
	return false

func exchange() -> bool:
	var msg: Dictionary = wire.receive()
	if msg.is_empty() or msg.op == "stop":
		return false
	if int(msg.tick) != last + 1 or not msg.players.has(actor):
		wire.send({"error": "CLIENT_DISCONTINUITY"})
		return false
	last = int(msg.tick)
	var p: Dictionary = msg.players[actor]
	var seq := int(p.last_input_sequence) + 1
	var dx := 0
	var dy := 0
	if board != null:
		dx = int(Input.is_physical_key_pressed(KEY_D)) - int(Input.is_physical_key_pressed(KEY_A))
		dy = int(Input.is_physical_key_pressed(KEY_S)) - int(Input.is_physical_key_pressed(KEY_W))
		if dx != 0 or dy != 0:
			auto = false
		if last == 0 and msg.has("placement"):
			root.title = "Шахта • Автовыделение • " + actor
		board.frame = msg
		board.pilot = auto
		board.queue_redraw()
	var verb := action if action != "" else "move"
	if auto and actor == "P1":
		match seq % 32:
			1, 2: verb = "dig"
			3: verb = "craft"
			28: verb = "build"
	elif auto:
		if pause:
			verb = "box"
			pause = false
		elif (to_east and p.x >= 678) or (not to_east and p.x <= msg.home_x):
			to_east = not to_east
			verb = "box"
			pause = true
		else:
			dx = 1 if to_east else -1
	var ok := wire.send({"seq": seq, "dx": dx, "dy": dy, "action": verb, "plan": plan,
		"selection": selection, "seen": msg.players.keys(), "owner": p.owner, "tick": last})
	action = ""
	plan = ""
	selection = ""
	return ok
