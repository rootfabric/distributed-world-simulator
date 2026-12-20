extends CenterContainer

# The popup only issues requests. A fresh private snapshot drives every change.
signal command(spec: Dictionary)
signal dismiss
signal cycle

const Chest = preload("res://scripts/research/fabric_planet/portable_chest.gd")
const INK := "102331"
const PANEL := "1c3848"
const MINT := "69e0c6"
const GOLD := "ffd488"
const PALE := "e5f2f6"
var target_id := 0
var subject := 0
var captured := false
var previous := []
var last_notice := ""
var title := Label.new()
var status := Label.new()
var detail := Label.new()
var footer := Label.new()
var actions := HBoxContainer.new()
var columns := HBoxContainer.new()
var next := Button.new()
var spec := {}
var opened := false


class Place extends Button:
	var payload := {}
	var side := ""
	var slot := -1
	var receive: Callable
	var press_at := Vector2.ZERO
	var armed := false

	func _draw() -> void:
		if payload.is_empty():
			return
		var p := Vector2(20,size.y*0.5)
		var tint := Color("efb766") if payload.item < 0 else Color("86bfcd")
		if disabled:
			tint.a = 0.4
		if payload.item < 0:
			draw_rect(Rect2(p-Vector2(8,7),Vector2(16,15)),tint)
			draw_line(p-Vector2(0,7),p+Vector2(0,8),Color("835734"),3)
			draw_line(p-Vector2(8,3),p+Vector2(8,-3),Color("835734"),2)
		else:
			for i in 3:
				draw_line(p+Vector2(-8,i*5-3),p+Vector2(8,i*5-8),tint,3)

	# Some input providers omit the button mask on motion events. Check
	# the actual button state before starting the standard viewport drag.
	func _gui_input(event: InputEvent) -> void:
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
			armed = event.pressed and not payload.is_empty() and not disabled
			press_at = event.position
		elif armed and event is InputEventMouseMotion and press_at.distance_to(event.position) > 10:
			armed = false
			if Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) and not get_viewport().gui_is_dragging():
				var preview := Button.new()
				preview.text = text
				force_drag(payload,preview)

	func _can_drop_data(_pos: Vector2,data: Variant) -> bool:
		return data is Dictionary and data.has("side") and (side != data.side or (
			side == "box" and slot >= 0 and payload.is_empty()))

	func _drop_data(_pos: Vector2,data: Variant) -> void:
		receive.call(data,side,slot)


func _style(tone: String, margin := 8) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = Color(tone)
	s.set_corner_radius_all(7)
	s.set_content_margin_all(margin)
	return s


func _label(line: Label, parent: Control, size_px: int, tone: String) -> void:
	line.add_theme_font_size_override("font_size",size_px)
	line.add_theme_color_override("font_color",Color(tone))
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(line)


func _button(b: Button, parent: Control, caption: String, fn: Callable, accent := false) -> void:
	b.text = caption
	b.focus_mode = Control.FOCUS_NONE
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.add_theme_font_size_override("font_size",14)
	b.add_theme_stylebox_override("normal",_style(MINT if accent else "284859"))
	b.add_theme_stylebox_override("hover",_style("9df2de" if accent else "396078"))
	b.add_theme_stylebox_override("pressed",_style("458b85"))
	for state in ["font_color","font_hover_color"]:
		b.add_theme_color_override(state,Color(INK if accent else PALE))
	if fn.is_valid():
		b.pressed.connect(fn)
	parent.add_child(b)


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	var panel := PanelContainer.new()
	panel.custom_minimum_size.x = 628
	var bg := _style(INK,16)
	bg.shadow_size = 16
	bg.shadow_color = Color(0,0,0,0.5)
	panel.add_theme_stylebox_override("panel",bg)
	add_child(panel)
	var body := VBoxContainer.new()
	panel.add_child(body)
	body.add_theme_constant_override("separation",8)
	var header := HBoxContainer.new()
	body.add_child(header)
	_label(title,header,20,PALE)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_button(next,header,"Другой рядом",cycle.emit)
	_button(Button.new(),header,"Выйти  Esc",dismiss.emit)
	_label(status,body,14,GOLD)
	body.add_child(columns)
	columns.add_theme_constant_override("separation",12)
	body.add_child(actions)
	_label(detail,body,14,MINT)
	_label(footer,body,13,"b1cbd5")
	footer.text = "ЛКМ  перенести     Shift + ЛКМ  стопка     ПКМ  осмотреть     Тяни в свободное место"


func _clear(parent: Node) -> void:
	for child in parent.get_children():
		parent.remove_child(child)
		child.queue_free()


func _column(caption: String, side: String) -> VBoxContainer:
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel",_style(PANEL,10))
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	columns.add_child(panel)
	var list := VBoxContainer.new()
	panel.add_child(list)
	var heading := Label.new()
	_label(heading,list,15,MINT)
	heading.text = caption
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.custom_minimum_size = Vector2(248,172)
	list.add_child(scroll)
	var rows := VBoxContainer.new()
	rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(rows)
	rows.name = side
	return rows


func _issue(data: Dictionary, destination: String, slot: int, stack := false) -> void:
	if not opened or data.base != spec:
		detail.text = "Содержимое изменилось. Выберите вещь снова"
		return
	var request := spec.duplicate()
	request.item = data.item
	request.slot = slot
	request.move = "put" if data.side == "bag" else "take"
	if data.side == destination:
		request.move = "shift"
	elif stack:
		request.move += "_stack"
	command.emit(request)


func _place(rows: VBoxContainer, side: String, code: int, slot := -1) -> void:
	var b := Place.new()
	b.side = side
	b.slot = slot
	b.receive = _issue
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var prefix := "%d    " % (slot+1) if slot >= 0 else ""
	var label := "Свободно" if slot >= 0 else "Пусто"
	if code != 0:
		b.payload = {"side":side,"item":code,"base":spec}
		var item := "Комплект" if code < 0 else "Лом"
		prefix = "       " + prefix
		label = "%s  №%d    ·    %d кг" % [item,absi(code),4 if code < 0 else 2]
		label = label+"     →" if side == "bag" else "←    "+label
		b.tooltip_text = "Высокий комплект мешает закрыть крышку" if code < 0 else "Металлолом для сборки"
		b.gui_input.connect(func(e):
			if e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_RIGHT:
				detail.text = b.tooltip_text + "   ·   №%d" % absi(code))
		b.pressed.connect(func(): _issue(b.payload,"box" if side == "bag" else "bag",-1,
			Input.is_key_pressed(KEY_SHIFT)))
	_button(b,rows,prefix+label,Callable())
	b.disabled = not opened
	if code == 0:
		b.add_theme_stylebox_override("normal",_style("142c3b"))
		b.add_theme_color_override("font_color",Color("96b5c8"))


func _action(label: String, action: String, primary := false) -> void:
	var request := {"id":spec.id,"revision":spec.revision,"chest":action}
	if action == "all":
		request = spec.merged({"move":"all","item":0,"slot":-1})
	_button(Button.new(),actions,label,command.emit.bind(request),primary)


func refresh(mine: Dictionary, row: Dictionary, entry: Dictionary, choices: int) -> void:
	var c: Dictionary = row.get("chest",{})
	var mode: String = c.get("mode","rack")
	var angle := rad_to_deg(c.get("angle",0.0))
	var rack := mode == "rack"
	var cart := mode == "cart"
	var name_ru := "Полка" if rack else ("Тележка" if cart else "Сундук")
	title.text = "%s №%d" % [name_ru,c.get("id",row.id)]
	next.visible = choices > 1
	var state := {"bare":"Без крышки","closed":"Закрыт","bolted":"На засове","prop":"На подпорке",
		"held":"На весу","lifting":"Поднимается","falling":"Опускается",
		"shelf":"Мешает полка","cargo":"Мешает груз","cart":"На колёсах","rack":"Без крышки"}
	if rack:
		status.text = "Опоры   %.1f / %.1f Н     ·     Сюда можно класть лом" % [row.joint.left,row.joint.right]
	else:
		status.text = "%s    ·    %.0f°    ·    %.0f кг    ·    Центр массы по X / Z    %.0f / %.0f см" % [
			state[mode],angle,c.kg,c.center.x*100,c.center.z*100]
	var key := [row.id,entry.revision,mine.change,mode]
	if last_notice != mine.notice:
		last_notice = mine.notice
		if mode not in ["shelf","cargo"]:
			detail.text = mine.notice if mine.notice != "" else "Выберите вещь или перетащите её мышью"
	if previous == key:
		return
	previous = key
	spec = {"id":row.id,"revision":entry.revision,"change":mine.change}
	opened = entry.has("items")
	var pos := 0
	if columns.get_child_count():
		pos = columns.find_child("bag",true,false).get_parent().scroll_vertical
	_clear(columns)
	_clear(actions)
	var kg := 0
	for code in mine.storage.bag:
		kg += 4 if code < 0 else 2
	var bag := _column("Рюкзак    ·    %d кг" % kg,"bag")
	for code in mine.storage.bag:
		_place(bag,"bag",code)
	if mine.storage.bag.is_empty():
		_place(bag,"bag",0)
	bag.get_parent().set_deferred("scroll_vertical",pos)
	var count: int = row.joint.units if rack else c.count
	var capacity := "   ·   %d" % count + ("" if rack else " / 4")
	var box := _column(name_ru + (capacity if opened else ""),"box")
	detail.text = mine.notice if mine.notice != "" else "Выберите вещь или перетащите её мышью"
	if opened:
		for i in entry.items.size():
			_place(box,"box",entry.items[i],-1 if rack else i)
		if entry.items.is_empty():
			_place(box,"box",0)
		if count > 0:
			_action("Забрать всё","all")
	else:
		var hint := Label.new()
		_label(hint,box,15,PALE)
		hint.text = "\n    " + state[mode] + "\n    Доступ от 60°"
	match mode:
		"bolted":
			_action("Снять засов","bolt",true)
			_action("Взять сундук","carry")
		"closed","cargo":
			_action("Открыть","open",true)
			if mode == "closed":
				_action("Задвинуть засов","bolt")
			else:
				detail.text = "Высокий комплект мешает закрытию. Откройте и выньте его"
			_action("Снять крышку","lid")
		"prop","held":
			_action("Закрыть крышку","lower",true)
			if mode == "held":
				_action("Подпереть","prop")
		"shelf":
			detail.text = "Полка не даёт поднять крышку. Освободите место сверху"
		"bare":
			_action("Поставить крышку","lid")
			_action("Поставить колёса","wheels")
		"cart":
			_action("Везти","carry",true)
			_action("Снять колёса","wheels")
