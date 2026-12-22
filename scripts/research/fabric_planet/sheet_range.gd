extends "breach_range.gd"
const Sheets = preload("sheet_world.gd")
var gauges: Array[Label] = []


func _ready() -> void:
	super._ready()
	get_window().title = "FABRIC    /    Железо и сталь"


func _new_world() -> World:
	return Sheets.new()


func _hud() -> void:
	for i in 2:
		var x := 24+i*804
		_box(x,22,748,96)
		_label(x+24,34,"СТАЛЬ     /     6 мм" if i else "ЖЕЛЕЗО     /     6 мм",19,MINT if i else GOLD)
		gauges.append(_label(x+24,70,"",19,Color.WHITE))
	_box(24,742,1552,136)
	_tools(["1   3 кг","2   24 кг","3   84 кг"],126)
	_button(555,755,170,"Пробел   Пара",_manual_pair)
	_button(736,755,165,"B   Серия ×6",_burst)
	_button(912,755,208,"R   Деформация",_debug)
	_button(1132,755,168,"H   Сброс",_reset)
	_button(1312,755,241,"D   Сравнение",_reset.bind(true))
	setting = _label(46,818,"",19,MINT)
	note = _label(400,818,"",19,GOLD)
	controls = _label(46,849,"",16,DIM)


func _reset(play := false) -> void:
	super._reset(play)
	_choose(1)
	camera.size = 7.55
	look = Vector3(3,1.45,0.15)
	yaw = 0
	pitch = 0.06
	_orbit()
	note.text = "Сравнение начнётся через секунду." if play else "Пробел — одинаковый удар по обоим листам. Повторите до разрыва."
	_refresh()


func _select(i: int) -> void:
	if i<3 or i==CALIBER:
		super._select(i)
		note.text = "Удерживайте ЛКМ или нажмите пробел для сравнения."


func _refresh() -> void:
	var rig := world as Sheets
	var data := []
	for i in 2:
		var p := rig.panels[i]
		gauges[i].text = "%s     ·     Макс. прогиб  %.0f мм     ·     Отрыв  %.2f кг     ·     Удары  %d"%[
			p.last,p.peak*1000,p.lost*p.P*p.P*p.thickness*p.density,p.hits]
		data.append({"hits":p.hits,"depth":p.peak,"lost":p.lost,"bakes":p.bakes,"tiles":p.last_rebuilt,"rebuilt":p.rebuilt})
	var mass: float = WEIGHT[_ammo()]
	setting.text = "%d кг    ×    %d м/с      %d Дж"%[mass,speed,mass*speed*speed/2]
	controls.text = "ЛКМ   выстрел / удерживать      Колесо   скорость      ПКМ   камера      Z   масштаб      В полёте  %d     Мимо  %d     Обломки  %d     Удар  %.2f мс"%[
		flights.active.size(),flights.misses,rig.debris.active.size(),rig.elapsed/1000.0]
	status = JSON.stringify({"stage":stage,"auto":auto,"busy":rig.busy() or not flights.active.is_empty() or burst>0,
		"panels":data,"shots":rig.shots,"total":rig.accounted(),"debug":rig.debug,"tool":tool,
		"fired":flights.fired,"misses":flights.misses,"peak":flights.peak,"visits":schedule.visits})


func _pair(x: float,y: float) -> void:
	if flights.active.size()+2>Salvo.MAX_ACTIVE:
		note.text = "Для пары нужны два свободных места в полёте."
		_refresh()
		return
	for i in 2:
		_act({"world":Vector3(x+i*3.2,y,World.Plate.D)})


func _manual_pair() -> void:
	auto = false
	_stop_fire()
	_pair(1.4,1.45)


func _result(hit: Dictionary) -> void:
	if not auto:
		note.text = "Снаряд прошёл мимо материала."
	if hit:
		var panel := (world as Sheets).panels[hit.uid]
		if not auto:
			note.text = "%s    /    %s"%[panel.profile.label,panel.last]
		if DisplayServer.get_name()!="headless":
			player.stream = sounds[2 if world.last_breaks else 1]
			player.play()
		schedule.wake(world)
	_refresh()


func _demo_step() -> void:
	timer = 0.48
	match stage:
		1:
			note.text = "Один удар    /    24 кг"
			_pair(0.70,2.03)
		2,3,4,5:
			note.text = "Повтор в одну точку    /    %d из 4"%(stage-1)
			_pair(2.10,2.03)
		6:
			_choose(2)
			note.text = "Широкий удар    /    84 кг"
			_pair(0.70,0.88)
		7:
			_choose(CALIBER)
			note.text = "Крупный калибр    /    2 кг"
			_pair(2.10,0.88)
		_:
			auto = false
			note.text = "Сверху — одиночный и повторные удары. Снизу — тяжёлый снаряд и крупный калибр."
			_refresh()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_SPACE:
				_manual_pair()
				return
			KEY_Z:
				camera.size = 6.6 if camera.size>7 else 7.55
				return
			KEY_T,KEY_V,KEY_G,KEY_4:
				return
	super._unhandled_input(event)
