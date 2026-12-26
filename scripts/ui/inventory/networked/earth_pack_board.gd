extends Control

const Modules = preload("res://scripts/research/vehicles/earth_modules.gd")

signal crate_requested(source: Dictionary)
signal move_requested(source: Dictionary, target: Dictionary)
signal drop_requested(source: Dictionary)
signal partial_drop_requested(source: Dictionary, quantity: int)
signal split_requested(source: Dictionary, quantity: int)
signal select_requested(index: int)
signal portion_requested(source: Dictionary, target: Dictionary, quantity: int)
signal quick_requested(source: Dictionary)
signal organize_requested(area: String, mode: String)
signal close_requested

const Harvest = preload("res://scripts/world/earth/earth_harvest.gd")
const PAGE_SIZE := 32
const Station = preload("res://scripts/world/earth/earth_station.gd")
const BOX_PAGE := 48
const WIDE := Rect2(68,54,1464,792)
const STORAGE := Rect2(822,74,680,567)
const WIDE_SORT := Rect2(461,497,154,38)
const WIDE_MERGE := Rect2(625,497,156,38)
const BOX_PANEL := Rect2(1046,184,338,392)
const PREV := Rect2(844,95,44,34)
const NEXT := Rect2(892,95,44,34)
const SORT_BAG := Rect2(690,584,154,38)
const MERGE_BAG := Rect2(854,584,156,38)
const SORT_BOX := Rect2(1165,91,150,38)
const MERGE_BOX := Rect2(1325,91,158,38)
const SPLIT_OK := Rect2(810,485,178,48)
const SPLIT_CANCEL := Rect2(610,485,178,48)
const SLIDER := Rect2(614,420,372,36)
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
# The grid terminal owns the backdrop, tabs and keyboard. Only its cargo
# pane may interact with the confirmed external container.
const TERMINAL_BOX_PAGE := 12
const TERMINAL_STORAGE := Rect2(827,184,383,656)
var terminal_mode := false:
	set(value):
		if terminal_mode != value:
			box_page = 0
		terminal_mode = value
var terminal_cargo := false
var terminal_ready := false:
	set(value):
		if terminal_ready and not value:
			_cancel()
		terminal_ready = value
var deposits := {}
var wood_kg := 0.0
var wood_litres := 0.0
var bar: Array = []
var bag: Array = []
var page := 0
var box_page := 0
var _split := {}
var _digits := ""
var _replace_digits := true
var _sliding := false
var _item_totals := {}
var _count := 0
var _stored := 0
var external: Array = []
var chest_id := ""
var cargo := {}
var cursor := {}
# Draw pending transfers without inventing authoritative IDs for split stacks.
var previews := {}


var _open := false
var _pointer := Vector2(-1,-1)
var _down := Vector2.ZERO
var transfer := InventoryTransferSession.new()
var _router := InventoryInteractionRouter.new()
var _right_drag := false
var _pressed := false
var _dragging := false
var _message := ""
var _error := false
var _until := 0

func preview_cell(cell: Dictionary) -> Dictionary:
	return previews.get(cell.area, {}).get(cell.source_slot_index, cell)


func preview_move(source: Dictionary, target: Dictionary, amount: int) -> void:
	var src := preview_cell(source)
	var dst := preview_cell(target)
	if amount <= 0 or src.quantity < amount or src.item_id != source.item_id:
		return
	if not dst.item_id.is_empty() and (dst.definition_id != src.definition_id or not Harvest.stackable(src.definition_id)):
		return
	if not previews.has(src.area):
		previews[src.area] = {}
	if not previews.has(dst.area):
		previews[dst.area] = {}
	previews[src.area][src.source_slot_index] = src.merged({"quantity":src.quantity-amount},true)
	previews[dst.area][dst.source_slot_index] = src.merged({
		"area":dst.area, "source_slot_index":dst.source_slot_index, "selected":dst.selected,
		"quantity":amount + (0 if dst.item_id.is_empty() else dst.quantity),
		"item_id":src.item_id if dst.item_id.is_empty() else dst.item_id},true)
	queue_redraw()


func _ready() -> void:
	var profile := InventoryInteractionProfileLoader.new().load_profile_path("res://config/ui/inventory_profiles/seven_days_like.json")
	if profile.success:
		_router.setup(profile.profile)
	set_open(false)

func apply_view(player_cells: Array, hotbar_cells: Array, chest: String = "", contents: Array = []) -> void:
	if chest_id != chest:
		box_page = 0
		_cancel()
	chest_id = chest
	external = contents
	box_page = mini(box_page, _last_box_page())
	_count = 0
	_stored = 0
	bag = player_cells
	_item_totals = {}
	page = mini(page, _last_page())
	bar = hotbar_cells
	var areas := {"player": bag, "hotbar": bar, "external": external}
	for area in areas:
		for cell in areas[area]:
			cell["area"] = area
			if cell.item_id.is_empty():
				continue
			if area == "player":
				_count += 1
			elif area == "external":
				_stored += 1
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
			elif Modules.label(cell.definition_id):
				cell.display_name = Modules.label(cell.definition_id)
			elif cell.definition_id == "item/earth/wrench":
				cell.display_name = "Гаечный ключ"
			elif cell.definition_id == "item/earth/passenger-seat":
				cell.display_name = "Пассажирское кресло"
			elif cell.definition_id == "item/mount-base":
				cell.display_name = "Монтажный блок"
			elif cell.definition_id == "item/earth/chest":
				cell.display_name = "Сундук багги" if cell.item_id.ends_with("/chest") else "Сундук №" + cell.item_id.get_file()
			elif cell.definition_id == "item/battery":
				cell.display_name = "Батарея"
	if not _split.is_empty():
		var active := slot(_split.area, _split.source_slot_index)
		if active.get("item_id") != _split.item_id or active.get("quantity") != _split.quantity:
			_cancel()
	if not cursor.is_empty():
		var current := slot(cursor.area, cursor.source_slot_index)
		if current.get("item_id") != cursor.item_id:
			_cancel()
		else:
			cursor = current
			transfer.remaining_quantity = mini(transfer.remaining_quantity, current.quantity)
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
	_split = {}
	_sliding = false
	_right_drag = false
	transfer.clear()
	cursor = {}
	_pressed = false
	_dragging = false
	queue_redraw()

func _last_page() -> int:
	return maxi(0, ceili(bag.size() / float(PAGE_SIZE)) - 1)


func _visible_bag() -> Array:
	return bag.slice(page * PAGE_SIZE, (page + 1) * PAGE_SIZE)


func _box_page_size() -> int:
	return TERMINAL_BOX_PAGE if terminal_mode else BOX_PAGE


func _last_box_page() -> int:
	return maxi(0, ceili(external.size() / float(_box_page_size())) - 1)


func _visible_box() -> Array:
	var count := _box_page_size()
	return external.slice(box_page * count, (box_page + 1) * count)


func rect_for(cell: Dictionary) -> Rect2:
	var index: int = cell.source_slot_index
	if terminal_mode:
		if cell.area == "external":
			index %= TERMINAL_BOX_PAGE
			return Rect2(856 + index % 3 * 111, 256 + floori(index / 3.0) * 111, 103, 103)
		if cell.area == "hotbar":
			return Rect2(56 + index * 73, 679, 65, 65)
		index %= PAGE_SIZE
		return Rect2(56 + index % 8 * 91, 256 + floori(index / 8.0) * 91, 83, 83)
	if cell.area == "external":
		index %= BOX_PAGE
		return Rect2(845 + index % 8 * 80, 148 + floori(index / 8.0) * 80, 74, 74)
	if cell.area == "hotbar":
		var step := 102 if _open else 83
		return Rect2(Vector2(800 - step * 5 + index * step + 3, 677 if _open else 808), Vector2.ONE * (step - 6))
	index %= PAGE_SIZE
	if not external.is_empty():
		return Rect2(115 + index % 8 * 84, 148 + floori(index / 8.0) * 84, 78, 78)
	return Rect2(222 + index % 8 * 100, 184 + floori(index / 8.0) * 100, 92, 92)

func _at(point: Vector2) -> Dictionary:
	for cell in _visible_bag() + bar + _visible_box():
		if terminal_mode and not terminal_ready and cell.area == "external":
			continue
		if rect_for(cell).has_point(point):
			if cursor.is_empty() and previews.get(cell.area, {}).has(cell.source_slot_index):
				return {}
			return cell
	return {}

func _quick(cell: Dictionary) -> void:
	_cancel()
	if quick_requested.get_connections().is_empty():
		quick_move(cell)
	else:
		quick_requested.emit(cell)


func quick_move(cell: Dictionary) -> void:
	var targets := bar if cell.area == "player" else bag
	if not external.is_empty() and cell.definition_id != "item/earth/chest":
		targets = bag + bar if cell.area == "external" else external
	if Harvest.stackable(cell.definition_id):
		for target in targets:
			if target.definition_id == cell.definition_id and target.item_id != cell.item_id:
				move_requested.emit(cell, target)
				return
	for target in targets:
		if target.item_id.is_empty():
			move_requested.emit(cell, target)
			return
	notify_user("Нет свободного места", true)

func _begin_carry(cell: Dictionary, button: int) -> void:
	var binding := _router.resolve_mouse(button,false,false,false,false)
	var count := _router.quantity_for(binding,cell.quantity)
	if not transfer.begin(cell,count).success:
		return
	cursor = cell
	_down = _pointer
	_pressed = true
	_right_drag = button == MOUSE_BUTTON_RIGHT


func _place(target: Dictionary, one := false) -> void:
	var source := cursor
	var count := transfer.remaining_quantity
	if target.is_empty() or source.item_id == target.item_id:
		_cancel()
		return
	if Harvest.stackable(source.definition_id) and (target.item_id.is_empty() or target.definition_id == source.definition_id):
		var amount := 1 if one else count
		transfer.consume(amount)
		if not transfer.is_active():
			_cancel()
		portion_requested.emit(source,target,amount)
	elif count == source.quantity and (not one or count == 1):
		_cancel()
		move_requested.emit(source,target)
	else:
		notify_user("Выберите свободную ячейку или такую же партию",true)

func _finish_split() -> void:
	var source := _split
	var amount := int(_digits)
	if amount < 1 or amount >= source.quantity:
		return
	_cancel()
	split_requested.emit(source,amount)


func _split_mouse(event: InputEventMouse) -> void:
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_LEFT:
			_sliding = event.pressed and SLIDER.has_point(_pointer)
			if event.pressed and SPLIT_OK.has_point(_pointer):
				_finish_split()
				return
			if event.pressed and SPLIT_CANCEL.has_point(_pointer):
				_cancel()
				return
		elif event.pressed and event.button_index == MOUSE_BUTTON_RIGHT:
			_cancel()
			return
		elif event.pressed and event.button_index in [MOUSE_BUTTON_WHEEL_UP,MOUSE_BUTTON_WHEEL_DOWN]:
			_digits = str(clampi(int(_digits) + (1 if event.button_index == MOUSE_BUTTON_WHEEL_UP else -1),1,int(_split.quantity)-1))
			_replace_digits = true
	if _sliding:
		var fraction := clampf((_pointer.x - SLIDER.position.x) / SLIDER.size.x,0,1)
		_digits = str(1 + roundi(fraction * (int(_split.quantity)-2)))
		_replace_digits = true


func _panel() -> Rect2:
	return PANEL if external.is_empty() else WIDE


func _close_rect() -> Rect2:
	return CLOSE if external.is_empty() else Rect2(636,82,145,50)


func _release_outside() -> bool:
	if terminal_mode or cursor.is_empty() or _panel().has_point(_pointer):
		return false
	var source := cursor
	var amount := transfer.remaining_quantity
	_cancel()
	if Harvest.stackable(source.definition_id):
		partial_drop_requested.emit(source,amount)
	else:
		drop_requested.emit(source)
	return true


func _toolbar() -> bool:
	var sort_rect := SORT_BAG if external.is_empty() else WIDE_SORT
	var merge_rect := MERGE_BAG if external.is_empty() else WIDE_MERGE
	if not external.is_empty():
		if _last_box_page() > 0 and (PREV.has_point(_pointer) or NEXT.has_point(_pointer)):
			box_page = clampi(box_page + (1 if NEXT.has_point(_pointer) else -1),0,_last_box_page())
			return true
		if SORT_BOX.has_point(_pointer) or MERGE_BOX.has_point(_pointer):
			_cancel()
			if SORT_BOX.has_point(_pointer):
				box_page = 0
			organize_requested.emit("external","sort" if SORT_BOX.has_point(_pointer) else "merge")
			return true
	if sort_rect.has_point(_pointer) or merge_rect.has_point(_pointer):
		_cancel()
		if sort_rect.has_point(_pointer):
			page = 0
		organize_requested.emit("player","sort" if sort_rect.has_point(_pointer) else "merge")
		return true
	return false


func _gui_input(event: InputEvent) -> void:
	if terminal_mode and (not terminal_cargo or not terminal_ready):
		return
	if not _open or not event is InputEventMouse:
		return
	_pointer = event.position
	queue_redraw()
	if not _split.is_empty():
		accept_event()
		_split_mouse(event)
		return
	if event is InputEventMouseMotion:
		if _pressed and _down.distance_to(_pointer) > 7:
			_dragging = true
		return
	if not event is InputEventMouseButton:
		return
	accept_event()
	if event.pressed and event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
		var step := 1 if event.button_index == MOUSE_BUTTON_WHEEL_DOWN else -1
		var storage := TERMINAL_STORAGE if terminal_mode else STORAGE
		if not external.is_empty() and storage.has_point(_pointer):
			box_page = clampi(box_page + step,0,_last_box_page())
		else:
			page = clampi(page + step,0,_last_page())
		return
	var cell := _at(_pointer)
	if terminal_mode and event.button_index == MOUSE_BUTTON_RIGHT:
		if event.pressed and not cell.get("item_id","").is_empty():
			_quick(cell)
		return
	if event.button_index == MOUSE_BUTTON_RIGHT and not event.pressed and _right_drag:
		_right_drag = false
		_pressed = false
		if _dragging and _release_outside():
			return
		if _dragging and not cell.is_empty() and cell.item_id != cursor.item_id:
			_place(cell)
		_dragging = false
		return
	if event.button_index == MOUSE_BUTTON_RIGHT and event.pressed:
		if not cursor.is_empty():
			_place(cell,true)
		elif not cell.get("item_id", "").is_empty():
			if event.ctrl_pressed and _can_split(cell):
				_split = cell
				_digits = str(int(cell.quantity) >> 1)
				_replace_digits = true
			elif event.shift_pressed:
				if _can_split(cell):
					split_requested.emit(cell, int(cell.quantity) >> 1)
				else:
					notify_user("Нужно хотя бы две единицы материала", true)
			else:
				_begin_carry(cell,MOUSE_BUTTON_RIGHT)
	if event.button_index != MOUSE_BUTTON_LEFT:
		return
	if not event.pressed:
		if _dragging and not _release_outside():
			_place(cell)
		_pressed = false
		return
	if not terminal_mode and (_release_outside() or _toolbar()):
		return
	if event.shift_pressed and not cell.get("item_id","").is_empty():
		_quick(cell)
		return
	if not terminal_mode and event.double_click and cell.get("definition_id") == "item/grip/crate" and cell.area != "external":
		_cancel()
		crate_requested.emit(cell)
	elif not terminal_mode and _close_rect().has_point(_pointer):
		close_requested.emit()
	elif not cursor.is_empty():
		_place(cell)
	elif not cell.get("item_id","").is_empty():
		_begin_carry(cell,MOUSE_BUTTON_LEFT)
	elif cell.get("area") == "hotbar":
		select_requested.emit(cell.source_slot_index)

func _input(event: InputEvent) -> void:
	if terminal_mode or not _open or not event is InputEventKey or not event.pressed or event.echo:
		return
	var key: int = event.physical_keycode if event.physical_keycode else event.keycode
	if not _split.is_empty():
		if key in [KEY_ESCAPE,KEY_TAB]:
			_cancel()
		elif key in [KEY_ENTER,KEY_KP_ENTER]:
			_finish_split()
		elif key == KEY_BACKSPACE:
			_digits = _digits.left(-1)
			_replace_digits = false
		elif key >= KEY_0 and key <= KEY_9:
			var next := ("" if _replace_digits else _digits) + str(key - KEY_0)
			if next.length() <= 15:
				_digits = next
			_replace_digits = false
		get_viewport().set_input_as_handled()
		queue_redraw()
		return
	if key == KEY_ESCAPE and not cursor.is_empty():
		_cancel()
	elif key in [KEY_TAB, KEY_ESCAPE]:
		close_requested.emit()
	elif key == KEY_G:
		var cell := _at(_pointer) if cursor.is_empty() else cursor
		var carried := transfer.remaining_quantity
		_cancel()
		if carried > 0 and Harvest.stackable(cell.definition_id):
			partial_drop_requested.emit(cell,carried)
		elif event.shift_pressed and _can_split(cell):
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
	return cell.get("quantity", 0) > 1 and Harvest.stackable(cell.definition_id)


func _amount(cell: Dictionary) -> String:
	if cell.definition_id.begins_with("item/harvest/wood/"):
		return "%d мл" % cell.quantity if cell.quantity < 1000 else "%s л" % String.num(cell.quantity / 1000.0, 3)
	return "× %d" % cell.quantity


func _cell(actual: Dictionary) -> void:
	var cell := preview_cell(actual)
	var rect := rect_for(cell)
	var focus := _open and rect.has_point(_pointer)
	var marked: bool = cell.selected or cursor.get("item_id") == cell.item_id
	var fill := Color("284e50") if marked else (CELL if _open else Color("13212beb"))
	_box(rect, Color("395565") if focus else fill, AMBER if focus else (MINT if marked else LINE))
	var middle := rect.get_center()
	if cell.area == "hotbar":
		_text(str((cell.source_slot_index + 1) % 10),rect.position + Vector2(7,21),18,MINT if marked else SUB)
		middle.y += 4
	if not is_same(cell, actual):
		draw_circle(rect.position + Vector2(8,8), 3, MINT)
	var shown: int = cell.quantity
	if not cursor.is_empty() and cursor.item_id == actual.item_id:
		shown -= transfer.remaining_quantity
	if cell.item_id.is_empty() or shown <= 0:
		draw_circle(middle, 2.2, LINE)
	else:
		Icons.paint(self,cell.definition_id,middle,rect.size.x / 119.0)
		if cell.quantity > 1 or Harvest.is_batch(cell.definition_id):
			_text(_amount(cell.merged({"quantity":shown},true)), Vector2(rect.position.x+3, rect.end.y-7), 15, TEXT, int(rect.size.x)-6, HORIZONTAL_ALIGNMENT_RIGHT)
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
	if _item_totals.is_empty():
		_item_totals = _measure_items()
	return {"kg":kg + _item_totals.kg,"litres":litres + _item_totals.litres,"complete":_item_totals.complete}


func _measure_items() -> Dictionary:
	var kg := 0.0
	var litres := 0.0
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


func _button(rect: Rect2, label: String, accent := false) -> void:
	var hover := rect.has_point(_pointer)
	_box(rect, Color("295252") if hover or accent else CELL, MINT if hover else LINE, 7)
	_text(label,rect.position + Vector2(0,rect.size.y * 0.5 + 7),18,MINT if accent else TEXT,int(rect.size.x),HORIZONTAL_ALIGNMENT_CENTER)


func _draw_split() -> void:
	draw_rect(Rect2(Vector2.ZERO,size),Color("06131ac9"))
	_box(Rect2(568,270,464,300),Color("142832"),LINE,18)
	_text("Разделить  ·  " + _split.display_name,Vector2(610,316),24,TEXT,380)
	var unit := " мл" if _split.definition_id.begins_with("item/harvest/wood/") else " шт."
	var amount := int(_digits)
	var valid: bool = amount > 0 and amount < _split.quantity
	_text(_digits + unit + "  из  " + str(int(_split.quantity)),Vector2(610,371),28,MINT if valid else AMBER,385)
	_text("Цифры или колесо мыши",Vector2(610,405),18,SUB)
	var fraction := clampf((amount - 1.0) / maxi(1,int(_split.quantity)-2),0,1)
	var end := SLIDER.position.x + SLIDER.size.x * fraction
	draw_line(Vector2(614,438),Vector2(986,438),LINE,6)
	draw_line(Vector2(614,438),Vector2(end,438),MINT,6)
	draw_circle(Vector2(end,438),10,MINT)
	_button(SPLIT_CANCEL,"Отмена")
	_button(SPLIT_OK,"Разделить",valid)


func _terminal_inventory() -> void:
	_box(Rect2(32,184,775,656),Color("10202a"),LINE,16)
	_box(TERMINAL_STORAGE,Color("10202a"),LINE,16)
	_text("Рюкзак", Vector2(56,230),30)
	var used := bag.filter(func(c): return not c.item_id.is_empty()).size()
	_text("%d / %d" % [used,bag.size()],Vector2(620,230),24,MINT,155,HORIZONTAL_ALIGNMENT_RIGHT)
	_text("Быстрый доступ",Vector2(56,657),24)
	if _last_page() > 0:
		_text("Колесо мыши   %d / %d" % [page+1,_last_page()+1],Vector2(395,230),19,SUB)
	for cell in _visible_bag() + bar:
		_cell(cell)
	_text("Контейнер",Vector2(856,230),30)
	if terminal_ready and not external.is_empty():
		var stored := external.filter(func(c): return not c.item_id.is_empty()).size()
		_text("%d / %d" % [stored,external.size()],Vector2(1075,230),24,MINT,106,HORIZONTAL_ALIGNMENT_RIGHT)
		if _last_box_page() > 0:
			_text("Колесо мыши   %d / %d" % [box_page+1,_last_box_page()+1],Vector2(847,808),19,SUB,343,HORIZONTAL_ALIGNMENT_CENTER)
		for cell in _visible_box():
			_cell(cell)
		var info := _at(_pointer) if cursor.is_empty() else cursor
		if not info.get("item_id","").is_empty():
			_text(info.display_name,Vector2(847,732),23,TEXT,343,HORIZONTAL_ALIGNMENT_CENTER)
			_text(info.get("storage",_amount(info)),Vector2(847,768),21,SUB,343,HORIZONTAL_ALIGNMENT_CENTER)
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
		var wide := not external.is_empty()
		_box(_panel(),Color("10202afc"),LINE,24)
		_box(Rect2(115,92,8,36) if wide else Rect2(222,104,8,36),MINT)
		_text("Рюкзак", Vector2(141,125) if wide else Vector2(250,137),40)
		if wood_litres > 0.0:
			_text("Древесина  %.2f л · %.2f кг" % [wood_litres, wood_kg],Vector2(115,562) if wide else Vector2(445,135),21,AMBER,432)
		if _last_page() > 0:
			_text("Колесо мыши   ·   Страница %d / %d" % [page+1, _last_page()+1], Vector2(115,522) if wide else Vector2(222,602),19,SUB)
		var total := totals()
		var label := "Всего" if total.complete else "Учтено"
		_text("%s  %.3f кг · %.3f л" % [label, total.kg, total.litres],Vector2(221 if wide else 456,650),21,MINT,560,HORIZONTAL_ALIGNMENT_RIGHT)
		_button(WIDE_SORT if wide else SORT_BAG,"Сортировать")
		_button(WIDE_MERGE if wide else MERGE_BAG,"Объединить")
		var count := _count
		_text("Занято  %d" % count,Vector2(410,119) if wide else Vector2(877,135),21,MINT,170,HORIZONTAL_ALIGNMENT_RIGHT)
		_box(_close_rect(), CELL, MINT if _close_rect().has_point(_pointer) else LINE)
		_text("Закрыть   ×", Vector2(636,116) if wide else Vector2(1230,126),22,TEXT,145,HORIZONTAL_ALIGNMENT_CENTER)
		for cell in _visible_bag():
			_cell(cell)
		var info := _at(_pointer) if cursor.is_empty() else cursor
		if deposits.is_empty() and external.is_empty() and info.get("item_id","").is_empty():
			for cell in bar:
				if cell.selected:
					info = cell
		_box(STORAGE if wide else BOX_PANEL, Color("192d39"))
		if not external.is_empty():
			var portable := chest_id.begins_with("container/cargo/")
			var title := "Ящик" if portable else "Сундук " + chest_id.get_file()
			if Station.industrial(chest_id):
				title = "Пром. ящик"
			_text(title,Vector2(945 if _last_box_page() > 0 else 845,120),23,MINT,160)
			_button(SORT_BOX,"Сортировать")
			_button(MERGE_BOX,"Объединить")
			if portable:
				_text("Груз  %.3f кг" % cargo.get(chest_id.trim_prefix("container/cargo/"), 0.0), Vector2(845,595),17,SUB,292)
			var stored := _stored
			_text("%d / %d" % [stored, external.size()], Vector2(1050, 120), 21, SUB, 100, HORIZONTAL_ALIGNMENT_RIGHT)
			if _last_box_page() > 0:
				_button(PREV,"‹")
				_button(NEXT,"›")
				_text("Страница %d / %d" % [box_page+1,_last_box_page()+1],Vector2(845,666),17,SUB,226,HORIZONTAL_ALIGNMENT_CENTER)
			for cell in _visible_box():
				_cell(cell)
			_text(info.get("display_name", "") if not info.get("item_id", "").is_empty() else "Shift + ЛКМ   Переложить",
				Vector2(115,602),22,TEXT,330)
			if not info.get("item_id", "").is_empty():
				var measures := measures_for(info)
				if not measures.is_empty():
					_text("%.3f кг · %.3f л" % [measures.kg, measures.litres], Vector2(450,602),19,MINT,331,HORIZONTAL_ALIGNMENT_RIGHT)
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
			if info.definition_id == "item/earth/wrench":
				_text("В быстрый слот → ЛКМ снять",Vector2(1071,552),17,SUB,293)
			elif Modules.part_for(info.definition_id):
				_text("В быстрый слот → ЛКМ на багги",Vector2(1071,552),17,SUB,293)
				_text("Вернуть на штатное место",Vector2(1071,577),17,SUB,293)
			elif Modules.HULL.has(info.definition_id):
				_text("R поворот • ЛКМ установить",Vector2(1071,552),17,SUB,293)
			elif info.definition_id == "item/earth/passenger-seat":
				_text("В быстрый слот → R поворот",Vector2(1071,552),17,SUB,293)
				_text("ЛКМ на верхнюю грань",Vector2(1071,577),17,SUB,293)
			elif kind == "crate":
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
		_text("Быстрый доступ",Vector2(115,650) if wide else Vector2(222,650),26)
		if not wide:
			_text("1 – 0    Выбрать слот",Vector2(1080,650),20,SUB,298,HORIZONTAL_ALIGNMENT_RIGHT)
		var hint := "ЛКМ   Переместить      ·      ПКМ   Взять половину      ·      G   Выложить      ·      Tab   Закрыть"
		if info.get("definition_id") == "item/grip/crate" and info.area != "external" and cursor.is_empty():
			hint = "Двойной щелчок   Открыть или закрыть ящик      ·      G   Выложить      ·      Tab   Закрыть рюкзак"
		elif _can_split(info) and cursor.is_empty():
			hint = "ПКМ   Половина      ·      Ctrl + ПКМ   Количество      ·      Shift + ЛКМ   Перенести"
		elif not cursor.is_empty():
			var action := "ПКМ   По одной" if Harvest.stackable(cursor.definition_id) else "Цифра   Быстрый доступ"
			hint = action + "      ·      За рамку   Выбросить      ·      Esc   Отмена"
			if not _panel().has_point(_pointer):
				hint = "Выбросить в мир      ·      Esc   Отмена"
				_box(_panel(),Color.TRANSPARENT,AMBER,24)
		_text(hint if _message.is_empty() else _message,Vector2(182,813),20,AMBER if _error else SUB,1236,HORIZONTAL_ALIGNMENT_CENTER)
	for cell in bar:
		_cell(cell)
	if _open and not cursor.is_empty():
		Icons.paint(self,cursor.definition_id,_pointer + Vector2(20,24),0.72)
		var badge := Rect2(_pointer + Vector2(4,52),Vector2(115,30))
		_box(badge,Color("10202a"),MINT,5)
		_text(_amount(cursor.merged({"quantity":transfer.remaining_quantity},true)),badge.position+Vector2(0,22),18,TEXT,115,HORIZONTAL_ALIGNMENT_CENTER)
	if _open and not _split.is_empty():
		_draw_split()
