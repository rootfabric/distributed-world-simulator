extends "res://scripts/runtime/networked_gameplay/planet_duo/tour_client.gd"

# Isolated controller test. No live input injection, transport or game processes.
class TestView extends "res://scripts/runtime/networked_gameplay/planet_duo/build_view.gd":
	var axis := Vector2.ZERO

	func read_axis() -> Vector2:
		return axis


var messages := []
var checks := 0
var failures := 0


func _initialize() -> void:
	call_deferred("_run")


func _send_controls(msg: Dictionary) -> void:
	messages.append(msg)


func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("[FAIL] ", label)


func _run() -> void:
	role = "P1"
	view = TestView.new()
	root.add_child(view)
	root.size = Vector2i(800, 520)
	if not view.setup(role) or not _configure():
		quit(1)
		return
	for id in ["P1", "P2"]:
		seen[id] = {"id":id, "online":true, "owner":"A", "seq":10, "layout":0, "phase":"LOAD",
			"pos":Vector2(-7.2,Map.lane(id)), "cargo":"SOURCE", "free_away":false, "ship_x":0.0}
	_input_tick()
	check(auto_run and messages.back().get("action") == "build", "opening")
	view._tour_key(KEY_SPACE)
	_input_tick()
	check(not auto_run and messages.back() == {"axis":Vector2.ZERO}, "Space cancels immediately")
	view.axis = Vector2.LEFT
	_input_tick()
	check(messages.back() == {"axis":Vector2.LEFT}, "manual movement")
	view.axis = Vector2.ZERO
	_input_tick()
	check(not auto_run and messages.back().axis == Vector2.ZERO, "manual on release")
	view._tour_key(KEY_F)
	_input_tick()
	check(auto_run and messages.back() == {"axis":Vector2.RIGHT}, "resume navigation without rebuilding")
	view.axis = Vector2.UP
	_input_tick()
	check(not auto_run and messages.back().axis == Vector2.UP, "held movement overrides pilot")
	view.axis = Vector2.ZERO
	for key in [KEY_W, KEY_A, KEY_S, KEY_D, KEY_V, KEY_B, KEY_E, KEY_C, KEY_T, KEY_1]:
		view._tour_key(KEY_F)
		view._tour_key(key)
		_input_tick()
		check(not auto_run and messages.back() == {"axis":Vector2.ZERO}, "manual key " + str(key))
	seen.P1.phase = "FLIGHT"
	view._tour_key(KEY_F)
	_input_tick()
	view._tour_key(KEY_SPACE)
	_input_tick()
	check(not auto_run and messages.back().axis == Vector2.ZERO, "take over on ferry")
	seen.P1.phase = "LOAD"
	seen.P1.pos = Vector2(26, -1)
	seen.P1.free_away = true
	seen.P1.ship_x = 18.0
	_input_tick()
	check(not auto_run and messages.back().axis == Vector2.ZERO, "manual after docking")
	view._tour_key(KEY_F)
	_input_tick()
	check(auto_run and messages.back().axis == Vector2.LEFT, "return to ship from east")
	role = "P2"
	seen.P2.pos = Vector2(0, 1)
	seen.P2.owner = "C"
	view._tour_key(KEY_SPACE)
	view.axis = Vector2.RIGHT
	_input_tick()
	check(not auto_run and messages.back().axis == Vector2.RIGHT, "P2 manual")
	view.axis = Vector2.ZERO
	view._tour_key(KEY_F)
	_input_tick()
	check(auto_run and messages.back() == {"axis":Vector2.ZERO}, "P2 waits for P1")
	print("Tour controls: %d assertions, %d failures" % [checks, failures])
	quit(int(failures != 0))
