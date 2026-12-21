extends "rock_stage.gd"
const World = preload("fracture_world.gd")
const Schedule = preload("mono_schedule.gd")
const TITLES := ["Скол","Кувалда","Клин"]
var world: World
var sources := {}
var beam := false
var profile := 0
var schedule := Schedule.new()
var tool := 2
var horizontal := false
var wedge := {}
var marker: MeshInstance3D
var buttons := []
var title: Label
var masses: Label
var count: Label
var note: Label
var damage: Label
var cut: Button
var scan_button: Button
var demo := false
var next := 0.0
var status := ""


func _ready() -> void:
	get_window().title = "FABRIC    /    Раскол"
	_prepare_stage()
	_hud()
	_reset("--demo" in OS.get_cmdline_user_args())


func _hud() -> void:
	_box(28,24,431,108)
	_label(50,38,"FABRIC     /     РАСКОЛ      N2",16,MINT)
	title = _label(48,68,"",27,Color.WHITE)
	_box(1050,24,522,108)
	count = _label(1072,36,"",21,Color.WHITE)
	masses = _label(1072,69,"",17,GOLD)
	damage = _label(1072,98,"",15,DIM)
	_box(28,741,1544,136)
	for i in 3:
		buttons.append(_button(44+i*157,755,145,"%d   %s"%[i+1,TITLES[i]],_select.bind(i)))
	cut = _button(516,755,190,"",_rotate_cut)
	scan_button = _button(719,755,188,"",_scan)
	_button(920,755,189,"M   Материал",_profile)
	_button(1122,755,130,"B   Форма",_shape)
	_button(1265,755,116,"R   Сброс",_reset)
	_button(1394,755,158,"D   Показ",_reset.bind(true))
	note = _label(48,818,"",20,GOLD)
	_label(49,849,"ЛКМ    удар в точку       Пробел    продолжить / расколоть крупнейшую часть       ПКМ    вращение       Колесо    масштаб",16,DIM)


func _reset(play := false) -> void:
	demo = play
	schedule.active.clear()
	_clear_wedge()
	if world:
		world.free()
	if not sources.has(beam):
		var source := World.Volume.new()
		if beam:
			source.beam()
		else:
			source.bake()
		source.prepare_shapes()
		sources[beam] = source
	world = World.new()
	add_child(world)
	world.start(sources[beam],profile)
	yaw = 0.22
	pitch = 0.38
	distance = 4.9 if beam else 4.65
	look = Vector3(0,0.34 if beam else 0.49,0)
	_orbit()
	horizontal = false
	_set_tool(2)
	next = 1.1
	note.text = "Пробел — забить клин по центру. ЛКМ — выбрать линию раскола."
	_refresh()


func _profile() -> void:
	profile = (profile+1)%World.Graph.MATERIALS.size()
	_reset()


func _shape() -> void:
	beam = not beam
	profile = 3 if beam else 0
	_reset()


func _scan() -> void:
	world.inspect_damage(not world.scan)
	_refresh()


func _rotate_cut() -> void:
	demo = false
	horizontal = not horizontal
	_clear_wedge()
	note.text = "Выберите точку для нового направления."
	_refresh()


func _select(i: int) -> void:
	demo = false
	_clear_wedge()
	_set_tool(i)
	note.text = ["Ударьте по выступу, чтобы отделить небольшую часть.",
		"Повторные удары по одной линии углубляют трещину.",
		"Выберите точку клина мышью. Пробел продолжает удар по клину."][tool]
	_refresh()


func _set_tool(i: int) -> void:
	tool = i
	for j in buttons.size():
		var b: Button = buttons[j]
		var style: StyleBoxFlat = b.get_theme_stylebox("normal")
		style.bg_color = GOLD if j==tool else Color("293641")
		b.add_theme_color_override("font_color",Color("14212a") if j==tool else Color.WHITE)


func _refresh() -> void:
	title.text = ("Балка" if beam else "Валун")+"    /    "+world.material.title
	var sorted := []
	for item in world.pieces.values():
		sorted.append(item.kg)
	sorted.sort()
	sorted.reverse()
	var kg := PackedStringArray()
	for i in mini(4,sorted.size()):
		kg.append("%.1f"%sorted[i])
	count.text = "Тел   %d      •      "%sorted.size()+("В движении   %d"%world.active.size() if world.busy() else "Покой")
	masses.text = "Масса, кг     "+"   /   ".join(kg).replace(".",",")+("   …" if sorted.size()>4 else "")
	damage.text = "Разрывов   %d из %d       Ударов   %d"%[world.graph.broken,world.graph.bonds.size(),world.hits]
	scan_button.text = "F   "+("Скрыть сеть" if world.scan else "Связи")
	cut.text = "T   "+("Горизонталь" if horizontal else "Вертикаль")
	status = JSON.stringify({"hits":world.hits,"count":sorted.size(),"kg":sorted,"broken":world.graph.broken,
		"scan":world.scan,"auto":demo,"busy":world.busy(),"beam":beam,"profile":profile,"tool":tool,
		"wedge":not wedge.is_empty(),"visits":schedule.visits})


func _clear_wedge() -> void:
	if is_instance_valid(marker):
		marker.free()
	wedge.clear()


func _place_wedge(hit: Dictionary) -> void:
	wedge = hit.duplicate()
	if tool!=2:
		return
	marker = MeshInstance3D.new()
	var mesh := PrismMesh.new()
	mesh.size = Vector3(0.09,0.27,0.165)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color("ffa732")
	mat.metallic = 0.58
	mat.emission_enabled = true
	mat.emission = Color("8e380b")
	mesh.material = mat
	marker.mesh = mesh
	add_child(marker)


func _position_marker() -> void:
	if not is_instance_valid(marker):
		return
	var item: Dictionary = world.pieces[wedge.uid]
	var n: Vector3 = wedge.normal
	var across: Vector3 = wedge.axis.slide(n).normalized()
	if across.is_zero_approx():
		across = n.cross(Vector3(0.2,0.5,1)).normalized()
	var basis := Basis(across,-n,across.cross(-n))
	marker.transform = item.body.transform*Transform3D(basis,wedge.point-item.center+n*0.085)


func _aim(pos: Vector2) -> Dictionary:
	var hit := world.pick(camera.global_position,camera.project_ray_normal(pos))
	if hit:
		var item: Dictionary = world.pieces[hit.uid]
		var axis := Vector3.UP if horizontal else camera.basis.x
		hit.axis = item.body.global_basis.inverse()*axis
	return hit


func _strike(pos := Vector2.INF) -> void:
	var hit := {}
	if pos!=Vector2.INF or tool==0:
		_clear_wedge()
		hit = _aim(Vector2(800,450) if pos==Vector2.INF else pos)
	elif wedge:
		hit = wedge.duplicate()
	elif world.largest():
		hit = world.central(world.largest(),not horizontal)
	if not hit:
		note.text = "Выберите точку на поверхности любой части."
		demo = false
		_refresh()
		return
	var item: Dictionary = world.pieces[hit.uid]
	var point: Vector3 = item.body.transform*(hit.point-item.center)
	var normal: Vector3 = item.body.basis*hit.normal
	var result := world.strike(hit,[850.0,920.0,2500.0][tool],tool==0)
	if not result:
		note.text = "Здесь нет доступных связей. Выберите другое место или направление."
		_clear_wedge()
		demo = false
		_refresh()
		return
	var split: bool = result.groups.size()>1
	if DisplayServer.get_name()!="headless":
		player.stream = sounds[2 if split else tool]
		player.play()
	_dust({"point":point,"normal":normal},split)
	if split:
		_clear_wedge()
		schedule.wake(world)
		note.text = "Отдельных частей   %d     •     ЛКМ — удар по любой части, пробел — по крупнейшей."%result.groups.size()
		if demo:
			demo = false
	else:
		if not wedge and tool!=0:
			_place_wedge(hit)
			_position_marker()
		note.text = "Новых разрывов   %d      •      Продолжайте удар по той же линии."%result.severed
	_refresh()


func _physics_process(dt: float) -> void:
	if schedule.active:
		var before := world.active.size()
		schedule.step(dt)
		_position_marker()
		if before!=world.active.size():
			_refresh()
	if demo:
		next -= dt
		if next<=0:
			_strike()
			next = 1.05


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and event.button_mask&MOUSE_BUTTON_MASK_RIGHT:
		yaw -= event.relative.x*0.008
		pitch = clampf(pitch+event.relative.y*0.007,0.045,1.5)
		_orbit()
	if event is InputEventMouseButton and event.pressed:
		match event.button_index:
			MOUSE_BUTTON_LEFT:
				demo = false
				_strike(event.position)
			MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN:
				distance = clampf(distance*(0.9 if event.button_index==MOUSE_BUTTON_WHEEL_UP else 1.11),2,13)
				_orbit()
	if event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_1,KEY_2,KEY_3: _select(event.keycode-KEY_1)
			KEY_SPACE:
				demo = false
				_strike()
			KEY_R: _reset()
			KEY_D: _reset(true)
			KEY_B: _shape()
			KEY_M: _profile()
			KEY_T: _rotate_cut()
			KEY_F: _scan()
