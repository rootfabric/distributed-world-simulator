extends Node3D
const Home = preload("res://scripts/research/fabric_planet/m8_house.gd")
const WEIGHT := [3,24,84]
const GUIDE := [Vector2(2.51,0.72),Vector2(3,0.66),Vector2(0.46,0.95)]
const MINT := "73edd4"
const GOLD := "ffc16a"
var home: Home
var schedule := preload("res://scripts/research/fabric_planet/mono_schedule.gd").new()
var camera := Camera3D.new()
var ui := CanvasLayer.new()
var info := Label.new()
var status := ""
var header := Label.new()
var helper := Label.new()
var bottom := Label.new()
var cards := []
var cursor := MeshInstance3D.new()
var shot := MeshInstance3D.new()
var cache := {}
var auto := false
var stage := 0
var pause := 0
var choice := 1
var speed := 10
var selected := 0
var rear := 0
var angle := -0.34
var pitch := 0.26
var debug := false
var aim := Vector2.ZERO
var firing := -1
var contact := Vector2.ZERO
var velocity := 0.0
var energy := 0.0
var message := ""
var dirty := true


func _block(parent: Node,at: Vector3,dims: Vector3,color: String) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = dims
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(color)
	mesh.material = mat
	node.mesh = mesh
	node.position = at
	parent.add_child(node)
	return node


func _label(node: Label,at: Vector2,width: float,font: int,tint: String) -> void:
	node.position = at
	node.size = Vector2(width,42)
	node.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	node.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	node.add_theme_font_size_override("font_size",font)
	node.add_theme_color_override("font_color",Color(tint))
	var panel := StyleBoxFlat.new()
	panel.bg_color = Color("0a1925ee")
	panel.set_corner_radius_all(7)
	node.add_theme_stylebox_override("normal",panel)
	ui.add_child(node)


func _ground_size() -> Vector3:
	return Vector3(100,1,100)


func _ready() -> void:
	get_window().title = "FABRIC   /   M8   /   Бетонный дом"
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color("223849")
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("d4e0ef")
	env.ambient_light_energy = 0.36
	camera.environment = env
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.keep_aspect = Camera3D.KEEP_WIDTH
	camera.size = 25.4
	camera.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	add_child(camera)
	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-49,34,0)
	light.shadow_enabled = true
	light.light_energy = 0.68
	add_child(light)
	var floor_body := StaticBody3D.new()
	floor_body.set_meta("ground",true)
	var col := CollisionShape3D.new()
	col.shape = BoxShape3D.new()
	col.shape.size = _ground_size()
	col.position.y = -col.shape.size.y/2
	floor_body.add_child(col)
	add_child(floor_body)
	_block(self,Vector3.DOWN*0.51,Vector3(100,1,100),"344658")
	for i in range(-15,16):
		_block(self,Vector3(i,0,0),Vector3(0.012,0.004,26),"405567")
		_block(self,Vector3(0,0,i),Vector3(30,0.004,0.012),"405567")
	for side in [-1,1]:
		for i in 2:
			var color := "ffb652" if i==0 else "6edaca"
			_block(self,Vector3(i*6-3,0.01,side*2.75),Vector3(5.85,0.01,0.06),color)
			for k in 6:
				_block(self,Vector3(i*6-6+k,0.01,side*2.91),Vector3(0.03,0.01,0.23),color)
		_block(self,Vector3(6.25*side,0.01,0),Vector3(0.06,0.01,5.56),"7c99a5")
		_block(self,Vector3(6.25*side,0.15,2.75),Vector3(0.13,0.30,0.13),"ed994a")
	var ring := TorusMesh.new()
	ring.inner_radius = 0.105
	ring.outer_radius = 0.139
	cursor.mesh = ring
	cursor.rotation.x = PI/2
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color("ff801f")
	cursor.material_override = mat
	add_child(cursor)
	shot.mesh = SphereMesh.new()
	shot.material_override = mat
	add_child(shot)
	add_child(ui)
	_label(header,Vector2(32,18),1536,25,MINT)
	for i in 2:
		var card := Label.new()
		cards.append(card)
		_label(card,Vector2(32+i*780,76),756,20,GOLD if i==0 else MINT)
	_label(info,Vector2(32,730),1536,21,"f4f1e5")
	_label(helper,Vector2(32,786),1536,20,GOLD)
	_label(bottom,Vector2(32,836),1536,19,"d2e5ec")
	bottom.text = "ПКМ   вращение        F   другой фасад        R   трещины        Пробел   этап опыта        H   заново        D   показ"
	reset(OS.get_cmdline_user_args().has("--demo"))


func _camera() -> void:
	var center := Vector3(0,2.74,0)
	var dir := Vector3(sin(angle),tan(pitch),cos(angle))*(1-2*rear)
	dir.y = tan(pitch)
	camera.position = center+dir*22
	camera.look_at(center)
	cursor.visible = false
	dirty = true


func reset(show: bool) -> void:
	schedule.active.clear()
	if home:
		home.free()
	home = Home.new()
	add_child(home)
	home.setup(cache)
	selected = 0
	rear = 0
	angle = -0.34
	pitch = 0.26
	debug = false
	message = ""
	choice = 1
	speed = 10
	auto = show
	stage = 0
	pause = 0
	firing = -1
	shot.visible = false
	_camera()


func _busy() -> bool:
	return firing>=0 or home.busy()


func _pick(pixel: Vector2) -> bool:
	cursor.visible = false
	var point = Plane(Vector3.BACK,(1-2*rear)*Home.SPAN/2).intersects_ray(
		camera.project_ray_origin(pixel),camera.project_ray_normal(pixel))
	if point==null:
		return false
	for i in range(rear,8,2):
		var wall := home.walls[i]
		if not wall.live:
			continue
		var p := wall.to_local(point)
		var uv := Vector2(p.x,p.y)
		if Home.Slab.cell(uv)>=0:
			aim = uv
			selected = i
			cursor.visible = true
			cursor.position = point+wall.basis.z*0.018
			return true
	return false


func _fire(i: int,p: Vector2) -> void:
	if _busy() or not home.walls[i].live:
		return
	selected = i
	firing = i
	contact = p
	velocity = speed
	energy = WEIGHT[choice]*velocity*velocity/2.0
	var wall := home.walls[i]
	shot.position = wall.to_global(Vector3(p.x,p.y,4.8))
	shot.scale = Vector3.ONE*(0.18+0.08*choice)
	shot.visible = true
	cursor.visible = false
	message = ""
	dirty = true


func _guide() -> void:
	if _busy() or stage>=3:
		return
	if rear:
		rear = 0
		_camera()
	choice = 1 if stage==0 else 2
	speed = 10 if stage==0 else 24
	_fire(0,GUIDE[stage])
	stage += 1


func _input(e: InputEvent) -> void:
	if not home:
		return
	if e is InputEventKey and e.pressed and not e.echo:
		var k: int = e.physical_keycode
		if k==KEY_H or k==KEY_D:
			reset(k==KEY_D)
			return
		if auto:
			return
		match k:
			KEY_F:
				rear = 1-rear
				selected = selected/2*2+rear
				_camera()
			KEY_R:
				debug = not debug
				for wall in home.walls:
					if wall.live:
						wall.overlay(debug)
			KEY_SPACE: _guide()
			KEY_1,KEY_2,KEY_3: choice = k-KEY_1
			KEY_EQUAL,KEY_KP_ADD: speed = mini(36,speed+2)
			KEY_MINUS,KEY_KP_SUBTRACT: speed = maxi(4,speed-2)
		dirty = true
	if auto:
		return
	if e is InputEventMouseMotion:
		if e.button_mask & MOUSE_BUTTON_MASK_RIGHT:
			angle = clampf(angle-e.relative.x*0.006,-1.16,1.16)
			pitch = clampf(pitch+e.relative.y*0.005,0.05,0.87)
			_camera()
		elif not _busy():
			_pick(e.position)
			dirty = true
	if e is InputEventMouseButton and e.pressed:
		match e.button_index:
			MOUSE_BUTTON_LEFT:
				if not _busy() and _pick(e.position):
					_fire(selected,aim)
			MOUSE_BUTTON_WHEEL_UP: speed = mini(36,speed+2)
			MOUSE_BUTTON_WHEEL_DOWN: speed = maxi(4,speed-2)
		dirty = true


func _contact() -> void:
	if not home.impact(firing,contact,energy):
		message = "Попадание в проём"
	schedule.wake(home)


func _physics_process(dt: float) -> void:
	if firing>=0:
		var w := home.walls[firing]
		shot.position -= w.basis.z*velocity*dt
		if w.to_local(shot.position).z<=Home.Slab.D:
			_contact()
			firing = -1
			shot.visible = false
		dirty = true
	elif not schedule.active.is_empty():
		schedule.step(dt)
		dirty = true
	elif auto:
		pause += 1
		if pause>=80:
			pause = 0
			if stage<3:
				_guide()
			else:
				auto = false
				message = "Управление передано"
				dirty = true
	if dirty:
		_report()
		dirty = false


func _report() -> void:
	var state := "ПОКАЗ" if auto else ("ДИНАМИКА" if _busy() else "ПОКОЙ")
	header.text = "FABRIC     /     M8          БЕТОННЫЙ ДОМ          %s         %d кг   ×   %d м/с          %d Дж" % [
		state,WEIGHT[choice],speed,WEIGHT[choice]*speed*speed/2]
	for bay in 2:
		var i := bay*4+rear
		var ratios := []
		for id in [i,i+2]:
			var wall := home.walls[id]
			ratios.append("%d %%" % roundi(100*wall.ratio) if wall.live else "обвал")
		var text := "%s    /    %s      Нагрузка     I   %s       II   %s       Плит   %d/2" % [
			"А" if bay==0 else "Б","Тыл" if rear else "Фасад",ratios[0],ratios[1],
			int(home.decks.has(i/2))+int(home.decks.has(i/2+1))]
		cards[bay if rear==0 else 1-bay].text = text
		cards[bay if rear==0 else 1-bay].add_theme_color_override("font_color",Color(GOLD if bay==0 else MINT))
	if home.last.is_empty():
		info.text = "Два этажа     ·     8 несущих стен     ·     4 перекрытия     ·     %.1f т     ·     Отказ при нагрузке свыше 100 %%" % (home.stock/1000)
	else:
		var d := home.last
		var load_text := "Нет сечения" if d.no_section else "Нагрузка   %d %%" % roundi(d.ratio*100)
		info.text = "%s      Участков обновлено   %d/64      Упало стен   %d      плит   %d      Активных тел   %d      Расчёт   %.2f мс" % [
			load_text,d.tiles,home.broken_walls,home.deck_losses,home.debris.active.size(),d.impact/1000.0]
	helper.text = "ЛКМ   выстрел          1–3   масса          Колесо / ±   скорость"
	if auto:
		helper.text += "          ·          "+["Проверка опор","Локальный скол","Разрушение среднего простенка","Потеря опоры"][stage]
	elif message!="":
		helper.text += "          ·          "+message
	var target := camera.unproject_position(home.walls[4].to_global(Vector3(3,0.66,0.3)))
	status = JSON.stringify({"auto":auto,"stage":stage,"busy":_busy(),"hits":home.hits,"walls":home.broken_walls,
		"decks":home.deck_losses,"live":home.debris.active.size(),"rear":rear,"debug":debug,
		"target":[target.x,target.y],"last":home.last,"balance":home.balance()})
