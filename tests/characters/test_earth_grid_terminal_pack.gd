extends SceneTree

const Board = preload("res://scripts/ui/inventory/networked/earth_pack_board.gd")
var transfers := []

var failures := 0

func _initialize() -> void:
	call_deferred("_run")

func _check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		push_error(label)

func _key(code: Key) -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.physical_keycode = code
		event.keycode = code
		event.pressed = down
		root.push_input(event, true)

func _pointer(point: Vector2, button := 0, down := false, shift := false) -> void:
	var event: InputEventMouse
	if button:
		event = InputEventMouseButton.new()
		event.shift_pressed = shift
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

func _cells(count: int, item := "") -> Array:
	var cells := []
	for i in count:
		var full := i == 0 and not item.is_empty()
		cells.append({"source_slot_index":i,"item_id":item if full else "",
			"definition_id":"item/battery" if full else "","quantity":1 if full else 0,
			"display_name":"","selected":false})
	return cells


func _run() -> void:
	var board := Board.new()
	root.add_child(board)
	board.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	board.move_requested.connect(func(a,b): transfers.append([a.area,b.area,b.source_slot_index]))
	board.drop_requested.connect(func(_cell): _check(false,"no drop in terminal"))
	board.close_requested.connect(func(): _check(false,"keyboard belongs to terminal"))
	board.set_open(true)
	board.terminal_mode = true
	board.apply_view(_cells(32,"first"),_cells(10,"second"),"chest",_cells(6,"third"))
	await process_frame
	var source := board.rect_for(board.bag[0]).get_center()
	var target := board.rect_for(board.external[1]).get_center()
	var held := board.rect_for(board.bar[0]).get_center()
	for cell in board.bag + board.bar + board.external:
		_check(Rect2(32,184,1178,656).encloses(board.rect_for(cell)),"terminal bounds")
	_click(source,2)
	board.terminal_cargo = true
	_click(source,2)
	_check(transfers.is_empty() and board._at(target).is_empty(),"no transfer or stale hover before confirmation")
	board.terminal_ready = true
	_click(source,2)
	_click(board.rect_for(board.external[0]).get_center(),2)
	_pointer(source,1,true,true)
	_pointer(source,1,false,true)
	_pointer(held,1,true)
	_pointer(target)
	_pointer(target,1,false)
	_check(transfers == [["player","external",1],["external","player",1],["player","external",1],["hotbar","external",1]],"cargo in both directions")
	_pointer(held,1,true)
	_pointer(Vector2(1460,420))
	_pointer(Vector2(1460,420),1,false)
	_click(source)
	board.terminal_ready = false
	_check(board.cursor.is_empty(),"losing contact cancels drag")
	board.terminal_ready = true
	_click(source)
	board.apply_view(board.bag,board.bar,"next",_cells(6))
	_check(board.cursor.is_empty(),"changing containers cancels drag")
	_pointer(held)
	_key(KEY_G)
	_key(KEY_ESCAPE)
	board.queue_free()
	await process_frame
	print("GRID_TERMINAL_PACK failures=",failures)
	quit(int(failures > 0))
