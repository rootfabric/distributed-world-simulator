extends "rock_stage.gd"
const Lamp = preload("lamp_body.gd")
const Circuit = Lamp.Circuit
const TITLE := {"led1":"Светодиод 1","led2":"Светодиод 2","led3":"Светодиод 3","led4":"Светодиод 4",
	"lower":"Нижний провод","upper":"Верхний провод","return":"Обратный провод","battery":"Аккумулятор","switch":"Выключатель"}
const DEMO := ["switch","switch","led2","upper","repair","repair"]
var lamp: Lamp
var clock := Timer.new()
var charge: Label
var power: Label
var flow: Label
var state: Label
var leds := []
var toggle_button: Button
var repair_button: Button
var data: Label
var info: Label
var note: Label
var auto := false
var stage := 0
var wait := 0.0
var status := ""


func _ready() -> void:
	get_window().title = "FABRIC    /    Аккумуляторный фонарь"
	add_child(camera)
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.keep_aspect = Camera3D.KEEP_WIDTH
	get_viewport().msaa_3d = Viewport.MSAA_4X
	camera.size = 10.35
	camera.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	look = Vector3(0,1.54,0)
	yaw = 0.19
	pitch = 0.15
	distance = 10
	_orbit()
	_yard()
	add_child(player)
	for i in 3:
		sounds.append(_sound(i))
	add_child(ui)
	_hud()
	clock.wait_time = 0.2
	add_child(clock)
	clock.timeout.connect(_readout)
	_reset("--demo" in OS.get_cmdline_user_args())


func _yard() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color("263e54")
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("c6ddf9")
	env.ambient_light_energy = 0.52
	camera.environment = env
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-38,-55,0)
	sun.shadow_enabled = true
	sun.light_color = Color("bddaff")
	sun.light_energy = 0.62
	add_child(sun)
	var floor_body := StaticBody3D.new()
	var col := CollisionShape3D.new()
	col.shape = BoxShape3D.new()
	col.shape.size = Vector3(60,1,60)
	col.position.y = -0.5
	floor_body.add_child(col)
	add_child(floor_body)
	Lamp.block(self,Vector3(0,-0.51,0),Vector3(60,1,60),"334755")
	for i in range(-10,11):
		Lamp.block(self,Vector3(i,0,0),Vector3(0.009,0.002,18),"526673")
		Lamp.block(self,Vector3(0,0,i),Vector3(16,0.002,0.009),"526673")
		Lamp.block(self,Vector3(i*1.24,2,-3.8),Vector3(1.23,6,0.09),"1c3345" if i%2 else "203849")
	for y in [0.13,0.22,3.28]:
		Lamp.block(self,Vector3(0,y,-3.73),Vector3(26,0.021,0.018),"557080")
	for side in [-1,1]:
		for i in 9:
			Lamp.block(self,Vector3(side*1.28,0.002,0.24*i-0.85),Vector3(0.08,0.005,0.15),"e9a859")


func _hud() -> void:
	_box(34,32,454,254)
	_label(60,54,"FABRIC     /     F37–F39",17,MINT)
	_label(59,85,"Автономный фонарь",30,Color.WHITE)
	charge = _label(60,148,"",23,GOLD)
	power = _label(60,195,"",20,Color.WHITE)
	flow = _label(60,235,"",18,DIM)
	_box(1112,32,454,257)
	_label(1138,54,"ПАРАЛЛЕЛЬНЫЕ ВЕТВИ",17,MINT)
	state = _label(1138,87,"",25,Color.WHITE)
	for i in 4:
		leds.append(_button(1138+i*103,141,92,str(i+1),_manual.bind(Circuit.LEDS[i])))
	_label(1138,208,"1–4    Выбить светодиод",18,DIM)
	_label(1138,242,"Повторное нажатие вернёт его",17,DIM)
	_box(34,526,454,174)
	_label(60,548,"КОМПИЛЯЦИЯ",17,MINT)
	data = _label(60,584,"",18,Color.WHITE)
	_box(1112,494,454,206)
	_label(1138,516,"УПРАВЛЕНИЕ",17,MINT)
	_label(1138,552,"ЛКМ    Нажать или выбить деталь",18,Color.WHITE)
	_label(1138,588,"X    Сломать выключатель",18,DIM)
	_label(1138,620,"A    Снять аккумулятор",18,DIM)
	_label(1138,652,"ПКМ    Вращать камеру",18,DIM)
	_box(34,742,1532,134)
	toggle_button = _button(55,759,221,"",_manual.bind("switch"))
	_button(288,759,211,"Q   Низ  +",_manual.bind("lower"))
	_button(511,759,211,"W   Верх  +",_manual.bind("upper"))
	_button(734,759,211,"E   Возврат  −",_manual.bind("return"))
	repair_button = _button(957,759,195,"R   Ремонт",_manual.bind("repair"))
	_button(1164,759,171,"H   Сброс",_reset)
	_button(1347,759,193,"D   Показ",_reset.bind(true))
	note = _label(59,827,"",20,GOLD)
	info = _label(1152,828,"",18,MINT)


func _reset(play := false) -> void:
	if lamp:
		lamp.free()
	lamp = Lamp.new()
	add_child(lamp)
	lamp.settled.connect(_update)
	auto = play
	stage = 0
	wait = 1.45
	note.text = "Нажмите выключатель на столбе или выбейте один из четырёх светодиодов."
	_update()


func _readout() -> void:
	var c := lamp.circuit
	var out := c.output()
	lamp.update_gauge()
	charge.text = "Заряд    %.1f %%     /     %.0f Дж"%[c.energy*100/Circuit.CAPACITY_J,c.energy]
	power.text = "%.1f В      %.3f А      %.2f Вт"%[c.parts.battery.volts,out.amps,out.watts]
	flow.text = "До разряда    %.0f с"%(c.energy/out.watts) if out.watts>0 else "Расход энергии остановлен"
	data.text = "Сборка    1 тело     /     %.2f кг\nОбломки    %d в движении    %d в покое\nЦепь    %d сборок     /     %d мкс"%[c.kg,lamp.active.size(),lamp.parked.size(),c.builds,c.last_us]
	data.add_theme_constant_override("line_spacing",9)
	status = JSON.stringify({"lit":out.branches.size(),"watts":out.watts,"energy":c.energy,"builds":c.builds,
		"solves":c.solves,"closed":c.closed,"broken":lamp.detached.keys(),"active":lamp.active.size(),
		"parked":lamp.parked.size(),"auto":auto,"stage":stage,"kg":c.kg,"error":c.error})


func _update() -> void:
	var c := lamp.circuit
	var out := c.output()
	state.text = "Горят    %d из 4"%out.branches.size()
	for i in 4:
		var id: String = Circuit.LEDS[i]
		var b: Button = leds[i]
		b.text = str(i+1) if c.parts[id].intact else str(i+1)+"  ×"
		b.get_theme_stylebox("normal").bg_color = GOLD if out.branches.has(id) else Color("293641")
		b.add_theme_color_override("font_color",Color("15212b") if out.branches.has(id) else Color.WHITE)
	toggle_button.text = "Пробел   "+("Выкл." if c.closed else "Вкл.")
	toggle_button.disabled = not c.parts.switch.intact
	repair_button.disabled = lamp.detached.is_empty()
	info.text = "Цепь замкнута" if out.watts>0 else "Нет тока"
	if not c.parts.battery.intact:
		info.text = "Батарея снята"
	elif c.energy<=0:
		info.text = "Батарея разряжена"
	elif not c.parts.switch.intact:
		info.text = "Выключатель сломан"
	elif not c.closed:
		info.text = "Выключено"
	elif out.watts==0:
		info.text = "Обрыв цепи"
	_readout()
	set_physics_process(auto or out.watts>0)
	if auto or out.watts>0 or lamp.active:
		clock.start()
	else:
		clock.stop()


func _manual(id: String) -> void:
	auto = false
	_action(id)


func _action(id: String) -> void:
	var sound := 0
	if id=="switch":
		if lamp.circuit.toggle():
			lamp.refresh()
			note.text = "Контакт замкнут." if lamp.circuit.closed else "Контакт разомкнут."
		else:
			note.text = "Сначала верните выключатель на место."
	else:
		if id=="repair":
			if lamp.detached.is_empty():
				_update()
				return
			id = lamp.detached.keys().back()
		if id=="break_switch":
			id = "switch"
		if lamp.detached.has(id):
			lamp.repair(id)
			note.text = TITLE[id]+" снова на месте."
		elif lamp.damage(id):
			sound = 2
			note.text = TITLE[id]+"     /     контакт разорван."
			_dust({"point":lamp.circuit.parts[id].at,"normal":Vector3.BACK},false)
	if DisplayServer.get_name()!="headless":
		player.stream = sounds[sound]
		player.play()
	_update()


func _physics_process(dt: float) -> void:
	if lamp.circuit.advance(dt):
		lamp.refresh()
		note.text = "Заряд исчерпан. H — вернуть начальное состояние."
		_update()

	if auto:
		wait -= dt
		if wait<=0:
			_action(DEMO[stage])
			stage += 1
			auto = stage<DEMO.size()
			wait = 1.55
			_update()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_SPACE: _manual("switch")
			KEY_1,KEY_2,KEY_3,KEY_4: _manual(Circuit.LEDS[event.keycode-KEY_1])
			KEY_Q: _manual("lower")
			KEY_W: _manual("upper")
			KEY_E: _manual("return")
			KEY_A: _manual("battery")
			KEY_X: _manual("break_switch")
			KEY_R: _manual("repair")
			KEY_H: _reset()
			KEY_D: _reset(true)
	if event is InputEventMouseMotion and event.button_mask&MOUSE_BUTTON_MASK_RIGHT:
		yaw = clampf(yaw-event.relative.x*0.006,-0.94,0.94)
		pitch = clampf(pitch+event.relative.y*0.005,0.02,0.35)
		_orbit()
	if event is InputEventMouseButton and event.button_index==MOUSE_BUTTON_LEFT and event.pressed:
		var id := lamp.pick(camera.project_ray_origin(event.position),camera.project_ray_normal(event.position))
		if TITLE.has(id):
			_manual(id)
