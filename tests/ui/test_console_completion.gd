extends SceneTree

const App = preload("res://scripts/app/simulator_app.gd")
const Registry = preload("res://scripts/core/command_registry.gd")
const Console = preload("res://scripts/ui/developer_console.gd")

var app := App.new()
var console := Console.new()
var count := 0
var failures := 0
var executed := 0


func _initialize() -> void:
	run.call_deferred()


func command(_args: Array[String]) -> Dictionary:
	executed += 1
	return {"success":true}


func enter(text: String, caret := -1) -> void:
	console.input_line.text = text
	console.input_line.caret_column = text.length() if caret < 0 else caret


func check(value: bool, label: String) -> void:
	count += 1
	if not value:
		failures += 1
		push_error(label)


func key(code: Key, reverse := false) -> void:
	for pressed in [true,false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.physical_keycode = code
		event.pressed = pressed
		event.shift_pressed = reverse
		Input.parse_input_event(event)
	await process_frame
	await process_frame


func tab(expected: String, reverse := false) -> void:
	await key(KEY_TAB, reverse)
	check(console.input_line.has_focus(), "Tab lost keyboard focus")
	check(console.input_line.text == expected, "Expected '%s', received '%s'" % [expected,console.input_line.text])


func run() -> void:
	app.command_registry = Registry.new()
	for id in ["reset","earth.houses","earth.spectator","earth.dig","help","character.grip","inventory.pack"]:
		app.command_registry.register_command({"id":id},command)
	root.add_child(console)
	console.setup(app.command_registry,app)
	console.set_completion_provider(app.get_console_completions)
	console.set_open(true)
	await process_frame
	enter("rese")
	await tab("reset ")
	await tab("reset all")
	await tab("reset buildings")
	await tab("reset voxels")
	await tab("reset all")
	await tab("reset voxels",true)
	check(console._choice_hint.visible, "missing candidate list")
	enter("reset V")
	await tab("reset voxels ")
	check(not console._choice_hint.visible, "stale hint after unique match")
	await tab("reset voxels ")
	enter("ea")
	await tab("earth.")
	await tab("earth.dig")
	await tab("earth.houses")
	await tab("earth.dig",true)
	enter("earth.spectator o")
	await tab("earth.spectator off")
	await tab("earth.spectator on")
	enter("character.grip pickup l")
	await tab("character.grip pickup lamp ")
	enter("inventory.pack move player 2 h")
	await tab("inventory.pack move player 2 hotbar ")
	enter("reset nonsense")
	await tab("reset nonsense")
	enter("reseXX voxels",4)
	await tab("reset voxels")
	check(console.input_line.caret_column == 5, "caret after replacement in middle")
	enter("reset ")
	await tab("reset voxels",true)
	console.set_open(false)
	console.set_open(true)
	await tab("reset voxels ")
	check(executed == 0 and console.history.is_empty(), "Tab executed a command")
	await key(KEY_ENTER)
	check(executed == 1, "Enter should execute once")
	enter("earth.")
	await tab("earth.dig")
	await key(KEY_UP)
	check(console.input_line.text == "reset voxels" and not console._choice_hint.visible, "history recall")
	await tab("reset voxels ")
	console.free()
	app.free()
	print("CONSOLE_COMPLETION checks=",count," failures=",failures)
	quit(int(failures > 0))
