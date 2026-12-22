extends "res://scripts/research/fabric_planet/m8_range.gd"
const Tower = preload("res://scripts/research/fabric_planet/highrise.gd")
const DETAIL := Rect2(Vector2(602,169),Vector2(960,462))
var tower: Tower
var levels := 40
var focus := 1
var close_cam := Camera3D.new()
var face_label := Label.new()
var sizes := []
var top := false
var max_us := 0
var detail_view := SubViewport.new()
var selector := ColorRect.new()


func _ground_size() -> Vector3:
	return Tower.GROUND


func _button(title: String,rect: Rect2,callback: Callable) -> Button:
	var b := Button.new()
	b.text = title
	b.position = rect.position
	b.size = rect.size
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_size_override("font_size",20)
	for mode in ["normal","hover","pressed"]:
		var style := StyleBoxFlat.new()
		style.bg_color = Color("193546" if mode=="normal" else "286572")
		style.set_corner_radius_all(7)
		b.add_theme_stylebox_override(mode,style)
	b.pressed.connect(callback)
	ui.add_child(b)
	return b


func _ready() -> void:
	super._ready()
	get_window().title = "FABRIC    /    Высотный полигон"
	cards[0].position = Vector2(32,82)
	cards[0].size.x = 546
	cards[1].position = Vector2(602,120)
	cards[1].size.x = 960
	for k in 4:
		var n: int = Tower.HEIGHTS[k]
		sizes.append(_button("F%d     %d этажей" % [k+1,n],Rect2(602+k*243,72,231,42),_select_size.bind(n)))
	var container := SubViewportContainer.new()
	container.mouse_filter = Control.MOUSE_FILTER_IGNORE
	container.position = DETAIL.position
	container.size = DETAIL.size
	ui.add_child(container)
	detail_view.size = Vector2i(DETAIL.size)
	detail_view.world_3d = get_world_3d()
	container.add_child(detail_view)
	close_cam.environment = camera.environment
	close_cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	close_cam.keep_aspect = Camera3D.KEEP_WIDTH
	close_cam.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	detail_view.add_child(close_cam)
	close_cam.current = true
	selector.color = Color("ffd075")
	selector.size = Vector2(12,4)
	selector.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ui.add_child(selector)
	_label(face_label,Vector2(32,675),546,19,MINT)
	_button("B     Удар по основанию",Rect2(602,647,378,60),_sequence.bind(false))
	_button("T     Каскад сверху",Rect2(993,647,344,60),_sequence.bind(true))
	_button("H     Сброс",Rect2(1350,647,212,60),reset.bind(false))
	bottom.text = "ЛКМ    выстрел        1–3    масса        Колесо    скорость        ПКМ    поворот        F    фасад        R    трещины        ↑ ↓    этаж"
	_camera()


func _select_size(n: int) -> void:
	levels = n
	reset(false)


func _sequence(from_top: bool) -> void:
	reset(true)
	top = from_top
	focus = levels if top else 1
	_camera()


func reset(show: bool) -> void:
	schedule.active.clear()
	if home:
		home.free()
	tower = Tower.new(levels)
	home = tower
	add_child(home)
	home.setup(cache)
	rear = 0
	angle = -0.32
	pitch = 0.14
	selected = 0
	choice = 2
	speed = 24
	shot.visible = false
	firing = -1
	debug = false
	auto = show
	top = false
	pause = 0
	stage = 0
	max_us = 0
	focus = 1
	message = ""
	_camera()


func _camera() -> void:
	var height := levels*Tower.HEIGHT
	var dir := Vector3(sin(angle),tan(pitch),cos(angle))*(1-2*rear)
	dir.y = tan(pitch)
	camera.size = (height+4)*2.98
	var center := Vector3(0,height*0.410-0.5,0)
	camera.position = center+dir*(height+24)
	camera.look_at(center)
	camera.position += camera.basis.x*camera.size*0.309
	if close_cam.is_inside_tree():
		close_cam.size = 21.0
		var aim_y := clampf((focus-0.5)*Tower.HEIGHT,3.4,height-3.1)
		var at := Vector3(0,aim_y,0)
		close_cam.position = at+dir*25
		close_cam.look_at(at)
	selector.position = camera.unproject_position(Vector3(0,(focus-0.5)*Tower.HEIGHT,0))-Vector2(6200.0/camera.size+19,2)
	cursor.visible = false
	dirty = true


func _pick(pixel: Vector2) -> bool:
	cursor.visible = false
	var cam := camera
	if DETAIL.has_point(pixel):
		cam = close_cam
		pixel -= DETAIL.position
	elif pixel.x>590 or pixel.y<125 or pixel.y>675:
		return false
	# Both cameras are orthographic. Invert their projected façade basis
	# directly to keep virtual and subviewport screen coordinates aligned.
	var base := Vector3(0,0,(1-2*rear)*Tower.SPAN/2)
	var zero := cam.unproject_position(base)
	var screen := Transform2D(cam.unproject_position(base+Vector3.RIGHT)-zero,
		cam.unproject_position(base+Vector3.UP)-zero,zero)
	var point := screen.affine_inverse()*pixel
	var pos := Vector3(point.x,point.y,base.z)
	var index := 2*floori(pos.y/Tower.HEIGHT)+rear
	if index<0 or index>=tower.walls.size() or not tower.walls[index].live:
		return false
	var wall := tower.walls[index]
	var p := wall.to_local(pos)
	aim = Vector2(p.x,p.y)
	if Tower.Slab.cell(aim)<0:
		return false
	selected = index
	if cam==camera and focus!=index/2+1:
		focus = index/2+1
		_camera()
	cursor.visible = true
	cursor.position = pos+wall.basis.z*0.018
	return true


func _guide() -> void:
	if _busy() or stage>=3:
		return
	var i := 2*(levels-1) if top else 0
	if not tower.walls[i].live or tower.deck_losses:
		auto = false
		return
	choice = 2
	speed = 24
	_fire(i,Tower.GUIDED[stage])
	stage += 1


func _input(e: InputEvent) -> void:
	if not home:
		return
	if e is InputEventKey and e.pressed and not e.echo:
		var k: int = e.physical_keycode
		if k>=KEY_F1 and k<=KEY_F4:
			_select_size(Tower.HEIGHTS[k-KEY_F1])
			return
		if k==KEY_B or k==KEY_T:
			_sequence(k==KEY_T)
			return
		if k==KEY_UP or k==KEY_DOWN:
			focus = clampi(focus+(1 if k==KEY_UP else -1),1,levels)
			_camera()
			return
	super._input(e)


func _physics_process(dt: float) -> void:
	var active := _busy()
	var before := tower.deck_losses
	var start := Time.get_ticks_usec()
	super._physics_process(dt)
	if active:
		var elapsed := Time.get_ticks_usec()-start
		if elapsed>max_us:
			max_us = elapsed
			dirty = true
	if tower.deck_losses!=before:
		focus = maxi(1,levels-tower.deck_losses)
		_camera()
	if not _busy() and tower.deck_losses and auto:
		auto = false
		message = "Управление передано"
		_report()
		dirty = false


func _report() -> void:
	var state := "ПОКАЗ" if auto else ("ДИНАМИКА" if _busy() else "ПОКОЙ")
	header.text = "FABRIC    /    M9          ВЫСОТНЫЙ ПОЛИГОН              %s            %.1f м          %.1f т" % [
		state,levels*Tower.HEIGHT,tower.stock/1000]
	for i in sizes.size():
		sizes[i].modulate = Color(MINT if levels==Tower.HEIGHTS[i] else "ffffff")
	cards[0].text = "ОБЩИЙ ВИД     ·     %d этажей" % levels
	cards[1].text = "КРУПНЫЙ ПЛАН     ·     %s     ·     Этаж %d     ·     %d кг   ×   %d м/с" % [
		"Фасад" if not rear else "Тыл",focus,WEIGHT[choice],speed]
	face_label.text = "Уцелело перекрытий    %d / %d" % [tower.decks.size(),levels]
	info.text = "Отказов опор   %d      Контактов   %d      Тел   %d      Пик тел   %d      В статике   %d      Пик скрипта   %.2f мс" % [
		tower.history.size(),tower.contacts,tower.debris.active.size(),tower.peak,tower.debris.parked.size(),max_us*0.001]
	helper.text = "Наведите мышь на этаж слева. Стреляйте по стене в любом из двух видов."
	if auto:
		helper.text = "Три удара в верхнюю стену" if top else "Потеря опоры первого этажа"
	elif message!="":
		helper.text = message
	elif tower.deck_losses:
		helper.text = "Для нового опыта выберите высоту или способ разрушения."
	var target := close_cam.unproject_position(tower.walls[0].to_global(Vector3(3,0.66,0.3)))+DETAIL.position
	status = JSON.stringify({"auto":auto,"busy":_busy(),"hits":tower.hits,"lost":tower.deck_losses,
		"floors":levels,"focus":focus,"top":top,"peak":tower.peak,"active":tower.debris.active.size(),
		"balance":tower.balance(),"target":[target.x,target.y],"stage":stage})
