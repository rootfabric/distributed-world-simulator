extends "lamp_stage.gd"
const Body = preload("power_body.gd")
const Network = Body.Network
const DEMO := ["cut","fast","fast"]
var grid: Body
var net: Network
var meter := Timer.new()
var alarm := Timer.new()
var show_step := Timer.new()
var rate := 1.0
var stage := 0
var cards := []
var text := []
var mode: Label
var summary: Label
var message: Label
var source_button: Button
var motor_button: Button
var rate_button: Button
var status := ""
var last_cut_us := 0


func _ready() -> void:
	get_window().title = "FABRIC    /    Автономные гриды"
	_prepare_lamp_stage()
	look = Vector3(0.42,1.83,0)
	yaw = 0.10
	pitch = 0.19
	camera.size = 12.0
	_orbit()
	add_child(meter)
	add_child(alarm)
	add_child(show_step)
	meter.wait_time = 0.20
	meter.timeout.connect(_readout)
	alarm.one_shot = true
	alarm.process_callback = Timer.TIMER_PROCESS_PHYSICS
	alarm.timeout.connect(_event)
	show_step.wait_time = 2.1
	show_step.timeout.connect(_step)
	_hud()
	_reset("--demo" in OS.get_cmdline_user_args())


func _hud() -> void:
	for i in 2:
		var x := 28+1036*i
		_box(x,22,508,151)
		_label(x+22,37,"A     /     ГЕНЕРАТОР" if i==0 else "Б     /     ДВИГАТЕЛЬ",18,GOLD if i==0 else MINT)
		cards.append(_label(x+22,73,"",22,Color.WHITE))
		text.append(_label(x+22,119,"",17,DIM))
	_box(554,22,492,151)
	_label(578,37,"FABRIC     /     ПИТАНИЕ ГРИДА",17,MINT)
	mode = _label(578,72,"",23,Color.WHITE)
	summary = _label(578,119,"",17,DIM)
	_box(28,718,1544,158)
	_button(46,735,216,"Пробел   Разлом",_manual.bind("cut"))
	_button(273,735,168,"R   Собрать",_manual.bind("restore"))
	source_button = _button(452,735,198,"",_manual.bind("gen"))
	motor_button = _button(661,735,204,"",_manual.bind("motor"))
	rate_button = _button(876,735,157,"",_manual.bind("fast"))
	_button(1044,735,154,"H   Сброс",_reset)
	_button(1209,735,159,"D   Показ",_reset.bind(true))
	_button(1379,735,171,"C   Заряд",_manual.bind("charge"))
	message = _label(51,802,"",19,GOLD)
	_label(51,838,"ЛКМ   выбить деталь        1–4   фонари        Q / W   батареи A / Б        ПКМ   повернуть камеру        T   ускорить расход",17,DIM)


func _reset(demo := false) -> void:
	alarm.stop()
	show_step.stop()
	if grid:
		grid.free()
	grid = Body.new()
	add_child(grid)
	grid.settled.connect(_settled)
	net = grid.net
	stage = 0
	rate = 1.0
	last_cut_us = 0
	message.text = "Одна шина. Генератор питает четыре фонаря и двигатель. Избыток пополняет обе батареи."
	if demo:
		show_step.start()
	_schedule()


func _elapsed() -> float:
	return 0.0 if alarm.is_stopped() else maxf(0,alarm.wait_time-alarm.time_left)*rate


func _schedule() -> void:
	alarm.stop()
	if is_finite(net.deadline):
		alarm.start(maxf(0.000001,net.deadline/rate))
	grid.refresh()
	if alarm.is_stopped() and not grid.active:
		meter.stop()
	else:
		meter.start()
	_readout()


func _settled() -> void:
	if alarm.is_stopped():
		meter.stop()
	_readout()


func _event() -> void:
	net.consume(net.deadline)
	message.text = "Изменился баланс энергии. Устройства получают питание только внутри своего грида."
	_schedule()


func _step() -> void:
	var key: String = DEMO[stage]
	stage += 1
	if stage>=DEMO.size():
		show_step.stop()
	_action(key)


func _manual(key: String) -> void:
	show_step.stop()
	_action(key)


func _action(key: String) -> void:
	net.consume(_elapsed())
	alarm.stop()
	match key:
		"cut":
			var start := Time.get_ticks_usec()
			var hit := grid.separate()
			last_cut_us = Time.get_ticks_usec()-start
			message.text = "Разлом. Сравните расход обеих батарей." if hit else "Соединение уже разорвано."
			if hit:
				_dust({"point":Vector3(0,0.34,0.57),"normal":Vector3.UP},true)
		"restore":
			grid.restore()
			message.text = "Связи восстановлены. Заряды и запас генератора сохранены."
		"fast":
			rate = 10.0 if rate==1.0 else 1.0
			message.text = "Время электросети   ×%d. Скорость движения фрагментов прежняя."%rate
		"charge":
			message.text = "Остаток генератора   %.1f Дж     /     Работа на валу   %.1f Дж     /     Потери мотора   %.1f Дж"%[net.generators[net.ids.gen].joules,net.shaft_j(net.ids.motor),net.work_j[net.ids.motor]-net.shaft_j(net.ids.motor)]
		_:
			if key.begins_with("hit/"):
				var id: int = net.ids[key.trim_prefix("hit/")]
				var where: Vector3 = grid.shapes[id].global_position
				var hit := grid.strike(id,480)
				message.text = "Деталь отделена. Нагрузка пересчитана." if hit else "У детали больше нет связей."
				if hit:
					_dust({"point":where,"normal":Vector3.UP},true)
			elif net.ids.has(key):
				net.switch_device(net.ids[key])
				message.text = "Переключено устройство. Гридов    %d"%net.groups.size()
	_schedule()


func _readout() -> void:
	var elapsed := _elapsed()
	grid.indicators(elapsed)
	var generator: int = net.ids.gen
	var motor: int = net.ids.motor
	var generated := -float(net.rates.get(generator,0))
	var motor_on := net.lit.has(motor)
	var a := net.preview(net.ids.cell_a,elapsed)
	var b := net.preview(net.ids.cell_b,elapsed)
	var reserve := net.preview(generator,elapsed)
	var bulbs := net.lit.size()-int(motor_on)
	var joined: bool = net.owner[net.ids.foot]==net.owner[net.ids.sled]
	for i in 2:
		var cell: int = net.ids.cell_a if i==0 else net.ids.cell_b
		var amount := a if i==0 else b
		var flow: float = net.rates.get(cell,0.0)
		var suffix := "вне шины" if not net.enabled[cell] else "%+.1f Вт"%flow
		cards[i].text = "Батарея  %.0f / 1200 Дж      %s"%[amount,suffix]
	text[0].text = "Выработка   %.0f Вт      Запас   %.0f Дж"%[generated,reserve]
	text[1].text = "Мотор   "+("40 Вт     Вал   %.0f Вт"%net.shaft_w(motor) if motor_on else ("нет питания" if net.enabled[motor] else "выключен"))
	mode.text = "Гридов   %d      Фонарей   %d / 4"%[net.groups.size(),bulbs]
	summary.text = "Нагрузка   %.0f Вт      Разлом   %.2f мс"%[net.watts,last_cut_us/1000.0]
	source_button.text = "G   Генератор  "+("+" if net.enabled[generator] else "−")
	motor_button.text = "M   Мотор  "+("+" if net.enabled[motor] else "−")
	rate_button.text = "T   Время ×%d"%rate
	status = JSON.stringify({"groups":net.groups.size(),"bodies":grid.objects.size(),"moving":grid.active.size(),
		"joined":joined,"lamps":bulbs,"motor":motor_on,"draw":net.watts,"generation":generated,
		"a":a,"b":b,"fuel":reserve,"rate":rate,"stage":stage,"auto":not show_step.is_stopped(),
		"flow_a":net.rates.get(net.ids.cell_a,0),"flow_b":net.rates.get(net.ids.cell_b,0)})


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		var keys := {KEY_SPACE:"cut",KEY_R:"restore",KEY_G:"gen",KEY_M:"motor",KEY_C:"charge",KEY_T:"fast",KEY_Q:"cell_a",KEY_W:"cell_b"}
		if keys.has(event.keycode):
			_manual(keys[event.keycode])
		elif event.keycode>=KEY_1 and event.keycode<=KEY_4:
			_manual("lamp"+str(event.keycode-KEY_1+1))
		elif event.keycode in [KEY_H,KEY_D]:
			_reset(event.keycode==KEY_D)
	if event is InputEventMouseMotion and event.button_mask&MOUSE_BUTTON_MASK_RIGHT:
		yaw = clampf(yaw-event.relative.x*0.006,-1.18,1.18)
		pitch = clampf(pitch+event.relative.y*0.005,0.02,0.75)
		_orbit()
	if event is InputEventMouseButton and event.button_index==MOUSE_BUTTON_LEFT and event.pressed:
		var id := grid.pick(camera.project_ray_origin(event.position),camera.project_ray_normal(event.position))
		if id>=0:
			_manual("hit/"+net.graph.parts[id].key)
