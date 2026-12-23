extends "rock_stage.gd"
const Car = preload("ev_car.gd")
const Paint = preload("ev_skin.gd")
const Salvo = preload("salvo_flights.gd")
const ROUNDS := [[3,12,"216 Дж"],[24,10,"1,2 кДж"],[6,32,"3 кДж"],[84,32,"43 кДж"],[2,260,"68 кДж"]]
var car: Car
var flights := Salvo.new()
var held := {}
var firing := false
var aim := Vector2.ZERO
var timer := 0.0
var orbiting := false
var chase := false
var ammo := 2
var buttons := []
var message: Label
var gauges := []
var status := ""
var refresh := 0.0
var hits := 0
var demo := 0


func _ready() -> void:
	DisplayServer.window_set_title("FABRIC    /    Электромобиль    •    Полигон 01")
	_prepare_stage()
	for child in get_children():
		if child is Land:
			child.free()
		elif child is DirectionalLight3D:
			child.rotation_degrees = Vector3(-47,25,0)
			child.directional_shadow_max_distance = 35
	camera.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	camera.environment.fog_density = 0.006
	camera.far = 260
	camera.fov = 41
	_track()
	add_child(flights)
	_hud()
	reset()
	if "--demo" in OS.get_cmdline_user_args():
		demo = 1


func _solid(at: Vector3,size: Vector3,hex: String) -> void:
	var wall := StaticBody3D.new()
	var col := CollisionShape3D.new()
	col.shape = BoxShape3D.new()
	col.shape.size = size
	wall.position = at
	add_child(wall)
	wall.add_child(col)
	Paint.box(wall,Vector3.ZERO,size,hex)


func _track() -> void:
	# Local gravity also applies when a sleeping fragment is pushed again.
	var gravity := Area3D.new()
	gravity.gravity_space_override = Area3D.SPACE_OVERRIDE_REPLACE
	gravity.gravity_direction = Vector3.DOWN
	gravity.gravity = Car.GRAVITY
	var col := CollisionShape3D.new()
	col.shape = BoxShape3D.new()
	col.shape.size = Vector3(400,400,400)
	gravity.add_child(col)
	add_child(gravity)
	_solid(Vector3(0,-0.2,0),Vector3(160,0.4,112),"495561")
	for side in [-1,1]:
		_solid(Vector3(72*side,0.7,0),Vector3(1,1.4,100),"a9b6bc")
		_solid(Vector3(0,0.7,50*side),Vector3(144,1.4,1),"a9b6bc")
		for i in range(-68,69,8):
			Paint.box(self,Vector3(i,0.85,49.46*side),Vector3(4,0.64,0.1),"da6137")
			Paint.box(self,Vector3(i,0.002,3.6*side),Vector3(4,0.004,0.11),"edf2ea")
		for i in range(-48,49,8):
			Paint.box(self,Vector3(71.46*side,0.85,i),Vector3(0.10,0.64,4),"da6137")
		for i in range(-60,61,12):
			var x: float = i+8
			for j in 3:
				var cone := CylinderMesh.new()
				cone.bottom_radius = 0.26-j*0.075
				cone.top_radius = cone.bottom_radius-0.075
				cone.height = 0.25
				Paint.mesh(self,cone,Vector3(x,0.125+j*0.25,4.1*side),"ff642a" if j!=1 else "fcf4df")
			Paint.box(self,Vector3(x,0.04,4.1*side),Vector3(0.64,0.08,0.64),"232d36")
		for x in [-1,1]:
			Paint.box(self,Vector3(x*2.48,0.003,1.67*side),Vector3(0.86,0.006,0.08),"ffc360")
			Paint.box(self,Vector3(x*2.87,0.003,1.36*side),Vector3(0.08,0.006,0.64),"ffc360")
		for i in range(-100,101,16):
			Paint.box(self,Vector3(i,0,side*77),Vector3(14,10+8*cos(i),14),"53697e")
			Paint.box(self,Vector3(side*95,0,i),Vector3(15,14+6*sin(i),14),"617889")


func _hud() -> void:
	for i in 4:
		var x := 24+390*i
		_box(x,20,382,103)
		_label(x+20,34,["EV   /   ПОЛИГОН  01","БАТАРЕЯ   /   ПРИВОД","КОЛЁСА   /   ШИНЫ","FABRIC   /   СБОРКА"][i],17,GOLD if i==0 else MINT)
		gauges.append(_label(x+20,66,"",22,Color.WHITE))
	_box(24,746,1552,136)
	for i in 5:
		buttons.append(_button(42+i*166,759,158,str(i+1)+"    "+ROUNDS[i][2],_select.bind(i)))
	_button(876,759,220,"C    Камера",_camera_mode)
	_button(1106,759,220,"R    Деформации",_heat)
	_button(1336,759,218,"H    Новая машина",reset)
	message = _label(45,819,"",19,GOLD)
	_label(45,849,"W / S   Вперёд и назад       A / D   Поворот       Пробел   Тормоз       ЛКМ   Выстрел или очередь       ПКМ   Обзор       Колесо   Масштаб       F   Показ",18,DIM)


func _heat() -> void:
	car.set_heat(not car.heat)


func _camera_mode() -> void:
	chase = not chase


func _select(i: int) -> void:
	ammo = i
	for j in buttons.size():
		buttons[j].modulate = Color.WHITE if i==j else Color("9cabb6")
		buttons[j].add_theme_color_override("font_color",GOLD if i==j else Color.WHITE)


func reset() -> void:
	if car:
		car.free()
	flights.clear()
	held.clear()
	demo = 0
	chase = false
	firing = false
	hits = 0
	yaw = 0.49
	pitch = 0.265
	distance = 6.95
	car = Car.new()
	add_child(car)
	_select(2)
	message.text = "Выберите заряд 1–5 и стреляйте по машине. Бирюзовая полоса между колёсами — батарея."
	_follow()
	_readout()


func _follow() -> void:
	var pose := car.main.get_global_transform_interpolated()
	look = pose.origin+Vector3.UP*0.11
	if chase:
		camera.position = look-pose.basis.x.slide(Vector3.UP).normalized()*7.5+Vector3.UP*3.0
		camera.look_at(look+Vector3.UP*0.25)
	else:
		_orbit()


func _process(dt: float) -> void:
	_follow()
	refresh -= dt
	if refresh<=0:
		_readout()
		refresh = 0.12


func _readout() -> void:
	var m := car.model
	var live := m.wheels_live.size()
	var flat := 0
	for id in m.wheels_live:
		if m.layers.records[id].pressure==0:
			flat += 1
	var joules := m.reserve(m.battery)
	var state := "Стоянка" if car.parked else ("Тормоз" if car.brake else "Движение")
	var pct := "Отказ" if m.pack_failed else "%.1f %%"%(100*joules/m.PACK_J)
	gauges[0].text = "%.1f км/ч     %s"%[car.speed()*3.6,state]
	gauges[1].text = "%s     %.0f кВт     ×%d"%[pct,m.watts/1000,m.watts/m.MOTOR_W]
	gauges[2].text = "%d / 4     Проколы  %d"%[live,flat]
	gauges[3].text = "%d деталей     Тел  %d"%[m.parts.size(),car.bodies.size()]
	status = JSON.stringify({"live":live,"flat":flat,"failed":m.pack_failed,"joules":joules,"watts":m.watts,
		"roof_attached":m.owner[m.ids.roof]==m.owner[m.ids.core],"roof_y":car.forms[m.ids.roof].global_position.y,
		"bodies":car.bodies.size(),"parked":car.parked,"visits":car.visits,"speed":car.speed(),
		"x":car.main.position.x,"z":car.main.position.z,"builds":m.builds,"fired":flights.fired,
		"peak":flights.peak,"hits":hits,"ammo":ammo,"chase":chase,"heat":car.heat,"demo":demo})


func _notification(what: int) -> void:
	if what==NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		held.clear()
		demo = 0
		firing = false
		orbiting = false


func _input(e: InputEvent) -> void:
	if e is InputEventKey and not e.echo:
		var k: int = e.physical_keycode if e.physical_keycode else e.keycode
		if not e.pressed:
			held.erase(k)
			return
		if demo:
			demo = 0
			held.clear()
		held[k] = true
		if k>=KEY_1 and k<=KEY_5:
			_select(k-KEY_1)
		match k:
			KEY_F:
				reset()
				demo = 1
			KEY_C: _camera_mode()
			KEY_R: _heat()
			KEY_H: reset()
	if e is InputEventMouseMotion or e is InputEventMouseButton:
		aim = e.position
	if e is InputEventMouseMotion and orbiting:
		yaw -= e.relative.x*0.007
		pitch = clampf(pitch+e.relative.y*0.006,0.045,1.45)
	if e is InputEventMouseButton:
		if not e.pressed:
			if e.button_index==MOUSE_BUTTON_LEFT:
				firing = false
			if e.button_index==MOUSE_BUTTON_RIGHT:
				orbiting = false
		elif e.position.y>123 and e.position.y<746:
			if demo:
				demo = 0
				held.clear()
			match e.button_index:
				MOUSE_BUTTON_RIGHT:
					orbiting = true
					chase = false
				MOUSE_BUTTON_WHEEL_UP: distance = maxf(4.6,distance-0.55)
				MOUSE_BUTTON_WHEEL_DOWN: distance = minf(20,distance+0.55)
				MOUSE_BUTTON_LEFT:
					firing = true
					shoot(e.position)


func shoot(pixel: Vector2) -> void:
	timer = 0.15
	var ray := camera.project_ray_normal(pixel)
	var hit := car.pick(camera.position,ray)
	if not hit:
		message.text = "Мимо. Наведите курсор на деталь."
		return
	var q: Array = ROUNDS[ammo]
	flights.launch(hit.world,ray,q[0],q[1],ammo==4)


func _result(hit: Dictionary) -> void:
	if not hit:
		message.text = "Промах в движении"
		return
	hits += 1
	message.text = car.last_hit
	_dust({"point":hit.world,"normal":(camera.position-hit.world).normalized()},ammo>=3)
	if DisplayServer.get_name()!="headless":
		player.stream = sounds[mini(ammo,2)]
		player.play()
	refresh = 0


func _show() -> void:
	match demo:
		1:
			message.text = "Показ   /   Разгон на четырёх моторах"
			held = {KEY_W:true}
		95:
			held = {KEY_SPACE:true}
		222,315,405:
			held.clear()
			var wheel: int = car.model.ids.wheel_front_r
			var target: Vector3 = car.forms[wheel].global_position
			if demo==222:
				target = car.forms[car.model.ids.door_1].global_position
				_select(0)
			elif demo==315:
				target += car.main.basis*Vector3(-0.29,0.15,0.18)
				_select(2)
			else:
				_select(3)
			shoot(camera.unproject_position(target))
		490:
			held = {KEY_W:true}
		580:
			held = {KEY_SPACE:true}
		690:
			held.clear()
			message.text = "Управление передано вам. H — вернуть целую машину."
			demo = 0
			return
	demo += 1


func _drive() -> void:
	car.controls(int(held.has(KEY_W))-int(held.has(KEY_S)),int(held.has(KEY_A))-int(held.has(KEY_D)),held.has(KEY_SPACE))


func _physics_process(dt: float) -> void:
	if demo:
		_show()
	_drive()
	if firing:
		timer -= dt
		if timer<=0:
			if aim.y>123 and aim.y<746:
				shoot(aim)
	if flights.active:
		flights.step(car,dt,_result)
