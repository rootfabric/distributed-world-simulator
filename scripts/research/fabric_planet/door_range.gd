extends "rock_stage.gd"
const Bench = preload("door_bench.gd")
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
	DisplayServer.window_set_title("FABRIC    /    S6    /    Дверь седана")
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
		_label(x+20,34,["S6   /   ДВЕРЬ","ПЕТЛИ   /   ЗАЩЁЛКА","СТЕКЛО   /   УСИЛИТЕЛЬ","МАССА   /   УДАР"][i],17,GOLD if i==0 else MINT)
		gauges.append(_label(x+20,66,"",21,Color.WHITE))
	_box(24,746,1552,136)
	for i in ROUNDS.size():
		buttons.append(_button(42+i*166,759,158,str(i+1)+"    "+ROUNDS[i][2],_select.bind(i)))
	_button(709,759,141,"E   Дверь",_toggle)
	_button(860,759,146,"L   Замок",_lock)
	_button(1016,759,194,"X   Внутри",_inside)
	_button(1220,759,156,"F   Показ",_show)
	_button(1386,759,168,"H   Сброс",reset)
	message = _label(45,819,"",19,GOLD)
	_label(45,849,"ЛКМ   Выстрел или очередь      ПКМ   Обзор      Колесо   Масштаб      1–4   Заряд      R   Вмятины      X   Скрыть обшивку для осмотра",18,DIM)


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
	yaw = 0.27
	pitch = 0.18
	distance = 4.03
	look = Vector3(0.82,0.86,0.03)
	_orbit()
	_select(2)
	message.text = bench.last
	_readout()


func _show() -> void:
	reset()
	demo = 1


func _toggle() -> void:
	demo = 0
	bench.toggle_door()
	message.text = bench.last


func _lock() -> void:
	demo = 0
	bench.toggle_lock()
	message.text = bench.last


func _inside() -> void:
	demo = 0
	bench.show_inside(not bench.cutaway)
	message.text = "Осмотр усилителя. Невидимая обшивка по-прежнему принимает удар." if bench.cutaway else bench.last


func _heat() -> void:
	heat = not heat
	for panel in [bench.outer,bench.inner]:
		panel.paint.set_shader_parameter("heat",heat)


func _select(i: int) -> void:
	ammo = i
	for j in buttons.size():
		buttons[j].modulate = Color.WHITE if i==j else Color("9cabb6")
		buttons[j].add_theme_color_override("font_color",GOLD if i==j else Color.WHITE)


func _readout() -> void:
	var b := bench
	var latch := "Сломана" if not b.alive(2) else ("Закрыта" if b.latched else "Открыта")
	var glass := "Выбито" if b.shards_kg else ("Трещина" if b.glazing.cracked else "Целое")
	var beam := "%.0f мм"%(1000*absf(b.bend)) if b.beam_live else "Отрыв"
	gauges[0].text = "%s   %.0f°"%[b.door_state(),rad_to_deg(b.joint.angle)] if not b.free_body else "Отделена"
	gauges[1].text = "%d / 2      %s"%[b.hinges(),latch]
	gauges[2].text = "%s     %s"%[glass,beam]
	gauges[3].text = "%.2f кг     %.2f мс"%[b.mass(),b.last_us/1000.0]
	status = JSON.stringify({"hinges":b.hinges(),"latch":b.latched,"locked":b.joint.locked,"lock_ok":b.alive(2),
		"angle":b.joint.angle,"sag":b.sag,"detached":b.free_body!=null,"jam":b.jammed,"crack":b.glazing.cracked,
		"glass":not b.shards_kg,"beam":b.beam_live,"bend":b.bend,"outer":b.outer.sheet.lost,"inner":b.inner.sheet.lost,
		"part":b.last_part,"inside":b.cutaway,"heat":heat,"hits":hits,"demo":demo,"fired":flights.fired,
		"salvo":flights.peak,"idle":not b.is_physics_processing(),"y":(b.free_body.transform*b.free_body.center_of_mass).y if b.free_body else 0})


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
			KEY_E: _toggle()
			KEY_L: _lock()
			KEY_X: _inside()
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
		message.text = "%s    /    Пробоины, ячеек   %d снаружи   %d внутри"%[bench.last,bench.outer.sheet.lost,bench.inner.sheet.lost]
		_dust({"point":hit.world,"normal":(camera.position-hit.world).normalized()},ammo>=2)
		if DisplayServer.get_name()!="headless":
			player.stream = sounds[mini(ammo,2)]
			player.play()
	else:
		message.text = "Пролёт без попадания в закреплённый лист"
	refresh = 0


func _demo_step() -> void:
	match demo:
		1,119:
			bench.toggle_door()
			message.text = bench.last
		235,293,353,413,555,624,704:
			if bench.free_body:
				demo = 0
				return
			var p := Vector3(1.0,1.40,0)
			_select(2)
			match demo:
				235: _select(1)
				353: p = Vector3(0.82,0.69,0.16)
				413:
					p = Vector3(0.57,0.46,0.14)
					_select(3)
				555: p = bench.Parts.PINS[2]
				624: p = bench.Parts.PINS[0]
				704: p = bench.Parts.PINS[1]
			_fire(camera.unproject_position(bench.leaf.to_global(p)))
		449:
			bench.show_inside(true)
			message.text = "Наружный лист скрыт. Жёлтая балка приняла часть удара."
		530:
			bench.show_inside(false)
		742:
			look = Vector3(0.68,0.59,-0.36)
			pitch = 0.48
			distance = 4.5
			_orbit()
		875:
			message.text = "Показ завершён. Нажмите H для новой двери."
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
