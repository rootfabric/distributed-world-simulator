extends "rock_stage.gd"
const Bench = preload("shell_bench.gd")
const Paint = preload("ev_skin.gd")
const Salvo = preload("salvo_flights.gd")
const ROUNDS := [[0.0625,16,"8 Дж"],[1,12,"72 Дж"],[2.8,14,"274 Дж"],[0.5,64,"1 кДж"]]
var bench: Bench
var flights := Salvo.new()
var aim := Vector2.ZERO
var firing := false
var orbiting := false
var timer := 0.0
var demo := 0
var hits := 0
var ammo := 2
var heat := false
var buttons := []
var gauges := []
var message: Label
var status := ""
var refresh := 0.0


func _ready() -> void:
	DisplayServer.window_set_title("FABRIC    /    S1–S5    /    Крыло на стенде")
	_prepare_stage()
	for child in get_children():
		if child is Land:
			child.free()
		elif child is DirectionalLight3D:
			child.rotation_degrees = Vector3(-53,28,0)
	camera.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	camera.environment.fog_density = 0.009
	camera.fov = 35
	_workshop()
	add_child(flights)
	_hud()
	reset()
	if "--demo" in OS.get_cmdline_user_args():
		demo = 1


func _workshop() -> void:
	var gravity := Area3D.new()
	gravity.gravity_space_override = Area3D.SPACE_OVERRIDE_REPLACE
	gravity.gravity = 9.81
	var field := CollisionShape3D.new()
	field.shape = BoxShape3D.new()
	field.shape.size = Vector3.ONE*80
	gravity.add_child(field)
	add_child(gravity)
	var floor_body := StaticBody3D.new()
	var col := CollisionShape3D.new()
	col.shape = BoxShape3D.new()
	col.shape.size = Vector3(40,0.2,40)
	col.position.y = -0.1
	floor_body.add_child(col)
	add_child(floor_body)
	Paint.box(self,col.position,col.shape.size,"34475a")
	for i in range(-10,11):
		Paint.box(self,Vector3(i,0.001,0),Vector3(0.006,0.001,20),"50687c")
		Paint.box(self,Vector3(0,0.001,i),Vector3(20,0.001,0.006),"50687c")
		Paint.box(self,Vector3(i,2,-3.1),Vector3(0.986,4,0.15),"1b344a" if i%2 else "203b52")
	for x in [-1,1]:
		Paint.box(self,Vector3(x*1.63,0.003,0),Vector3(0.018,0.003,2.2),"f7be55")
		for z in [-1,1]:
			Paint.box(self,Vector3(x*1.29,0.003,z*1.10),Vector3(0.70,0.003,0.018),"f7be55")
		for i in 9:
			Paint.box(self,Vector3(x*1.79,0.003,i*0.24-0.96),Vector3(0.12,0.003,0.08),"df9935").rotation.y = 0.47*x
	for i in 3:
		Paint.box(self,Vector3(0,0.12+i*1.4,-3),Vector3(16,0.018,0.03),"7796a8")


func _hud() -> void:
	for i in 4:
		var x := 24+390*i
		_box(x,20,382,105)
		_label(x+20,34,["S1–S5   /   СТАЛЬ  0,8 мм","КРЕПЛЕНИЯ   /   БОЛТЫ","КОЛЕСО   /   КОНТАКТ","УДАР   /   ПЕРЕСБОРКА"][i],17,GOLD if i==0 else MINT)
		gauges.append(_label(x+20,66,"",21,Color.WHITE))
	_box(24,746,1552,136)
	for i in ROUNDS.size():
		buttons.append(_button(42+i*166,759,158,str(i+1)+"    "+ROUNDS[i][2],_select.bind(i)))
	_button(710,759,196,"M    Привод",_motor)
	_button(916,759,205,"R    Вмятины",_heat)
	_button(1131,759,193,"F    Показ",_show)
	_button(1334,759,220,"H    Сброс",reset)
	message = _label(45,819,"",19,GOLD)
	_label(45,849,"ЛКМ   Выстрел или очередь       ПКМ   Обзор       Колесо   Масштаб       1   Упругость       2   Вмятина       3   Изгиб       4   Пробитие",18,DIM)


func reset() -> void:
	if bench:
		bench.free()
	flights.clear()
	bench = Bench.new()
	add_child(bench)
	demo = 0
	hits = 0
	firing = false
	heat = false
	yaw = 0.21
	pitch = 0.29
	distance = 3.72
	look = Vector3(0,0.86,0.04)
	_orbit()
	_select(2)
	message.text = "Бирюзовые болты удерживают крыло. Стреляйте в них зарядом 3 или нажмите F для показа."
	_readout()


func _show() -> void:
	reset()
	demo = 1


func _motor() -> void:
	bench.toggle_motor()


func _heat() -> void:
	heat = not heat
	bench.paint.set_shader_parameter("heat",heat)


func _select(i: int) -> void:
	ammo = i
	for j in buttons.size():
		buttons[j].modulate = Color.WHITE if i==j else Color("9cabb6")
		buttons[j].add_theme_color_override("font_color",GOLD if i==j else Color.WHITE)


func _readout() -> void:
	var s := bench.sheet
	var wheel := "Зажато" if bench.jam else ("Свободно" if bench.motor else "Выключено")
	gauges[0].text = "На стенде   %.2f кг"%s.mass
	gauges[1].text = "%d / 4     Отделилось  %d"%[s.anchor_count,bench.free_parts.size()]
	gauges[2].text = "%d об/мин    %s"%[roundi(bench.rpm),wheel]
	gauges[2].add_theme_color_override("font_color",GOLD if bench.jam else Color.WHITE)
	gauges[3].text = "%.2f мс     Пик  %.2f мс"%[bench.last_us/1000.0,bench.peak_us/1000.0]
	status = JSON.stringify({"mass":s.mass,"parts":bench.free_parts.size(),"bolts":s.anchor_count,
		"rpm":bench.rpm,"jam":bench.jam,"lost":s.lost,"peak":s.peak,"hits":hits,"motor":bench.motor,
		"heat":heat,"bakes":bench.bakes,"demo":demo,"fired":flights.fired,"salvo":flights.peak,
		"y":bench.free_parts[0].position.y if bench.free_parts else 0.0})


func _input(e: InputEvent) -> void:
	if e is InputEventKey and e.pressed and not e.echo:
		var key: int = e.physical_keycode if e.physical_keycode else e.keycode
		demo = 0
		if key>=KEY_1 and key<=KEY_4:
			_select(key-KEY_1)
		match key:
			KEY_F: _show()
			KEY_H: reset()
			KEY_R: _heat()
			KEY_M: _motor()
	if e is InputEventMouseMotion or e is InputEventMouseButton:
		aim = e.position
	if e is InputEventMouseMotion and orbiting:
		yaw -= e.relative.x*0.007
		pitch = clampf(pitch+e.relative.y*0.006,0.04,1.42)
		_orbit()
	if e is InputEventMouseButton:
		if not e.pressed:
			if e.button_index==MOUSE_BUTTON_LEFT:
				firing = false
			if e.button_index==MOUSE_BUTTON_RIGHT:
				orbiting = false
		elif aim.y>125 and aim.y<746:
			demo = 0
			match e.button_index:
				MOUSE_BUTTON_RIGHT: orbiting = true
				MOUSE_BUTTON_LEFT:
					firing = true
					_fire(aim)
				MOUSE_BUTTON_WHEEL_UP: distance = maxf(2.1,distance-0.25)
				MOUSE_BUTTON_WHEEL_DOWN: distance = minf(7,distance+0.25)
			_orbit()


func _notification(what: int) -> void:
	if what==NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		firing = false
		orbiting = false


func _fire(pixel: Vector2) -> void:
	timer = 0.14
	var ray := camera.project_ray_normal(pixel)
	var hit := bench.pick(camera.global_position,ray)
	var target: Vector3 = hit.world if hit else camera.position+ray*distance
	var q: Array = ROUNDS[ammo]
	flights.launch(target,ray,q[0],q[1],ammo==3)


func _result(hit: Dictionary) -> void:
	if hit:
		hits += 1
		var s := bench.sheet
		message.text = "%s   /   Макс. смещение  %.0f мм   /   Выбито  %.0f г   /   Обновлено участков  %d из %d"%[s.last,1000*s.peak,1000*s.removed,bench.last_count,s.COUNT]
		_dust({"point":hit.world,"normal":(camera.position-hit.world).normalized()},ammo>=2)
		if DisplayServer.get_name()!="headless":
			player.stream = sounds[mini(ammo,2)]
			player.play()
	else:
		message.text = "Пролёт без попадания в закреплённый лист"
	refresh = 0


func _demo_step() -> void:
	match demo:
		1:
			message.text = "Показ   /   Упругий прогиб, вмятина и отверстие"
		40,103,165:
			_select(0 if demo==40 else (1 if demo==103 else 3))
			_fire(camera.unproject_position(bench.sheet.rest[10*bench.sheet.W+11]))
		255:
			pitch = 0.66
			yaw = 0
			_orbit()
			message.text = "Показ   /   Загибаем кромку арки к шине"
		302:
			_select(2)
			_fire(camera.unproject_position(Vector3(0,1.14,0.22)))
		403:
			pitch = 0.29
			yaw = 0.21
			_orbit()
			message.text = "Показ   /   Снимаем четыре крепления"
		449,503,557,611:
			var head: Node3D = bench.heads[(demo-449)/54]
			_fire(camera.unproject_position(head.to_global(Vector3.BACK*0.024)))
		642:
			look = Vector3(0,0.54,0.67)
			pitch = 0.54
			distance = 4.38
			_orbit()
		750:
			message.text = "Показ завершён. Нажмите H для нового крыла."
			demo = 0
			return
	demo += 1


func _physics_process(dt: float) -> void:
	if demo:
		_demo_step()
	if firing:
		timer -= dt
		if timer<=0 and aim.y>125 and aim.y<746:
			_fire(aim)
	if flights.active:
		flights.step(bench,dt,_result)
	refresh -= dt
	if refresh<=0:
		_readout()
		refresh = 0.12
