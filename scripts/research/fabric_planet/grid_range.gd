extends "lamp_stage.gd"
const Grid = preload("grid_body.gd")
const Model = Grid.Model
const DEMO := ["switch","switch","led2","left5","right5","head2"]
const WORK := [18.0,80.0,360.0]
var grid: Grid
var battery := Timer.new()
var panel := Timer.new()
var show_step := Timer.new()
var charge: Label
var power: Label
var count: Label
var listing: Label
var swatches := []
var data: Label
var note: Label
var info: Label
var strength: Button
var material: Button
var switch_button: Button
var status := ""
var stage := 0
var level := 2
var wood := false
var paint_grids := true
var wide := false


func _ready() -> void:
	get_window().title = "FABRIC    /    Питание грида"
	_prepare_lamp_stage()
	for timer in [panel,show_step,battery]:
		add_child(timer)
	panel.wait_time = 0.2
	panel.timeout.connect(_readout)
	battery.one_shot = true
	battery.process_callback = Timer.TIMER_PROCESS_PHYSICS
	battery.timeout.connect(_empty)
	show_step.wait_time = 1.45
	show_step.timeout.connect(_demo_step)
	_hud()
	_reset("--demo" in OS.get_cmdline_user_args())


func _hud() -> void:
	_box(30,28,450,220)
	_label(56,50,"FABRIC    /    СВЯЗИ И ПИТАНИЕ",17,MINT)
	_label(55,82,"Фонарь на гриде",30,Color.WHITE)
	charge = _label(55,144,"",21,GOLD)
	power = _label(55,189,"",19,DIM)
	_box(1116,28,454,365)
	count = _label(1140,50,"",24,Color.WHITE)
	_label(1140,96,"Грид       Детали        Масса      Питание",17,DIM)
	for i in 6:
		swatches.append(_label(1120,135+i*33,"●",18,MINT))
	listing = _label(1140,135,"",18,MINT)
	listing.add_theme_constant_override("line_spacing",8)
	_box(30,456,450,218)
	_label(55,478,"КОМПИЛЯЦИЯ",17,MINT)
	data = _label(55,521,"",18,Color.WHITE)
	data.add_theme_constant_override("line_spacing",9)
	_box(1116,435,454,239)
	_label(1140,457,"УДАР ПО ДЕТАЛИ",17,MINT)
	_label(1140,498,"ЛКМ    Ударить в точке",18,Color.WHITE)
	_label(1140,532,"1–4    Линзы       A    Батарея",18,DIM)
	_label(1140,566,"F    Корпус       K    Основание",18,DIM)
	_label(1140,600,"G    Цвета       ПКМ    Камера",18,DIM)
	_label(1140,634,"X    Контакт      H    Сброс",18,DIM)
	_box(30,725,1540,150)
	switch_button = _button(50,744,214,"",_manual.bind("switch"))
	_button(276,744,168,"Q   Левая",_manual.bind("left5"))
	_button(456,744,168,"W   Правая",_manual.bind("right5"))
	strength = _button(636,744,180,"",_manual.bind("strength"))
	material = _button(828,744,226,"",_manual.bind("material"))
	_button(1066,744,224,"R   Собрать",_manual.bind("repair"))
	_button(1302,744,246,"D   Показ",_reset.bind(true))
	note = _label(55,818,"",19,GOLD)
	info = _label(1150,818,"",19,MINT)


func _reset(demo := false) -> void:
	battery.stop()
	show_step.stop()
	if grid:
		grid.free()
	grid = Grid.new()
	add_child(grid)
	grid.overlay = paint_grids
	grid.setup(wood)
	grid.settled.connect(_update)
	stage = 0
	if demo:
		level = 2
		show_step.start()
	note.text = "Разбейте одну стойку клавишей Q, затем вторую клавишей W."
	_start_power()
	_update()


# Only schedule depletion. Sample the remaining charge at reads and before
# changing the load. A broken grid cannot keep a stale discharge deadline.
func _remaining() -> float:
	if battery.is_stopped():
		return grid.model.energy
	return maxf(0.0,grid.model.energy-(battery.wait_time-battery.time_left)*grid.model.watts)


func _start_power() -> void:
	if grid.model.watts>0:
		battery.start(grid.model.energy/grid.model.watts)


func _empty() -> void:
	grid.model.energy = 0
	grid.model._power()
	grid.refresh()
	note.text = "Батарея разрядилась."
	_update()


func _readout() -> void:
	var m := grid.model
	charge.text = "Батарея    %.1f %%      %.1f Дж"%[_remaining()/18,_remaining()]
	power.text = "Светодиоды    %d / 4        %.2f Вт"%[m.lit.size(),m.watts]
	count.text = "Гридов   %d      В движении   %d"%[m.groups.size(),grid.active.size()]
	listing.text = ""
	var keys := m.groups.keys()
	keys.sort()
	for dot in swatches:
		dot.hide()
	for i in mini(keys.size(),6):
		var uid: int = keys[i]
		var g: Dictionary = m.groups[uid]
		var has_power := m.supplied(g.ids[0])
		if paint_grids:
			swatches[i].show()
			swatches[i].add_theme_color_override("font_color",Color(grid.color_of(uid)))
		listing.text += "%02d                %02d          %6.2f кг        %s\n"%[uid+1,g.ids.size(),g.kg,"Да" if has_power else "Нет"]
	if keys.size()>6:
		listing.text += "Ещё гридов    %d"%(keys.size()-6)
	data.text = "Тел    %d       Форм    %d\nСвязей    %d / %d\nПересборки    %d       Граф    %d мкс\nПоследний удар    %.2f мс"%[grid.objects.size(),grid.shapes.size(),m.graph.bonds.size()-m.graph.broken,m.graph.bonds.size(),m.builds-1,m.last_us,grid.impact_us/1000.0]
	info.text = "Батарея в гриде   %02d"%(m.owner[m.source]+1)
	status = JSON.stringify({"groups":m.groups.size(),"bodies":grid.objects.size(),"active":grid.active.size(),
		"lit":m.lit.size(),"watts":m.watts,"energy":_remaining(),"builds":m.builds,"broken":m.graph.broken,
		"source":m.owner[m.source],"closed":m.closed,"wood":wood,"stage":stage,"demo":not show_step.is_stopped()})


func _update() -> void:
	var m := grid.model
	var falling: bool = m.owner[m.ids.head1]!=m.owner[m.ids.foot] and m.groups[m.owner[m.ids.head1]].ids.size()>2
	if not wide and falling:
		wide = true
		camera.size = 13.7
		look = Vector3(1.15,1.24,0.55)
		pitch = 0.43
		_orbit()
	elif wide and m.groups.size()==1:
		wide = false
		camera.size = 10.35
		look = Vector3(0,1.54,0)
		pitch = 0.15
		_orbit()
	switch_button.text = "Пробел   "+("Выкл." if m.closed else "Вкл.")
	switch_button.disabled = not m.supplied(m.contact)
	material.text = "T   "+("Дерево" if wood else "Сталь")
	strength.text = "E   %.0f Дж"%WORK[level]
	if grid.active or m.watts>0:
		panel.start()
	else:
		panel.stop()
	_readout()


func _demo_step() -> void:
	var key: String = DEMO[stage]
	stage += 1
	if stage>=DEMO.size():
		show_step.stop()
	_action(key)


func _manual(key: String) -> void:
	show_step.stop()
	_action(key)


func _action(key: String) -> void:
	var m := grid.model
	m.energy = _remaining()
	battery.stop()
	var sound := 0
	match key:
		"strength":
			level = (level+1)%3
			note.text = "Повторные удары накапливают повреждение материала."
		"material":
			wood = not wood
			var charge_left := m.energy
			var closed := m.closed
			_reset()
			battery.stop()
			grid.model.energy = charge_left
			grid.model.closed = closed
			grid.model._power()
			grid.refresh()
			note.text = "Стойки заменены. Заряд и положение выключателя сохранены."
		"repair":
			grid.restore()
			note.text = "Фонарь собран заново. Остаток заряда сохранён."
		"colors":
			paint_grids = not paint_grids
			grid.overlay = paint_grids
			grid.refresh()
			note.text = "Бирюзовый цвет отмечает грид аккумулятора." if paint_grids else "Цвета материалов."
		"switch":
			if m.toggle():
				grid.refresh()
				note.text = "Контакт замкнут." if m.closed else "Свет выключен. Питание грида сохранено."
			else:
				note.text = "У выключателя нет питания."
		_:
			if key=="break_switch":
				key = "switch"
			if m.ids.has(key):
				var id: int = m.ids[key]
				var at: Vector3 = grid.shapes[id].global_position
				var hit := grid.strike(id,WORK[level])
				if hit:
					sound = 2
					_dust({"point":at,"normal":Vector3.BACK},true)
					var stock: int = m.graph.parts[id].stock
					note.text = "%s     /     Разрывов   %d     /     Работа   %.1f Дж     /     До отделения   %.1f Дж"%[Model.NAMES[stock],hit.severed,hit.spent,hit.left]
				else:
					note.text = "Это отдельная деталь. Целых связей больше нет."
	if DisplayServer.get_name()!="headless":
		player.stream = sounds[sound]
		player.play()
	_start_power()
	_update()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		var keys := {KEY_Q:"left5",KEY_W:"right5",KEY_E:"strength",KEY_T:"material",KEY_R:"repair",KEY_K:"foot",KEY_X:"break_switch",KEY_F:"head2",KEY_A:"battery",KEY_SPACE:"switch",KEY_G:"colors"}
		if keys.has(event.keycode):
			_manual(keys[event.keycode])
		elif event.keycode>=KEY_1 and event.keycode<=KEY_4:
			_manual("led"+str(event.keycode-KEY_1+1))
		elif event.keycode in [KEY_H,KEY_D]:
			_reset(event.keycode==KEY_D)
	if event is InputEventMouseMotion and event.button_mask&MOUSE_BUTTON_MASK_RIGHT:
		yaw = clampf(yaw-event.relative.x*0.006,-1.28,1.28)
		pitch = clampf(pitch+event.relative.y*0.005,0.02,0.76)
		_orbit()
	if event is InputEventMouseButton and event.button_index==MOUSE_BUTTON_LEFT and event.pressed:
		var id := grid.pick(camera.project_ray_origin(event.position),camera.project_ray_normal(event.position))
		if id>=0:
			_manual(grid.model.graph.parts[id].key)
