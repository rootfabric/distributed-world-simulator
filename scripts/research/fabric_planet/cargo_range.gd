extends "lamp_stage.gd"
const Crate = preload("cargo_box.gd")
const Model = preload("cargo_model.gd")
const PRESETS := [0,1,10,100,1000]
const RULES := ["Только сумма объёмов", "Каждая вещь занимает ячейки", "Габариты крупных + объём мелких"]
var boxes := []
var bag: Array
var selected := 0
var preset := 4
var opened := false
var tilted := false
var sorted := false
var status := ""
var cards := []
var stats := []
var gauges := []
var labels := []
var timers := []
var targets := [1,1,1]
var keys := {}
var rows := []
var order := []
var menu := Control.new()
var help := Control.new()
var feedback: Label


func _ready() -> void:
	DisplayServer.window_set_title("FABRIC    /    Контейнеры     ·     А   Б   В")
	_prepare_lamp_stage()
	camera.size = 4.72
	look = Vector3(0,0.071,0)
	yaw = 0
	pitch = 0.84
	_orbit()
	_build_ui()
	_reset()


func _build_ui() -> void:
	for i in 3:
		var x := 14+i*528
		_box(x,14,516,145)
		cards.append(_button(x+12,24,492,"",_select.bind(i)))
		stats.append(_label(x+20,80,"",18,Color.WHITE))
		timers.append(_label(x+377,82,"",17,DIM))
		var gauge := ColorRect.new()
		gauge.position = Vector2(x+20,113)
		gauge.color = Color(Crate.PALETTE[i])
		ui.add_child(gauge)
		gauges.append(gauge)
		labels.append(_label(x+20,122,"",18,DIM))
	ui.add_child(help)
	_panel(help,18,555,1564,212)
	_note(help,44,574,"FABRIC     /     СРАВНЕНИЕ КОНТЕЙНЕРОВ",20,MINT)
	_note(help,44,615,"Выберите ящик сверху и откройте его клавишей E. Попробуйте убрать доску длиной 90 см.",25,Color.WHITE)
	_note(help,44,664,"D  проверит доску сразу во всех ящиках без переноса.      T  изменит размер выбранного ящика.",20,DIM)
	_note(help,44,706,"Закрыто     •     одно тело на ящик     /     груз без отдельных тел и отрисовки     /     красная метка при наклоне показывает центр масс",19,DIM)
	ui.add_child(menu)
	for side in 2:
		var x := 18+side*789
		_panel(menu,x,555,775,212)
		_note(menu,x+20,562,"РЮКЗАК    →    ПОЛОЖИТЬ" if side==0 else "ЯЩИК    →    ЗАБРАТЬ",18,MINT if side==0 else GOLD)
		for j in Model.NAMES.size():
			var b := _button(x+12+379*(j%2),595+41*floori(j/2.0),370,"",_move.bind(side,j))
			b.size.y = 36
			b.add_theme_font_size_override("font_size",17)
			b.reparent(menu,false)
			rows.append(b)
		_note(menu,x+393,724,"Shift + клик    ·    вся группа" if side==0 else "S    ·    порядок по объёму",17,DIM)
	_box(18,775,1564,110)
	feedback = _label(37,781,"",20,GOLD)
	var x := 32
	for spec in [[KEY_E,202,"",_toggle],[KEY_D,204,"D   Проба доски",_probe],[KEY_N,203,"",_preset],
			[KEY_T,196,"T   Размер",_resize],[KEY_L,180,"L   Наклон",_tilt],
			[KEY_S,224,"S   Сортировка",_sort],[KEY_H,180,"H   Сначала",_reset]]:
		keys[spec[0]] = _button(x,820,spec[1],spec[2],spec[3])
		x += spec[1]+13


func _panel(parent: Control,x: int,y: int,w: int,h: int) -> void:
	_box(x,y,w,h)
	ui.get_child(-1).reparent(parent,false)


func _note(parent: Control,x: int,y: int,s: String,px: int,c: Color) -> void:
	_label(x,y,s,px,c).reparent(parent,false)


func _reset() -> void:
	for box in boxes:
		box.free()
	boxes.clear()
	for i in 3:
		var box := Crate.new()
		box.position.x = (i-1)*1.56
		add_child(box)
		box.setup(i,PRESETS[preset],i+1)
		boxes.append(box)
	bag = Model.samples()
	targets = [1,1,1]
	for timer in timers:
		timer.text = ""
	selected = 0
	tilted = false
	opened = false
	sorted = false
	_refresh("Одинаковый старт   •   %d шт. в каждом ящике.     1 / 2 / 3   выбрать     E   открыть     D   сравнить" % PRESETS[preset])


func _select(index: int) -> void:
	if selected != index:
		boxes[selected].display(false)
		selected = index
		boxes[selected].display(opened)
	_refresh(Model.TITLES[index]+"     •     "+RULES[index])


func _timing(start: int) -> void:
	timers[selected].text = "%.3f мс" % ((Time.get_ticks_usec()-start)/1000.0)


func _toggle() -> void:
	var start := Time.get_ticks_usec()
	opened = not opened
	boxes[selected].display(opened)
	_timing(start)
	_refresh("Выберите предмет. Перенос по одной вещи или всей группой с Shift." if opened else "Крышка закрыта. Внутренние модели удалены.")


func _move(side: int, row: int) -> void:
	var start := Time.get_ticks_usec()
	var box: Crate = boxes[selected]
	var k: int = order[row]
	var source: Array = bag if side == 0 else box.model.items
	var amount: int = source[k].size() if Input.is_key_pressed(KEY_SHIFT) else 1
	var result := box.model.transfer(bag,k,amount,side==0)
	if not result.ok:
		_timing(start)
		_refresh("Отказ   •   "+result.reason+".   Состав сохранён.")
		return
	box.apply()
	_timing(start)
	_refresh("%s   × %d    →    %s     •     масса ящика %.3f кг" % [Model.NAMES[k],amount,Model.TITLES[selected] if side==0 else "рюкзак",result.kg])


func _resize() -> void:
	var start := Time.get_ticks_usec()
	var box: Crate = boxes[selected]
	var index: int = targets[selected]
	targets[selected] = (index+1)%Model.SIZES.size()
	if targets[selected] == box.model.size_index:
		targets[selected] = (targets[selected]+1)%Model.SIZES.size()
	var result := box.model.resize(index)
	if not result.ok:
		_timing(start)
		_refresh("Размер не изменён   •   "+result.reason+".   Уберите часть груза.")
		return
	box.apply()
	_timing(start)
	_refresh("Ящик изменён, вещи уложены заново. Вместимость %.0f л." % (result.capacity/1000.0))


func _probe() -> void:
	var parts := []
	for i in 3:
		var result: Dictionary = boxes[i].model.probe(0)
		parts.append(["А","Б","В"][i]+"   "+("входит" if result.ok else result.reason.replace("Доска не помещается по осям или нет опоры","нет укладки")))
	_refresh("Доска 90 см    /    "+"     •     ".join(parts))


func _preset() -> void:
	preset = (preset+1)%PRESETS.size()
	_reset()


func _tilt() -> void:
	tilted = not tilted
	for box in boxes:
		box.set_tilt(tilted)
	_refresh("Наклон 18°   •   красная метка — проекция центра масс на фасад. Груз зафиксирован." if tilted else "Ящики выровнены.")


func _sort() -> void:
	sorted = not sorted
	_refresh("Список по объёму одной вещи" if sorted else "Исходный порядок списка")


func _refresh(message: String) -> void:
	menu.visible = opened
	help.visible = not opened
	feedback.text = message
	keys[KEY_E].text = "E   Закрыть" if opened else "E   Открыть"
	keys[KEY_N].text = "N   Набор  %d" % PRESETS[preset]
	keys[KEY_S].disabled = not opened
	keys[KEY_T].text = "T   →   %d л" % (Model.volume(Model.SIZES[targets[selected]])/1000)
	for i in 3:
		var model: Model = boxes[i].model
		var d := model.data
		cards[i].text = ("%d     " % (i+1))+Model.TITLES[i]+("     ●" if selected==i else "")
		cards[i].add_theme_color_override("font_color",Color(Crate.PALETTE[i]) if selected==i else DIM)
		stats[i].text = "%d шт.     %.3f / %.0f л     %.3f кг" % [d.units,d.used/1000.0,d.capacity/1000.0,d.kg]
		gauges[i].size = Vector2(476.0*d.used/d.capacity,5)
		var dim: Vector3i = Model.SIZES[model.size_index]
		labels[i].text = "%d×%d×%d см    ·    " % [dim.x,dim.y,dim.z]+RULES[i]
	var current: Model = boxes[selected].model
	order = Model.ORDER if sorted else range(Model.NAMES.size())
	if opened:
		for i in rows.size():
			var k: int = order[i%order.size()]
			var n: int = bag[k].size() if i<order.size() else current.items[k].size()
			var d: Vector3i = Model.DIM[k]
			var title := "%s    %d×%d×%d см    × %d" % [Model.NAMES[k],d.x,d.y,d.z,n]
			if rows[i].text != title:
				rows[i].text = title
			rows[i].disabled = n == 0
	status = JSON.stringify({"selected":selected,"opened":opened,"tilted":tilted,"units":current.data.units,
		"size":current.size_index,"revision":current.revisions,"sorted":sorted,"message":message})


func _unhandled_key_input(event: InputEvent) -> void:
	if not event.pressed or event.echo:
		return
	if event.keycode in [KEY_1,KEY_2,KEY_3]:
		_select(event.keycode-KEY_1)
	elif keys.has(event.keycode) and not keys[event.keycode].disabled:
		keys[event.keycode].pressed.emit()
