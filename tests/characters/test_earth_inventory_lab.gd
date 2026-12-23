extends SceneTree

const Lab = preload("res://scenes/labs/character/earth_inventory_lab.tscn")
var lab = Lab.instantiate()
var failures := 0

func _initialize() -> void:
	call_deferred("_run")

func _check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		push_error(label)

func _capture(label: String) -> void:
	await process_frame
	await RenderingServer.frame_post_draw
	if DisplayServer.get_name() != "headless":
		DirAccess.make_dir_recursive_absolute("res://artifacts/inventory")
		root.get_texture().get_image().save_png("res://artifacts/inventory/" + label + ".png")

func _key(code: Key) -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.physical_keycode = code
		event.keycode = code
		event.pressed = down
		root.push_input(event, true)

func _pointer(point: Vector2, button := 0, down := false) -> void:
	var event: InputEventMouse
	if button:
		event = InputEventMouseButton.new()
		event.button_index = button
		event.pressed = down
	else:
		event = InputEventMouseMotion.new()
	event.position = point
	event.global_position = point
	root.push_input(event, true)

func _click(point: Vector2, button := 1) -> void:
	_pointer(point)
	_pointer(point, button, true)
	_pointer(point, button, false)

func _run() -> void:
	root.add_child(lab)
	for _frame in 20:
		await process_frame
	await _capture("range")
	_key(KEY_E)
	_check(lab.preview_grip == "lamp", "E picks up lamp")
	_key(KEY_F)
	_check(lab.flashlight, "light")
	for kind in ["shovel", "crate"]:
		lab._submit_i2s_command_async("item.pickup", {"item_id": "item/grip/" + kind + "/1"})
	_key(KEY_TAB)
	await _capture("open")
	var board = lab.pack.board
	_check(lab.pack.is_inventory_visible() and board.bar.size() == 10 and board.bag.size() == 32, "Tab")
	var source: Vector2 = board.rect_for(board.bar[2]).get_center()
	var target: Vector2 = board.rect_for(board.bag[10]).get_center()
	_pointer(source)
	_pointer(source, 1, true)
	_pointer(target)
	_pointer(target, 1, false)
	_check(board.bag[10].item_id == "item/grip/crate/1" and lab.preview_grip == "", "drag to pack")
	_click(target)
	_click(board.rect_for(board.bar[0]).get_center())
	_check(board.bag[10].item_id == "item/grip/lamp/1", "click swap")
	_click(target, 2)
	_check(board.bar[2].item_id == "item/grip/lamp/1", "quick transfer")
	_click(source)
	_key(KEY_0)
	_check(board.bar[9].item_id == "item/grip/lamp/1", "assign 0")
	_key(KEY_ESCAPE)
	_key(KEY_0)
	_check(not lab.pack.is_inventory_visible() and lab.flashlight, "restore hand")
	_key(KEY_2)
	_check(lab.preview_grip == "shovel" and not lab.flashlight, "two handed")
	_key(KEY_V)
	for _frame in 22:
		await process_frame
	await _capture("third")
	_key(KEY_G)
	_check(lab.world.has_presentation("item/grip/shovel/1") and lab.preview_grip.is_empty(), "G drops")
	_key(KEY_TAB)
	_pointer(board.rect_for(board.bar[0]).get_center())
	_key(KEY_G)
	_check(lab.world.has_presentation("item/grip/crate/1"), "G drops hovered slot")
	source = board.rect_for(board.bar[9]).get_center()
	for point in [Vector2(1200,550), Vector2(181,64), Vector2(1418,838), Vector2(1421,410)]:
		_pointer(source)
		_pointer(source, 1, true)
		_pointer(point)
		_check(not lab.world.has_presentation("item/grip/lamp/1"), "no drop before release")
		_pointer(point, 1, false)
		_check(lab.world.has_presentation("item/grip/lamp/1") == (point.x > 1419), "panel edge %s" % point)
	_key(KEY_TAB)
	_check(not lab.pack.is_inventory_visible(), "Tab closes")
	_key(KEY_9)
	await RenderingServer.frame_post_draw
	_check(lab._third.visible, "pickaxe selected")
	_key(KEY_5)
	await RenderingServer.frame_post_draw
	_check(not lab._third.visible, "empty hands")
	print("LAB failures=", failures)
	lab.queue_free()
	await process_frame
	quit(int(failures > 0))
