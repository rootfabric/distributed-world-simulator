extends "rock_stage.gd"
const Target = preload("rock_target.gd")
const Schedule = preload("mono_schedule.gd")
const TITLES := ["Молоток","Кирка","Кувалда"]
var target := Target.new()
var schedule := Schedule.new()
var buttons := []
var tool := 1
var scan := false
var state: Label
var summary: Label
var removed: Label
var pieces: Label
var note: Label
var scan_button: Button
var auto := false
var next := 0.0
var stage := 0
var status := ""


func _ready() -> void:
	get_window().title = "FABRIC    /    Каменоломня"
	_prepare_stage()
	add_child(target)
	_hud()
	_orbit()
	_select(1)
	auto = "--demo" in OS.get_cmdline_user_args()
	next = 1.3


func _hud() -> void:
	_box(28,24,412,98)
	_label(51,40,"FABRIC     /     КАМЕНОЛОМНЯ",16,MINT)
	_label(49,65,"Гранит",30,Color.WHITE)
	state = _label(195,76,"",17,DIM)
	_box(1084,24,488,98)
	_label(1107,40,"МАССА ВАЛУНА           ОТКОЛОТО          ЧАСТЕЙ",16,DIM)
	summary = _label(1107,70,"",23,Color.WHITE)
	removed = _label(1283,70,"",23,GOLD)
	pieces = _label(1412,70,"",23,Color.WHITE)
	_box(28,755,1544,117)
	for i in 3:
		buttons.append(_button(45+i*194,771,181,"%d   %s"%[i+1,TITLES[i]],_select.bind(i)))
	scan_button = _button(1128,771,226,"",_toggle)
	_button(1368,771,187,"R   Сбросить",_reset)
	note = _label(658,781,"",20,GOLD)
	_label(49,834,"ЛКМ    удар по камню          Пробел    удар в центр          ПКМ    вращение          Колесо    масштаб",17,DIM)
	_label(1320,834,"D    демонстрация",17,MINT)


func _select(i: int) -> void:
	auto = false
	tool = i
	for j in 3:
		var b: Button = buttons[j]
		var style: StyleBoxFlat = b.get_theme_stylebox("normal")
		style.bg_color = GOLD if i==j else Color("293641")
		b.add_theme_color_override("font_color",Color("14212a") if i==j else Color.WHITE)
	note.text = "Выберите точку на поверхности"
	_refresh()


func _toggle() -> void:
	scan = not scan
	_refresh()


func _refresh() -> void:
	var r := target.rock
	var count := target.chips.active.size()
	state.text = "В движении   %d"%count if count else "Покой    /    Удары   %d"%r.hits
	summary.text = ("%.1f кг"%(r.volume*r.RHO)).replace(".",",")
	removed.text = ("%.1f кг"%((r.original-r.volume)*r.RHO)).replace(".",",")
	pieces.text = str(target.chips.parked.size()+count)
	scan_button.text = "F   "+("Скрыть границы" if scan else "Границы скола")
	if target.view.mesh:
		target.view.mesh.surface_get_material(0).set_shader_parameter("scan",scan)
	status = JSON.stringify({"tool":tool,"hits":r.hits,"scan":scan,"busy":target.busy(),
		"parts":r.broken.size(),"kg":r.volume*r.RHO,"static":target.chips.parked.size(),
		"visits":schedule.visits,"auto":auto,"stage":stage,"yaw":yaw,"pitch":pitch})


func _reset() -> void:
	auto = false
	schedule.active.clear()
	target.reset()
	yaw = 0.47
	pitch = 0.30
	distance = 4.48
	scan = false
	stage = 0
	_orbit()
	_select(1)


func _strike(screen: Vector2) -> void:
	var hit := target.hit(camera.position,camera.project_ray_normal(screen),tool)
	if not hit:
		note.text = "Наведите на оставшийся камень"
		return
	player.stream = sounds[tool]
	player.play()
	_dust(hit,target.last_count>0)
	if target.last_count:
		note.text = ("Скол    %.1f кг      •      Фрагментов   %d"%[target.last_kg,target.last_count]).replace(".",",")
	else:
		note.text = "Трещина    %.0f%%     •     Ударьте ещё раз"%(100*hit.progress)
	schedule.wake(target)
	_refresh()


func _physics_process(dt: float) -> void:
	if schedule.active:
		var previous := target.chips.active.size()
		schedule.step(dt)
		if previous!=target.chips.active.size():
			_refresh()
	if auto:
		next -= dt
		if next<=0:
			if stage<5:
				_select([0,1,2,2,2][stage])
				auto = true
				var shift: Vector2 = [Vector2.ZERO,Vector2.ZERO,Vector2(115,-46),Vector2(-118,-20),Vector2(42,-90)][stage]
				stage += 1
				_strike(Vector2(800,450)+shift)
				next = 1.15
			else:
				auto = false
				_refresh()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and event.button_mask&MOUSE_BUTTON_MASK_RIGHT:
		auto = false
		yaw -= event.relative.x*0.008
		pitch = clampf(pitch+event.relative.y*0.007,0.04,1.49)
		_orbit()
		_refresh()
	if event is InputEventMouseButton and event.pressed:
		auto = false
		match event.button_index:
			MOUSE_BUTTON_LEFT: _strike(event.position)
			MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN:
				distance = clampf(distance*(0.90 if event.button_index==MOUSE_BUTTON_WHEEL_UP else 1.11),1.95,6.0)
				_orbit()
	if event is InputEventKey and event.pressed and not event.echo:
		auto = false
		match event.keycode:
			KEY_1,KEY_2,KEY_3: _select(event.keycode-KEY_1)
			KEY_SPACE: _strike(Vector2(800,450))
			KEY_R: _reset()
			KEY_F: _toggle()
			KEY_D:
				_reset()
				auto = true
				next = 0.55
				_refresh()
