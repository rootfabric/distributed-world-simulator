extends Control

signal move_requested(source: Dictionary, target: Dictionary)
signal drop_requested(source: Dictionary)
signal select_requested(index: int)
signal close_requested

const Icons = preload("res://scripts/ui/inventory/networked/earth_pack_icons.gd")
const Grips = preload("res://scripts/characters/grip_profiles.gd")
const MINT := Color("8ee6cf")
const TEXT := Color("f2f6f7")
const SUB := Color("aec1cc")
const AMBER := Color("ffc572")
const CELL := Color("21323e")
const LINE := Color("405662")
const PANEL := Rect2(181,63,1238,776)
const CLOSE := Rect2(1230,91,145,53)

# The grid terminal owns the backdrop, tabs and keyboard. Only its cargo
# pane may interact with the confirmed external container.
var terminal_mode := false
var terminal_cargo := false
var terminal_ready := false:
	set(value):
		if terminal_ready and not value:
			_cancel()
		terminal_ready = value
var wood_litres := 0.0
var bar: Array = []
var bag: Array = []
var external: Array = []
var chest_id := ""
var cursor := {}
var _open := false
var _pointer := Vector2(-1,-1)
var _down := Vector2.ZERO
var _pressed := false
var _dragging := false
var _message := ""
var _error := false
var _until := 0

func _ready() -> void:
	set_open(false)

func apply_view(player_cells: Array, hotbar_cells: Array, chest: String = "", contents: Array = []) -> void:
	if chest_id != chest:
		_cancel()
	chest_id = chest
	external = contents
	bag = player_cells
	bar = hotbar_cells
	var areas := {"player": bag, "hotbar": bar, "external": external}
	for area in areas:
		for cell in areas[area]:
			cell["area"] = area
			var key := Grips.kind(cell)
			if not key.is_empty():
				cell.display_name = Grips.PROFILES[key].title
			elif cell.definition_id == "item/tool/axe":
				cell.display_name = "Топор"
			elif cell.definition_id == "item/tool/mining":
				cell.display_name = "Кирка"
			elif cell.definition_id == "item/beacon":
				cell.display_name = "Маяк"
			elif cell.definition_id == "item/mount-base":
				cell.display_name = "Монтажный блок"
			elif cell.definition_id == "item/earth/chest":
				cell.display_name = "Сундук багги" if cell.item_id.ends_with("/chest") else "Сундук №" + cell.item_id.get_file()
			elif cell.definition_id == "item/battery":
				cell.display_name = "Батарея"
	if not cursor.is_empty() and slot(cursor.area,cursor.source_slot_index).get("item_id") != cursor.item_id:
		_cancel()
	queue_redraw()

func slot(area: String, index: int) -> Dictionary:
	var cells: Array = {"player": bag, "hotbar": bar, "external": external}.get(area, [])
	return cells[index] if not cells.is_empty() and index >= 0 and index < cells.size() else {}

func set_open(value: bool) -> void:
	_open = value
	mouse_filter = MOUSE_FILTER_STOP if value else MOUSE_FILTER_IGNORE
	_cancel()
	_pointer = Vector2(-1,-1)
	queue_redraw()

func notify_user(message: String, failed := false) -> void:
	_message = message
	_error = failed
	_until = Time.get_ticks_msec() + 2400
	set_process(true)
	queue_redraw()

func _process(_delta: float) -> void:
	if Time.get_ticks_msec() >= _until:
		_message = ""
		set_process(false)
		queue_redraw()

func _cancel() -> void:
	cursor = {}
	_pressed = false
	_dragging = false
	queue_redraw()

func rect_for(cell: Dictionary) -> Rect2:
	var index: int = cell.source_slot_index
	if terminal_mode:
		if cell.area == "external":
			return Rect2(856 + index % 3 * 111, 256 + floori(index / 3.0) * 111, 103, 103)
		if cell.area == "hotbar":
			return Rect2(56 + index * 73, 679, 65, 65)
		return Rect2(56 + index % 8 * 91, 256 + floori(index / 8.0) * 91, 83, 83)
	if cell.area == "external":
		return Rect2(1069 + index % 3 * 100, 260 + floori(index / 3.0) * 100, 92, 92)
	if cell.area == "hotbar":
		var step := 102 if _open else 83
		return Rect2(Vector2(800 - step * 5 + index * step + 3, 677 if _open else 808), Vector2.ONE * (step - 6))
	return Rect2(222 + index % 8 * 100, 184 + floori(index / 8.0) * 100, 92, 92)

func _at(point: Vector2) -> Dictionary:
	for cell in bag + bar + external:
		if terminal_mode and not terminal_ready and cell.area == "external":
			continue
		if rect_for(cell).has_point(point):
			return cell
	return {}

func _quick(cell: Dictionary) -> void:
	_cancel()
	var targets := bar if cell.area == "player" else bag
	if not external.is_empty() and cell.definition_id != "item/earth/chest":
		targets = bag + bar if cell.area == "external" else external
	for target in targets:
		if target.item_id.is_empty():
			move_requested.emit(cell, target)
			return
	notify_user("Нет свободного места", true)

func _place(target: Dictionary) -> void:
	var source := cursor
	_cancel()
	if not terminal_mode and target.is_empty() and not PANEL.has_point(_pointer):
		drop_requested.emit(source)
	elif not target.is_empty() and source.item_id != target.item_id:
		move_requested.emit(source, target)

func _gui_input(event: InputEvent) -> void:
	if not _open or not event is InputEventMouse:
		return
	if terminal_mode and (not terminal_cargo or not terminal_ready):
		return
	_pointer = event.position
	queue_redraw()
	if event is InputEventMouseMotion:
		if _pressed and _down.distance_to(_pointer) > 7:
			_dragging = true
		return
	if not event is InputEventMouseButton:
		return
	accept_event()
	var cell := _at(_pointer)
	var quick_stack: bool = terminal_mode and event.button_index == MOUSE_BUTTON_LEFT and event.shift_pressed
	if event.pressed and (event.button_index == MOUSE_BUTTON_RIGHT or quick_stack):
		if not cursor.is_empty():
			_cancel()
		elif not cell.get("item_id", "").is_empty():
			_quick(cell)
		return
	if event.button_index != MOUSE_BUTTON_LEFT:
		return
	if not event.pressed:
		if _dragging:
			_place(cell)
		_pressed = false
		return
	if not terminal_mode and CLOSE.has_point(_pointer):
		close_requested.emit()
	elif not cursor.is_empty():
		_place(cell)
	elif not cell.get("item_id","").is_empty():
		cursor = cell
		_pressed = true
		_down = _pointer
	elif cell.get("area") == "hotbar":
		select_requested.emit(cell.source_slot_index)

func _input(event: InputEvent) -> void:
	if terminal_mode or not _open or not event is InputEventKey or not event.pressed or event.echo:
		return
	var key: int = event.physical_keycode if event.physical_keycode else event.keycode
	if key == KEY_ESCAPE and not cursor.is_empty():
		_cancel()
	elif key in [KEY_TAB, KEY_ESCAPE]:
		close_requested.emit()
	elif key == KEY_G:
		var cell := _at(_pointer) if cursor.is_empty() else cursor
		_cancel()
		if not cell.get("item_id","").is_empty():
			drop_requested.emit(cell)
	elif key >= KEY_0 and key <= KEY_9:
		var index := (key - KEY_1 + 10) % 10
		if cursor.is_empty():
			select_requested.emit(index)
		else:
			_place(slot("hotbar", index))
	elif key not in [KEY_E, KEY_F, KEY_B, KEY_Q, KEY_T, KEY_Y, KEY_V, KEY_N]:
		return
	get_viewport().set_input_as_handled()

func _box(rect: Rect2, fill: Color, border := Color.TRANSPARENT, radius := 10) -> void:
	var style := StyleBoxFlat.new()
	style.bg_color = fill
	style.set_corner_radius_all(radius)
	if border.a > 0:
		style.set_border_width_all(2)
		style.border_color = border
	draw_style_box(style,rect)

func _text(text: String, at: Vector2, font_size: int, tint := TEXT, width := -1, align := HORIZONTAL_ALIGNMENT_LEFT) -> void:
	draw_string(ThemeDB.fallback_font, at, text, align, width, font_size, tint)

func _cell(cell: Dictionary) -> void:
	var rect := rect_for(cell)
	var focus := _open and rect.has_point(_pointer)
	var marked: bool = cell.selected or cursor.get("item_id") == cell.item_id
	var fill := Color("284e50") if marked else (CELL if _open else Color("13212beb"))
	_box(rect, Color("395565") if focus else fill, AMBER if focus else (MINT if marked else LINE))
	var middle := rect.get_center()
	if cell.area == "hotbar":
		_text(str((cell.source_slot_index + 1) % 10),rect.position + Vector2(7,21),18,MINT if marked else SUB)
		middle.y += 4
	if cell.item_id.is_empty():
		draw_circle(middle, 2.2, LINE)
	else:
		Icons.paint(self,cell.definition_id,middle,rect.size.x / 119.0)
		if cell.quantity > 1:
			_text(str(cell.quantity),rect.end - Vector2(21,7),19)
	if cell.selected:
		_box(Rect2(rect.get_center().x-16,rect.end.y-5,32,4),MINT,Color.TRANSPARENT,2)

func _terminal_inventory() -> void:
	_box(Rect2(32,184,775,656),Color("10202a"),LINE,16)
	_box(Rect2(827,184,383,656),Color("10202a"),LINE,16)
	_text("Рюкзак", Vector2(56,230),30)
	var used := bag.filter(func(c): return not c.item_id.is_empty()).size()
	_text("%d / %d" % [used,bag.size()],Vector2(620,230),24,MINT,155,HORIZONTAL_ALIGNMENT_RIGHT)
	_text("Быстрый доступ",Vector2(56,657),24)
	for cell in bag + bar:
		_cell(cell)
	_text("Контейнер",Vector2(856,230),30)
	if terminal_ready and not external.is_empty():
		var stored := external.filter(func(c): return not c.item_id.is_empty()).size()
		_text("%d / %d" % [stored,external.size()],Vector2(1075,230),24,MINT,106,HORIZONTAL_ALIGNMENT_RIGHT)
		for cell in external:
			_cell(cell)
		var info := _at(_pointer) if cursor.is_empty() else cursor
		if not info.get("item_id","").is_empty():
			Icons.paint(self,info.definition_id,Vector2(1018,580),1.32)
			_text(info.display_name,Vector2(847,696),25,TEXT,343,HORIZONTAL_ALIGNMENT_CENTER)
			_text(info.get("storage",str(info.quantity)+" шт."),Vector2(847,738),22,SUB,343,HORIZONTAL_ALIGNMENT_CENTER)
		if not cursor.is_empty():
			Icons.paint(self,cursor.definition_id,_pointer + Vector2(20,24),0.72)
	else:
		_text("Нет доступа к ячейкам",Vector2(847,410),23,SUB,343,HORIZONTAL_ALIGNMENT_CENTER)
	var hint := "ЛКМ   Перетащить      ·      ПКМ или Shift+ЛКМ   Переложить" if terminal_ready else "Перенос недоступен"
	_text(hint if _message.is_empty() else _message,Vector2(56,804),22,AMBER if not _message.is_empty() and _error else SUB,727)


func _draw() -> void:
	if terminal_mode:
		if terminal_cargo and _open:
			_terminal_inventory()
		return
	if bar.is_empty():
		return
	if _open:
		draw_rect(Rect2(Vector2.ZERO,size),Color("050f19bb"))
		_box(PANEL,Color("10202afc"),LINE,24)
		_box(Rect2(222,104,8,36),MINT)
		_text("Рюкзак", Vector2(250,137),40)
		_text("Древесина   %.2f л" % wood_litres,Vector2(490,135),27,AMBER)
		var count := bag.filter(func(c): return not c.item_id.is_empty()).size()
		_text("%d / %d" % [count,bag.size()],Vector2(883,135),25,MINT,126,HORIZONTAL_ALIGNMENT_RIGHT)
		_box(CLOSE, CELL, MINT if CLOSE.has_point(_pointer) else LINE)
		_text("Закрыть   ×", Vector2(1230,126),22,TEXT,145,HORIZONTAL_ALIGNMENT_CENTER)
		for cell in bag:
			_cell(cell)
		var info := _at(_pointer) if cursor.is_empty() else cursor
		if external.is_empty() and info.get("item_id","").is_empty():
			for cell in bar:
				if cell.selected:
					info = cell
		_box(Rect2(1046,184,338,392), Color("192d39"))
		if not external.is_empty():
			_text("Сундук  " + chest_id.get_file(), Vector2(1070, 231), 28, MINT)
			var stored := external.filter(func(c): return not c.item_id.is_empty()).size()
			_text("%d / %d" % [stored, external.size()], Vector2(1260, 230), 21, SUB, 100, HORIZONTAL_ALIGNMENT_RIGHT)
			for cell in external:
				_cell(cell)
			_text(info.get("display_name", "") if not info.get("item_id", "").is_empty() else "ПКМ   Переложить",
				Vector2(1070, 496), 20, TEXT, 290)
		elif not info.get("item_id","").is_empty():
			var kind := Grips.kind(info)
			var hint := "Снаряжение"
			if info.definition_id in ["item/earth/chest", "item/mount-base"]:
				hint = info.get("storage", "Деталь грида")
				var how := "ПКМ   В быстрый слот" if info.area == "player" else "Слот %d   ·   Alt+B   Монтаж" % ((info.source_slot_index + 1) % 10)
				_text(how,Vector2(1071,515),19,MINT,295)
				_text("R   Поворот    ЛКМ   Установка",Vector2(1071,548),18,SUB,295)
			elif not kind.is_empty():
				hint = "Двуручный хват" if Grips.PROFILES[kind].hands.size() == 2 else "Одноручный хват"
			_text("В РУКАХ" if info.selected and (not kind.is_empty() or info.definition_id in ["item/tool/mining","item/tool/axe"]) else "ПРЕДМЕТ",Vector2(1071,228),19,MINT)
			Icons.paint(self,info.definition_id,Vector2(1215,330),1.8)
			_text(info.display_name,Vector2(1071,441),26,TEXT,300)
			_text(hint + "   ·   " + str(info.quantity) + " шт.",Vector2(1071,478),20,SUB)
		else:
			_text("Выберите предмет",Vector2(1071,379),24,SUB)
		_text("Быстрый доступ",Vector2(222,650),26)
		_text("1 – 0    Выбрать слот",Vector2(1080,650),20,SUB,298,HORIZONTAL_ALIGNMENT_RIGHT)
		var hint := "ЛКМ   Переместить      ·      ПКМ   Быстрый перенос      ·      G   Выложить      ·      Tab   Закрыть"
		if info.get("definition_id") == "item/earth/chest":
			hint = "ЛКМ   Переместить      ·      ПКМ   Быстрый перенос      ·      Tab   Закрыть"
		elif not cursor.is_empty():
			hint = "За рамку — бросить      ·      Цифра — быстрый доступ      ·      Esc — отменить"
		_text(hint if _message.is_empty() else _message,Vector2(182,813),20,AMBER if _error else SUB,1236,HORIZONTAL_ALIGNMENT_CENTER)
	for cell in bar:
		_cell(cell)
	if _open and not cursor.is_empty():
		Icons.paint(self,cursor.definition_id,_pointer + Vector2(20,24),0.72)
