extends "sheet_range.gd"
const Layers = preload("layers_world.gd")
const Catalog = preload("sheet_catalog.gd")
var stacked := true
var choices := ["glass","card"]
var inspect := true
var selectors := []
var mode: Button
var view: Button


func _ready() -> void:
	super._ready()
	get_window().title = "FABRIC    /    Материалы и слои"


func _new_world() -> World:
	return Layers.new(stacked,choices)


func _hud() -> void:
	for i in 2:
		var x := 24+i*804
		_box(x,16,748,115)
		selectors.append(_button(x+18,24,710,"",_cycle.bind(i)))
		gauges.append(_label(x+24,85,"",18,MINT if i else GOLD))
	_box(24,742,1552,136)
	_tools(["1   3 кг","2   24 кг","3   84 кг"],116)
	mode = _button(525,755,238,"",_toggle)
	view = _button(773,755,168,"",_view)
	_button(951,755,140,"B   Серия",_burst)
	_button(1101,755,132,"R   Карта",_debug)
	_button(1243,755,137,"H   Сброс",_reset)
	_button(1390,755,166,"D   Показ",_reset.bind(true))
	setting = _label(46,818,"",19,MINT)
	note = _label(372,818,"",18,GOLD)
	controls = _label(46,850,"",16,DIM)


func _reset(play := false) -> void:
	inspect = true
	super._reset(play)
	note.text = "Слева — сталь вплотную к камню. Справа показан камень под ней." if stacked else "Пробел — парный удар. Q и E меняют материалы и сбрасывают образцы."
	_refresh()


func _select(i: int) -> void:
	super._select(i)
	if stacked:
		note.text = "Стреляйте слева. Справа — вид камня под сталью."


func _toggle() -> void:
	stacked = not stacked
	_reset()


func _cycle(i: int) -> void:
	if stacked:
		return
	var ids := Catalog.all().keys()
	choices[i] = ids[(ids.find(choices[i])+1)%ids.size()]
	_reset()


func _view() -> void:
	if not stacked:
		return
	inspect = not inspect
	(world as Layers).preview.visible = inspect
	look.x = 3 if inspect else 1.4
	camera.size = 7.55 if inspect else 7.15
	_orbit()
	_refresh()


func _refresh() -> void:
	super._refresh()
	var rig := world as Layers
	mode.text = "M   Два образца" if stacked else "M   Две стенки"
	view.disabled = not stacked
	view.text = ("X   Стенка" if inspect else "X   Оба вида") if stacked else "Q / E   Выбор"
	for i in 2:
		var p := rig.panels[i]
		var title := ("Лицевая стенка" if i==0 else "За сталью  ·  только просмотр") if stacked else ("Q   ◂" if i==0 else "E   ◂")
		selectors[i].disabled = stacked
		selectors[i].add_theme_color_override("font_disabled_color",Color.WHITE)
		selectors[i].text = "%s    /    %s    %.1f мм"%[title,p.profile.label,p.thickness*1000]
		var loss: float = p.lost*p.P*p.P*p.thickness*p.density+p.chipped
		gauges[i].text = "%s   ·   %.0f мм   ·   −%.2f кг   ·   %d Дж   ·   Участки  %d/%d"%[p.last,p.peak*1000,loss,rig.received[i],p.last_rebuilt,p.patches.size()]
	controls.text = "ЛКМ   удар / удерживать      Пробел   %s      Колесо   скорость      ПКМ   камера      H   сброс      В полёте  %d      Мимо  %d      Удар  %.2f мс"%[
		"центр" if stacked else "пара",flights.active.size(),flights.misses,rig.elapsed/1000.0]
	var info: Dictionary = JSON.parse_string(status)
	info.stacked = stacked
	info.ids = rig.ids
	info.inspect = inspect
	info.energy = rig.received
	info.contact = rig.touched
	status = JSON.stringify(info)


func _result(hit: Dictionary) -> void:
	super._result(hit)
	var rig := world as Layers
	if not auto and hit and stacked:
		note.text = "%s     ·     Сталь  %.0f Дж     ·     Камень  %.0f Дж"%[rig.path,rig.received[0],rig.received[1]]


func _manual_pair() -> void:
	if not stacked:
		super._manual_pair()
		return
	auto = false
	_stop_fire()
	_act({"world":Vector3(1.4,1.45,World.Plate.D)})


func _repeat_fire(dt: float) -> void:
	if not stacked or not burst:
		super._repeat_fire(dt)
		return
	delay -= dt
	if delay<=0:
		burst -= 1
		_act({"world":Vector3(0.35+0.42*(5-burst),1.45,World.Plate.D)})
		delay = INTERVAL


func _demo_step() -> void:
	if not stacked:
		timer = 0.52
		match stage:
			1,2,3,4,5:
				_choose(0)
				note.text = "Сверху — один лёгкий удар и серия из четырёх по одной точке."
				_pair(0.70 if stage==1 else 2.10,2.03)
			6,7:
				_choose(1 if stage==6 else CALIBER)
				note.text = "Снизу — 24 кг и крупный калибр."
				_pair(0.70 if stage==6 else 2.10,0.88)
			_:
				auto = false
				note.text = "Показ завершён. Q и E меняют материалы. M — сталь на камне."
				_refresh()
		return
	timer = 0.65
	match stage:
		1,2:
			_choose(1)
			note.text = "Два удара по стали. Камень принимает часть нагрузки."
			_act({"world":Vector3(0.7,2.02,World.Plate.D)})
		3:
			_choose(2)
			note.text = "Тяжёлый удар. Оцените глубину скола на правом виде."
			_act({"world":Vector3(1.97,1.85,World.Plate.D)})
		4:
			_choose(1)
			note.text = "Повторный удар через проём в стали передаётся сразу камню."
			_act({"world":Vector3(1.97,1.85,World.Plate.D)})
		5,6:
			_choose(CALIBER)
			note.text = "Крупный калибр. Повторный выстрел направлен в пробоину."
			_act({"world":Vector3(0.83,0.92,World.Plate.D)})
		_:
			auto = false
			note.text = "Слева — две стенки вплотную. Справа — повреждения камня. M — стекло и картон."
			_refresh()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_Q: _cycle(0)
			KEY_E: _cycle(1)
			KEY_M: _toggle()
			KEY_X: _view()
			KEY_Z:
				if stacked:
					_view()
					return
	super._unhandled_input(event)
