extends "rock_stage.gd"
const World = preload("breach_world.gd")
const Walker = preload("mono_walker.gd")
const Schedule = preload("mono_schedule.gd")
const Yard = preload("breach_yard.gd")
const WEIGHT := [3.0,24.0,84.0]
const SPEED := [12,10,32]
const CUT_WORK := 125.0
var world: World
var schedule := Schedule.new()
var actor := CharacterBody3D.new()
var marker := MeshInstance3D.new()
var projectile := MeshInstance3D.new()
var flight := {}
var selected := {}
var vertical := true
var tool := 2
var speed := 32
var buttons := []
var note: Label
var state: Label
var metric: Label
var setting: Label
var controls: Label
var angle: Button
var timer := 0.0
var stage := 0
var auto := false
var walking := false
var crossed := false
var inside := false
var status := ""


func _ready() -> void:
	get_window().title = "FABRIC    /    Пробитие и раскол"
	add_child(camera)
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.keep_aspect = Camera3D.KEEP_WIDTH
	camera.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color("213947")
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("d3e4ff")
	env.ambient_light_energy = 0.52
	camera.environment = env
	add_child(Yard.new())
	add_child(player)
	for i in 3:
		sounds.append(_sound(i))
	Walker.setup(actor)
	add_child(actor)
	add_child(ui)
	_hud()
	_marker()
	_reset("--demo" in OS.get_cmdline_user_args())


func _marker() -> void:
	var prism := PrismMesh.new()
	prism.size = Vector3(0.15,0.38,0.21)
	var paint := StandardMaterial3D.new()
	paint.albedo_color = GOLD
	paint.emission_enabled = true
	paint.emission = Color("ba4d05")
	prism.material = paint
	marker.mesh = prism
	add_child(marker)
	projectile.mesh = SphereMesh.new()
	projectile.material_override = paint
	add_child(projectile)


func _hud() -> void:
	_box(24,22,411,94)
	_label(46,35,"FABRIC     /     M1–M7  +  N2",16,MINT)
	_label(45,63,"Бетонная плита",28,Color.WHITE)
	_box(1040,22,536,94)
	state = _label(1064,34,"",21,Color.WHITE)
	metric = _label(1064,74,"",18,GOLD)
	_box(24,742,1552,136)
	for i in 4:
		buttons.append(_button(40+148*i,755,136,["1    3 кг","2    24 кг","3    84 кг","4    Клин"][i],_select.bind(i)))
	angle = _button(635,755,185,"",_turn)
	_button(833,755,163,"R   Трещины",_debug)
	_button(1009,755,153,"V   Проход",_walk_mode)
	_button(1175,755,141,"H   Сброс",_reset)
	_button(1329,755,225,"D   Демонстрация",_reset.bind(true))
	setting = _label(46,818,"",19,MINT)
	note = _label(406,818,"",19,GOLD)
	controls = _label(46,849,"",16,DIM)


func _new_world() -> World:
	return World.new()


func _reset(play := false) -> void:
	flight.clear()
	selected.clear()
	marker.hide()
	projectile.hide()
	schedule.active.clear()
	if world:
		world.free()
	world = _new_world()
	add_child(world)
	walking = false
	crossed = false
	actor.hide()
	actor.position = Vector3(3,0.87,12)
	vertical = true
	camera.size = 10.25
	look = Vector3(3,1.36,0.15)
	yaw = 0.13
	pitch = 0.21
	distance = 16
	_orbit()
	_choose(2)
	stage = 0
	timer = 1
	auto = play
	note.text = "Сначала пробейте плиту. Затем выберите клин и ударьте над отверстием."
	_refresh()


func _choose(i: int) -> void:
	tool = i
	if i<3:
		speed = SPEED[i]
	for j in buttons.size():
		var b: Button = buttons[j]
		b.get_theme_stylebox("normal").bg_color = GOLD if j==i else Color("293641")
		b.add_theme_color_override("font_color",Color("14212a") if j==i else Color.WHITE)


func _select(i: int) -> void:
	if walking or flight:
		return
	auto = false
	selected.clear()
	marker.hide()
	_choose(i)
	note.text = "ЛКМ ставит клин. Пробел повторяет удар по выбранной линии." if i==3 else "ЛКМ выбирает точку удара на плите или отделившейся секции."
	_refresh()


func _turn() -> void:
	if walking or flight:
		return
	vertical = not vertical
	_select(3)


func _debug() -> void:
	world.overlay(not world.debug)
	_refresh()


func _walk_mode() -> void:
	if flight or world.busy():
		return
	auto = false
	walking = not walking
	crossed = false
	inside = false
	actor.visible = walking
	actor.position = Vector3(3,0.87,3.3 if walking else 12.0)
	note.text = "Пройдите через пролом." if walking else "Можно продолжать разрушение."
	_refresh()


func _refresh() -> void:
	var count := world.sections.size()
	var kg := world.total()
	state.text = "Секций   %d     •     "%count+("Показ" if auto else ("Движение" if world.busy() or flight else "Покой"))
	metric.text = ("В секциях   %.1f кг         Отделено   %.1f кг"%[kg,world.accounted()-kg]).replace(".",",")
	setting.text = "Клин   /   %d ед."%CUT_WORK if tool>=3 else "%d кг    ×    %d м/с      %d Дж"%[WEIGHT[tool],speed,WEIGHT[tool]*speed*speed/2]
	angle.text = "T   "+("Вертикаль" if vertical else "Горизонталь")
	controls.text = "ЛКМ   удар в точку       Пробел   удар по центру / повтор клина       Колесо   скорость       ПКМ   камера       Z   масштаб"
	if walking:
		controls.text = "WASD    движение        V    вернуться к ударам"
	status = JSON.stringify({"stage":stage,"auto":auto,"busy":world.busy() or not flight.is_empty(),
		"parts":count,"shots":world.shots,"blows":world.blows,"kg":kg,"total":world.accounted(),
		"walk":walking,"crossed":crossed,"debug":world.debug,"z":actor.position.z,"tool":tool,
		"marker":marker.visible,"speed":speed,"visits":schedule.visits})


func _center() -> Dictionary:
	if tool==3 and selected and world.sections.has(selected.uid):
		return selected.duplicate()
	var item := world.largest()
	if not item:
		return {}
	var p := Vector2(item.center.x,item.center.y)
	if tool==3:
		if vertical:
			p.y = item.mesh.get_aabb().end.y
		else:
			p.x = item.mesh.get_aabb().position.x
	elif world.sections.size()==1:
		p = Vector2(3,0.93)
	else:
		# The centre of mass can lie in the hole. Aim at surviving material.
		var closest := INF
		for b in item.slab.boxes:
			var q: Vector3 = b.get_center()
			var d: float = item.center.distance_squared_to(q)
			if d<closest:
				closest = d
				p = Vector2(q.x,q.y)
	return {"uid":item.uid,"point":p,"world":world.frame_of(item)*Vector3(p.x,p.y,0.30)}


func _act(hit: Dictionary) -> void:
	if walking or flight or world.busy():
		return
	if not hit:
		_refresh()
		note.text = "Здесь нет материала. Выберите край пролома или другую секцию."
		return
	if tool<3:
		flight = hit.duplicate()
		flight.energy = WEIGHT[tool]*speed*speed*0.5
		flight.dir = camera.basis.z
		flight.distance = 3.8
		projectile.position = hit.world+flight.dir*flight.distance
		projectile.scale = Vector3.ONE*(0.13+sqrt(WEIGHT[tool])*0.021)
		projectile.show()
		_refresh()
		return
	var item: Dictionary = world.sections[hit.uid]
	var frame := world.frame_of(item)
	var result := world.wedge(hit.uid,hit.point,vertical,CUT_WORK)
	if not result:
		note.text = "Линия проходит вне уцелевших связей. Переставьте клин."
		selected.clear()
		marker.hide()
		auto = false
		_refresh()
		return
	if world.sections.has(hit.uid):
		selected = hit.duplicate()
		var axis := Basis(Vector3.BACK,PI if vertical else -PI/2)
		marker.transform = Transform3D(frame.basis*axis,hit.world+frame.basis*Vector3(0,0.07,0.07))
		marker.show()
		note.text = "Новых разрывов   %d      •      Осталось работы   %.1f ед.      •      Повторите удар."%[result.severed,result.left]
	else:
		selected.clear()
		marker.hide()
		note.text = "Раскол завершён. Теперь можно ударить по любой крупной секции."
	_feedback(hit.world,not marker.visible)


func _feedback(point: Vector3,heavy: bool) -> void:
	if DisplayServer.get_name()!="headless":
		player.stream = sounds[2 if heavy else 0]
		player.play()
	_dust({"point":point,"normal":Vector3.BACK},heavy)
	schedule.wake(world)
	_refresh()


func _demo_step() -> void:
	if stage<=5:
		_choose(1 if stage==1 else (2 if stage==2 else 3))
		_act(_center())
		if stage==2:
			timer = 1.55
	else:
		auto = false
		_refresh()


func _physics_process(dt: float) -> void:
	if flight:
		flight.distance -= speed*dt
		projectile.position = flight.world+flight.dir*flight.distance
		if flight.distance<=0:
			var shot := flight
			flight = {}
			projectile.hide()
			if world.fire(shot.uid,shot.point,shot.energy):
				note.text = "Новых разрывов   %d      •      Расчёт и сборка   %.2f мс"%[world.last_breaks,world.elapsed/1000.0]
				_feedback(shot.world,true)
			else:
				note.text = "Снаряд пролетел насквозь."
				_refresh()
	if schedule.active:
		schedule.step(dt)
		if not schedule.active:
			_refresh()
	if auto and not flight and not world.busy():
		timer -= dt
		if timer<=0:
			timer = 0.92
			stage += 1
			_demo_step()
	if walking:
		var axis := Vector3(int(Input.is_physical_key_pressed(KEY_D))-int(Input.is_physical_key_pressed(KEY_A)),0,
			int(Input.is_physical_key_pressed(KEY_S))-int(Input.is_physical_key_pressed(KEY_W)))
		Walker.walk(actor,axis,dt)
		if absf(actor.position.x-3)>2.75 or actor.position.z>0.6:
			inside = false
		elif actor.position.z>0 and actor.position.z<World.Plate.D:
			inside = true
		elif inside and actor.position.z< -0.28:
			crossed = true
			note.text = "Проход выполнен."
		_refresh()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_H: _reset()
			KEY_D:
				if not walking:
					_reset(true)
			KEY_V: _walk_mode()
			KEY_R: _debug()
			KEY_Z:
				camera.size = 8.5 if camera.size>9 else 10.25
			KEY_1,KEY_2,KEY_3,KEY_4: _select(event.keycode-KEY_1)
			KEY_G: _select(3)
			KEY_T: _turn()
			KEY_SPACE:
				if not walking and not flight and not world.busy():
					auto = false
					_act(_center())
	if walking or flight:
		return
	if event is InputEventMouseMotion and event.button_mask&MOUSE_BUTTON_MASK_RIGHT:
		yaw = clampf(yaw-event.relative.x*0.006,-1.28,1.28)
		pitch = clampf(pitch+event.relative.y*0.006,0.02,1.25)
		_orbit()
	if event is InputEventMouseButton and event.pressed:
		match event.button_index:
			MOUSE_BUTTON_LEFT:
				if not world.busy():
					auto = false
					_act(world.pick(camera.project_ray_origin(event.position),camera.project_ray_normal(event.position)))
			MOUSE_BUTTON_WHEEL_UP,MOUSE_BUTTON_WHEEL_DOWN:
				if tool<3 and not auto:
					speed = clampi(speed+(1 if event.button_index==MOUSE_BUTTON_WHEEL_UP else -1),4,36)
					_refresh()
