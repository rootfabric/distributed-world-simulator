extends "res://scripts/research/fabric_planet/storage_menu.gd"

const Box = preload("res://scripts/research/fabric_planet/toolbox.gd")
const NAMES := {"hammer":"Молоток","wrench":"Ключ","scrap":"Лом","tray":"Кассета","holder":"Держатель"}
const OPS := ["scrap","loose","holder","fasten","tray","divide","remove"]
const LABELS := ["Лом","Инструмент","Держатель","Закрепить","Кассета","Перегородка","Вынуть"]
const HINTS := ["Лом занимает одну клетку","Инструмент лежит свободно","Закрепите держатель на дне",
	"Выберите пустой держатель","Кассета с двумя гнёздами занимает 3 × 2",
	"Выберите клетку справа от перегородки","Нажмите на вещь, чтобы вернуть её в рюкзак"]
const STEP := Vector2(52,37)
var choice := 0
var tool := "hammer"
var rotated := false
var size_cm := Vector3i.ZERO
var current := []
var resizing := false
var grid_area: Control
var selectors := []
var controls := HBoxContainer.new()


func _ready() -> void:
	super._ready()
	columns.get_parent().add_child(controls)


class Diagram extends Control:
	var shapes := []
	var line := 0
	var preview := Rect2i()
	var allowed := false

	func _draw() -> void:
		if line:
			var x: float = line*STEP.x-2
			draw_line(Vector2(x,0),Vector2(x,size.y),Color(GOLD),4)
		for shape in shapes:
			var at: Vector2i = shape[0]
			var kind: String = shape[1]
			var turn: bool = shape[2]
			var span := Box.footprint(kind,turn)
			var rect := Rect2(Vector2(at)*STEP,Vector2(span)*STEP-Vector2(4,4)).grow(-2)
			var fixed := kind not in Box.LOOSE
			var tone := Color("22655e" if fixed else "86542c")
			draw_rect(rect,tone)
			draw_rect(rect,Color(MINT if fixed else GOLD),false,1.5)
			var centre := rect.get_center()
			if fixed:
				for p in [rect.position+Vector2(5,5),rect.end-Vector2(5,5)]:
					draw_circle(p,2,Color(MINT))
			if kind == "scrap":
				for i in 3:
					draw_line(centre+Vector2(-10,i*5-2),centre+Vector2(10,i*5-8),Color(GOLD),3)
			elif kind in Box.TOOLS:
				_draw_tool(centre,kind,turn)
			else:
				var clips: Array = shape[3]
				for i in clips.size():
					var offset := (Vector2.RIGHT if turn else Vector2.UP)*(0.5-i)*(
						STEP.x if turn else STEP.y) if clips.size()==2 else Vector2.ZERO
					var pos := centre+offset
					if clips[i] == "":
						draw_circle(pos,7,Color(MINT),false,1.5)
						draw_line(pos-Vector2(4,0),pos+Vector2(4,0),Color(MINT),1.5)
					else:
						_draw_tool(pos,clips[i],turn)

		if preview.has_area():
			var rect := Rect2(Vector2(preview.position)*STEP,Vector2(preview.size)*STEP-Vector2(4,4))
			draw_rect(rect,Color(MINT if allowed else "ff8567"),false,2.0)

	func _draw_tool(pos: Vector2, kind: String, turn: bool) -> void:
		draw_set_transform(pos,PI/2 if turn else 0.0)
		draw_line(Vector2(-19,0),Vector2(15,0),Color("ffcf92" if kind=="hammer" else PALE),5)
		if kind == "hammer":
			draw_rect(Rect2(10,-10,9,20),Color(PALE))
		else:
			draw_arc(Vector2(18,0),7,0.8,TAU-0.8,18,Color(PALE),4)
			draw_circle(Vector2(-19,0),4,Color(PALE),false,3)
		draw_set_transform(Vector2.ZERO)


func _fit(action: String, at := Vector2i.ZERO) -> void:
	var req := spec.merged({"fit":action,"at":at,"turn":rotated,"tool":tool,"dims":size_cm})
	command.emit(req)


func _hint() -> void:
	detail.text = HINTS[choice] + ("   ·   поворот 90°" if rotated and choice in [1,2,4] else "")


func _select(index: int) -> void:
	choice = index
	for i in selectors.size():
		selectors[i].modulate = Color(MINT if i==choice else PALE)
		selectors[i].text = ("✓ " if i==choice else "") + LABELS[i]
	_hint()


func _cell(at: Vector2i) -> void:
	if choice == 4 and current[0].storage.tray.is_empty():
		detail.text = "Соберите кассету слева или выньте её из ящика"
		return
	_fit(OPS[choice],at)


func _section(parent: Control, heading: String) -> VBoxContainer:
	var list := VBoxContainer.new()
	parent.add_child(list)
	list.add_theme_constant_override("separation",5)
	var label := Label.new()
	_label(label,list,14,MINT)
	label.text = heading
	return list


func _inventory(mine: Dictionary) -> void:
	var bag := _section(columns,"Рюкзак   ·   лом %d    комплекты %d" % [mine.scrap,mine.kits])
	bag.custom_minimum_size.x = 248
	var tool_line := HBoxContainer.new()
	bag.add_child(tool_line)
	for kind in Box.TOOLS:
		var n := 0
		for piece in mine.storage.tools:
			if piece.kind == kind:
				n += 1
		var b := Button.new()
		_button(b,tool_line,"%s  ×%d" % [NAMES[kind],n],_choose_tool.bind(kind),kind==tool)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var info := Label.new()
	_label(info,bag,13,PALE)
	info.text = "Новый инструмент стоит 1 лом"
	var tray: Dictionary = mine.storage.tray
	if tray.is_empty():
		_button(Button.new(),bag,"Собрать кассету  ·  1 комплект",_fit.bind("assemble"))
		return
	var header := HBoxContainer.new()
	bag.add_child(header)
	var nameplate := Label.new()
	_label(nameplate,header,14,GOLD)
	nameplate.text = "Кассета №%d" % tray.id
	nameplate.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_button(Button.new(),header,"Разобрать",_fit.bind("unpack"))
	for i in 2:
		var clip: Dictionary = tray.clips[i]
		var caption: String = "+  "+NAMES[tool] if clip.is_empty() else "Снять   %s №%d" % [NAMES[clip.kind],clip.id]
		_button(Button.new(),bag,"%d     %s" % [i+1,caption],_fit.bind("clip",Vector2i(i,0)))


func _choose_tool(kind: String) -> void:
	tool = kind
	if choice not in [1,3]:
		choice = 1
	_redraw()


func _redraw() -> void:
	previous = []
	refresh(current[0],current[1],current[2],current[3])


func _turn() -> void:
	rotated = not rotated
	_hint()
	_redraw()


func _resize() -> void:
	resizing = not resizing
	_redraw()


func _dimensions(parent: Control) -> void:
	var list := _section(parent,"Внутренние размеры, см")
	list.custom_minimum_size.x = 358
	for i in 3:
		var line := HBoxContainer.new()
		list.add_child(line)
		var label := Label.new()
		_label(label,line,14,PALE)
		label.text = ["Ширина","Глубина","Высота"][i]
		label.custom_minimum_size.x = 94
		var slider := HSlider.new()
		slider.min_value = [24,16,16][i]
		slider.max_value = [56,42,34][i]
		slider.value = size_cm[i]
		slider.custom_minimum_size = Vector2(200,34)
		line.add_child(slider)
		var value := Label.new()
		_label(value,line,15,GOLD)
		value.text = str(size_cm[i])
		slider.value_changed.connect(func(n): size_cm[i] = int(n); value.text = str(int(n)))
	_button(Button.new(),list,"Применить размеры",_fit.bind("resize"),true)


func _hover(table: Diagram, rig: Dictionary, at: Vector2i) -> void:
	var kind: String = OPS[choice]
	if at.x < 0 or rig.lean or kind not in ["scrap","loose","holder","tray"]:
		table.preview = Rect2i()
	else:
		var area := Rect2i(at,Box.footprint(kind,rotated))
		var bounds := Rect2i(Vector2i.ZERO,Box.grid(rig.dims))
		table.allowed = bounds.encloses(area) and not Box.crosses(rig.line,area)
		for shape in rig.shapes:
			if area.intersects(Rect2i(shape[0],Box.footprint(shape[1],shape[2]))):
				table.allowed = false
		table.preview = area.intersection(bounds)
	table.queue_redraw()


func _grid(rig: Dictionary, entry: Dictionary) -> void:
	var n := Box.grid(rig.dims)
	var list := _section(columns,"Петли сверху   ·   %d × %d   ·   шаг 8 см" % [n.x,n.y])
	list.custom_minimum_size.x = 362
	grid_area = Control.new()
	grid_area.custom_minimum_size = Vector2(n)*STEP-Vector2(4,4)
	list.add_child(grid_area)
	var table := Diagram.new()
	table.line = rig.line
	table.shapes = rig.shapes
	table.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for y in n.y:
		for x in n.x:
			var at := Vector2i(x,y)
			var cell := Button.new()
			_button(cell,grid_area,"",_cell.bind(at))
			cell.position = Vector2(at)*STEP
			cell.size = STEP-Vector2(4,4)
			cell.disabled = rig.lean != 0
			cell.mouse_entered.connect(_hover.bind(table,rig,at))
			cell.mouse_exited.connect(_hover.bind(table,rig,Vector2i(-1,-1)))
			cell.tooltip_text = "Позиция %d × %d" % [x+1,y+1]
			for shape in rig.shapes:
				if Rect2i(shape[0],Box.footprint(shape[1],shape[2])).has_point(at):
					var part: Dictionary = entry.pieces[shape[0]]
					cell.tooltip_text = "%s №%d" % [NAMES[part.kind],part.id]
					for clip in part.clips:
						if not clip.is_empty():
							cell.tooltip_text += "   ·   %s №%d" % [NAMES[clip.kind],clip.id]
	grid_area.add_child(table)
	table.size = grid_area.custom_minimum_size


func refresh(mine: Dictionary, row: Dictionary, entry: Dictionary, choices: int) -> void:
	if not row.get("chest",{}).has("rig"):
		if not current.is_empty():
			current.clear()
			_clear(columns)
			previous = []
			footer.text = "ЛКМ   переложить    ·    Shift + ЛКМ   стопка"
			controls.hide()
		resizing = false
		return super.refresh(mine,row,entry,choices)
	var c: Dictionary = row.chest
	var rig: Dictionary = c.rig
	current = [mine,row,entry,choices]
	next.visible = choices > 1
	var key := [row.id,entry.revision,mine.change,c.mode]
	var dim: Vector3i = rig.dims
	title.text = "Ящик №%d   ·   %d × %d × %d см" % [c.id,dim.x,dim.y,dim.z]
	status.text = "%.0f кг    ·    Крышка %.0f°    ·    Центр X / Z   %.1f / %.1f см" % [
		c.kg,rad_to_deg(c.angle),100*c.center.x,100*c.center.z]
	if entry.has("fixed"):
		status.text += "    ·    Закреплено %d" % (entry.fixed-1)
	if previous == key:
		if last_notice != mine.notice and mine.notice not in ["","Готово"]:
			detail.text = mine.notice
		last_notice = mine.notice
		return
	if spec.get("id") != row.id or entry.revision != spec.get("revision") or c.mode != "bare":
		resizing = false
		size_cm = dim
	previous = key
	spec = {"id":row.id,"revision":entry.revision,"change":mine.change}
	_clear(columns)
	_clear(actions)
	selectors.clear()
	columns.add_theme_constant_override("separation",16)
	var accessible := entry.has("pieces")
	if accessible and not rig.lean:
		_inventory(mine)
	else:
		var locked := _section(columns,"Рюкзак    ·   лом %d" % mine.scrap)
		locked.custom_minimum_size.x = 248
		var message := Label.new()
		_label(message,locked,14,PALE)
		message.text = "Монтаж приостановлен"
	if not accessible:
		var wait := _section(columns,{"bolted":"Засов закрыт","closed":"Крышка закрыта",
			"shelf":"Мешает полка","lifting":"Подъём крышки","falling":"Закрытие"}.get(c.mode,"Нет доступа"))
		wait.custom_minimum_size.x = 352
	elif resizing:
		_dimensions(columns)
	else:
		_grid(rig,entry)
	var bar := HBoxContainer.new()
	actions.add_child(bar)
	if rig.lean:
		_button(Button.new(),bar,"Выровнять",_fit.bind("level"),true)
		detail.text = "Наклон 25° " + ("влево" if rig.lean < 0 else "вправо")
	elif accessible and not resizing:
		for i in OPS.size():
			var button := Button.new()
			selectors.append(button)
			_button(button,bar,LABELS[i],_select.bind(i))
		_select(choice)
	else:
		detail.text = "Настройте пустой корпус" if resizing else "Для доступа откройте крышку"
	footer.text = "Бирюзовый — крепление     Золотой — груз     Выберите действие и клетку"
	_clear(controls)
	controls.show()
	if rig.lean:
		footer.text = "Выровняйте ящик, чтобы продолжить монтаж"
		return
	if accessible and not resizing:
		_button(Button.new(),controls,"Поворот 90°" if not rotated else "Поворот 0°",_turn)
		if rig.line:
			_button(Button.new(),controls,"Убрать стенку",_fit.bind("undivide"))
	if c.mode in ["prop","bare","bolted"] and not resizing:
		_button(Button.new(),controls,"◀ Наклон",_fit.bind("left"))
		_button(Button.new(),controls,"Наклон ▶",_fit.bind("right"))
	match c.mode:
		"closed":
			_lid(controls,"Открыть","open")
			_lid(controls,"Засов","bolt")
			_lid(controls,"Снять крышку","lid")
		"bolted":
			_lid(controls,"Отпереть","bolt")
			_lid(controls,"Нести","carry")
		"bare":
			if not resizing:
				_lid(controls,"Крышка","lid")
			if not rig.line and rig.shapes.is_empty():
				_button(Button.new(),controls,"Назад" if resizing else "Размеры",_resize)
		"prop","held":
			_lid(controls,"Закрыть","lower")
			if c.mode == "prop":
				_lid(controls,"Снять крышку","lid")


func _lid(line: Control, label: String, op: String) -> void:
	_button(Button.new(),line,label,command.emit.bind({"chest":op,"id":spec.id,"revision":spec.revision}),true)
