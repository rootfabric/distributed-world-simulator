extends Control

signal crate_requested(source: Dictionary)
signal move_requested(source: Dictionary, target: Dictionary)
signal drop_requested(source: Dictionary)
signal partial_drop_requested(source: Dictionary, quantity: int)
signal split_requested(source: Dictionary, quantity: int)
signal select_requested(index: int)
signal close_requested

const Harvest = preload("res://scripts/world/earth/earth_harvest.gd")
const PAGE_SIZE := 32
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

const ItemPhysics = preload("res://scripts/world/earth/earth_fabric_compiler.gd")
var deposits := {}
var wood_kg := 0.0
var wood_litres := 0.0
var bar: Array = []
var bag: Array = []
var page := 0
var external: Array = []
var chest_id := ""
var cargo := {}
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
	page = mini(page, _last_page())
	bar = hotbar_cells
	var areas := {"player": bag, "hotbar": bar, "external": external}
	for area in areas:
		for cell in areas[area]:
			cell["area"] = area
			var key := Grips.kind(cell)
			if Harvest.is_batch(cell.definition_id):
				cell.display_name = Harvest.label(cell.definition_id)
			elif not key.is_empty():
				cell.display_name = Grips.PROFILES[key].title
			elif cell.definition_id == "item/tool/axe":
				cell.display_name = "Топор"
			elif cell.definition_id == "item/tool/mining":
				cell.display_name = "Кирка"
			elif cell.definition_id == "item/beacon":
				cell.display_name = "Маяк"
			elif cell.definition_id == "item/mount-base":
				cell.display_name = "Основание"
			elif cell.definition_id == "item/battery":
				cell.display_name = "Батарея"
	if not cursor.is_empty():
		var current := slot(cursor.area, cursor.source_slot_index)
		if current.get("item_id") != cursor.item_id:
			_cancel()
		else:
			cursor = current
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

func _last_page() -> int:
	return maxi(0, ceili(bag.size() / float(PAGE_SIZE)) - 1)


func _visible_bag() -> Array:
	return bag.slice(page * PAGE_SIZE, (page + 1) * PAGE_SIZE)


func rect_for(cell: Dictionary) -> Rect2:
	var index: int = cell.source_slot_index
	if cell.area == "external":
		return Rect2(1069 + index % 3 * 100, 260 + floori(index / 3.0) * 100, 92, 92)
	if cell.area == "hotbar":
		var step := 102 if _open else 83
		return Rect2(Vector2(800 - step * 5 + index * step + 3, 677 if _open else 808), Vector2.ONE * (step - 6))
	index %= PAGE_SIZE
	return Rect2(222 + index % 8 * 100, 184 + floori(index / 8.0) * 100, 92, 92)

func _at(point: Vector2) -> Dictionary:
	for cell in _visible_bag() + bar + external:
		if rect_for(cell).has_point(point):
			return cell
	return {}

func _quick(cell: Dictionary) -> void:
	_cancel()
	var targets := bar if cell.area == "player" else bag
	if not external.is_empty():
		targets = bag + bar if cell.area == "external" else external
	for target in targets:
		if target.item_id.is_empty():
			move_requested.emit(cell, target)
			return
	notify_user("Нет свободного места", true)

func _place(target: Dictionary) -> void:
	var source := cursor
	_cancel()
	if target.is_empty() and not PANEL.has_point(_pointer):
		drop_requested.emit(source)
	elif not target.is_empty() and source.item_id != target.item_id:
		move_requested.emit(source, target)

func _gui_input(event: InputEvent) -> void:
	if not _open or not event is InputEventMouse:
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
	if event.pressed and event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
		page = clampi(page + (1 if event.button_index == MOUSE_BUTTON_WHEEL_DOWN else -1), 0, _last_page())
		return
	var cell := _at(_pointer)
	if event.button_index == MOUSE_BUTTON_RIGHT and event.pressed:
		if not cursor.is_empty():
			_cancel()
		elif not cell.get("item_id", "").is_empty():
			if event.shift_pressed:
				if _can_split(cell):
					split_requested.emit(cell, int(cell.quantity) >> 1)
				else:
					notify_user("Нужна партия в рюкзаке размером от двух единиц", true)
			else:
				_quick(cell)
	if event.button_index != MOUSE_BUTTON_LEFT:
		return
	if not event.pressed:
		if _dragging:
			_place(cell)
		_pressed = false
		return
	if event.double_click and cell.get("definition_id") == "item/grip/crate" and cell.area != "external":
		_cancel()
		crate_requested.emit(cell)
	elif CLOSE.has_point(_pointer):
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
	if not _open or not event is InputEventKey or not event.pressed or event.echo:
		return
	var key: int = event.physical_keycode if event.physical_keycode else event.keycode
	if key == KEY_ESCAPE and not cursor.is_empty():
		_cancel()
	elif key in [KEY_TAB, KEY_ESCAPE]:
		close_requested.emit()
	elif key == KEY_G:
		var cell := _at(_pointer) if cursor.is_empty() else cursor
		_cancel()
		if event.shift_pressed and _can_split(cell):
			partial_drop_requested.emit(cell, int(cell.quantity) >> 1)
		elif not cell.get("item_id","").is_empty() and not event.shift_pressed:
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

func _can_split(cell: Dictionary) -> bool:
	return cell.get("area", "external") != "external" and cell.quantity > 1 and Harvest.is_batch(cell.definition_id)


func _amount(cell: Dictionary) -> String:
	if cell.definition_id.begins_with("item/harvest/wood/"):
		return "%d мл" % cell.quantity if cell.quantity < 1000 else "%s л" % String.num(cell.quantity / 1000.0, 3)
	return "× %d" % cell.quantity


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
		if cell.quantity > 1 or Harvest.is_batch(cell.definition_id):
			_text(_amount(cell), Vector2(rect.position.x+3, rect.end.y-7), 15, TEXT, int(rect.size.x)-6, HORIZONTAL_ALIGNMENT_RIGHT)
	if cell.selected:
		_box(Rect2(rect.get_center().x-16,rect.end.y-5,32,4),MINT,Color.TRANSPARENT,2)

func measures_for(cell: Dictionary) -> Dictionary:
	var stats := ItemPhysics.measure(cell)
	if not stats.is_empty():
		# The outer envelope stays fixed when a box is filled.
		stats.kg += cargo.get(cell.item_id, 0.0)
	return stats


func totals() -> Dictionary:
	# Only unconverted balances are sent by the server after migration.
	var kg := wood_kg
	var litres := wood_litres
	for material in deposits.values():
		kg += material.kg
		litres += material.litres
	var complete := true
	var seen := {}
	for cell in bag + bar:
		if cell.item_id.is_empty() or seen.has(cell.item_id):
			continue
		seen[cell.item_id] = true
		var metrics := measures_for(cell)
		complete = complete and not metrics.is_empty()
		kg += float(metrics.get("kg", 0.0))
		litres += float(metrics.get("litres", 0.0))
	return {"kg":kg,"litres":litres,"complete":complete}


func _draw() -> void:
	if bar.is_empty():
		return
	if _open:
		draw_rect(Rect2(Vector2.ZERO,size),Color("050f19bb"))
		_box(PANEL,Color("10202afc"),LINE,24)
		_box(Rect2(222,104,8,36),MINT)
		_text("Рюкзак", Vector2(250,137),40)
		if wood_litres > 0.0:
			_text("Древесина  %.2f л · %.2f кг" % [wood_litres, wood_kg],Vector2(445,135),21,AMBER,432)
		if _last_page() > 0:
			_text("Колесо мыши   ·   Страница %d / %d" % [page+1, _last_page()+1], Vector2(222,602),19,SUB)
		var total := totals()
		var label := "Всего" if total.complete else "Учтено"
		_text("%s  %.3f кг · %.3f л" % [label, total.kg, total.litres],Vector2(456,650),21,MINT,560,HORIZONTAL_ALIGNMENT_RIGHT)
		var count := bag.filter(func(c): return not c.item_id.is_empty()).size()
		_text("Занято  %d" % count,Vector2(877,135),21,MINT,170,HORIZONTAL_ALIGNMENT_RIGHT)
		_box(CLOSE, CELL, MINT if CLOSE.has_point(_pointer) else LINE)
		_text("Закрыть   ×", Vector2(1230,126),22,TEXT,145,HORIZONTAL_ALIGNMENT_CENTER)
		for cell in _visible_bag():
			_cell(cell)
		var info := _at(_pointer) if cursor.is_empty() else cursor
		if deposits.is_empty() and external.is_empty() and info.get("item_id","").is_empty():
			for cell in bar:
				if cell.selected:
					info = cell
		_box(Rect2(1046,184,338,392), Color("192d39"))
		if not external.is_empty():
			var portable := chest_id.begins_with("container/cargo/")
			_text("Ящик" if portable else "Сундук  " + chest_id.get_file(), Vector2(1070, 231), 28, MINT)
			if portable:
				_text("Груз  %.3f кг" % cargo.get(chest_id.trim_prefix("container/cargo/"), 0.0), Vector2(1070,561),17,SUB,292)
			var stored := external.filter(func(c): return not c.item_id.is_empty()).size()
			_text("%d / %d" % [stored, external.size()], Vector2(1260, 230), 21, SUB, 100, HORIZONTAL_ALIGNMENT_RIGHT)
			for cell in external:
				_cell(cell)
			_text(info.get("display_name", "") if not info.get("item_id", "").is_empty() else "ПКМ   Переложить",
				Vector2(1070, 496), 20, TEXT, 290)
			if not info.get("item_id", "").is_empty():
				var measures := measures_for(info)
				if not measures.is_empty():
					_text("%.3f кг · %.3f л" % [measures.kg, measures.litres], Vector2(1070,535),18,MINT,292)
		elif not info.get("item_id","").is_empty():
			var kind := Grips.kind(info)
			var hint := "Снаряжение"
			if not kind.is_empty():
				hint = "Двуручный хват" if Grips.PROFILES[kind].hands.size() == 2 else "Одноручный хват"
			_text("В РУКАХ" if info.selected and (not kind.is_empty() or info.definition_id in ["item/tool/mining","item/tool/axe"]) else "ПРЕДМЕТ",Vector2(1071,228),19,MINT)
			Icons.paint(self,info.definition_id,Vector2(1215,330),1.8)
			_text(info.display_name,Vector2(1071,441),26,TEXT,300)
			if Harvest.is_batch(info.definition_id):
				hint = "Материал"
			_text(hint + "   ·   " + _amount(info),Vector2(1071,478),20,SUB,293)
			var stats := measures_for(info)
			if not stats.is_empty():
				_text("%.3f кг · %.3f л" % [stats.kg, stats.litres],Vector2(1071,521),18,MINT,293)
			if kind == "crate":
				_text("В том числе груз  %.3f кг" % cargo.get(info.item_id, 0.0), Vector2(1071,551),17,SUB,293)
		elif not deposits.is_empty():
			_text("Добыча на холме",Vector2(1070,222),22,MINT)
			var y := 259
			for row in deposits.values():
				_text("%s × %d" % [row.label, row.units],Vector2(1070,y),18,TEXT,293)
				_text("%.2f кг · %.2f л" % [row.kg, row.litres],Vector2(1070,y+19),16,SUB,293)
				y += 43
		else:
			_text("Выберите предмет",Vector2(1071,379),24,SUB)
		_text("Быстрый доступ",Vector2(222,650),26)
		_text("1 – 0    Выбрать слот",Vector2(1080,650),20,SUB,298,HORIZONTAL_ALIGNMENT_RIGHT)
		var hint := "ЛКМ   Переместить      ·      ПКМ   Быстрый перенос      ·      G   Выложить      ·      Tab   Закрыть"
		if info.get("definition_id") == "item/grip/crate" and info.area != "external" and cursor.is_empty():
			hint = "Двойной щелчок   Открыть или закрыть ящик      ·      G   Выложить      ·      Tab   Закрыть рюкзак"
		elif _can_split(info) and cursor.is_empty():
			hint = "Shift + ПКМ   Разделить пополам      ·      Shift + G   Выложить половину      ·      G   Выложить всё"
		elif not cursor.is_empty() and Harvest.is_batch(cursor.definition_id) and cursor.area != "external":
			hint = "На такой же материал в рюкзаке — объединить      ·      За рамку — бросить      ·      Esc — отменить"
		elif not cursor.is_empty():
			hint = "За рамку — бросить      ·      Цифра — быстрый доступ      ·      Esc — отменить"
		_text(hint if _message.is_empty() else _message,Vector2(182,813),20,AMBER if _error else SUB,1236,HORIZONTAL_ALIGNMENT_CENTER)
	for cell in bar:
		_cell(cell)
	if _open and not cursor.is_empty():
		Icons.paint(self,cursor.definition_id,_pointer + Vector2(20,24),0.72)
