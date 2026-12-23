extends CanvasLayer

# Keep the optical centre clear. All controls ignore the mouse so an ordinary
# click still reaches the world, even when the viewport is resized.
const INK := Color(0.035, 0.071, 0.09, 0.86)
const MINT := Color("97f7d9")
const SAND := Color("ffda93")
var _location: Label
var _peer: Label
var _actions: Label
var _reticle: Control
var _beacon: Control
var _tag: PanelContainer
var _moon_text: Label
var _target: Vector2
var _edge := Vector2.ZERO
var _radius := 0.
var _moon_at_center := false
var cruising := false
var magnification := 1.
var cruise_speed := 0.
var lunar := false
var player_moon := false
var operator := false
var _teleport_notice := ""
var _notice_until := 0


func _ready() -> void:
	layer = 92
	var panel := _panel(self)
	panel.position = Vector2(16, 16)
	var stack := VBoxContainer.new()
	stack.mouse_filter = Control.MOUSE_FILTER_IGNORE
	stack.add_theme_constant_override("separation", 1)
	panel.add_child(stack)
	_location = _line(stack, 22)
	_peer = _line(stack, 19)
	_peer.add_theme_color_override("font_color", Color("e5f0f5"))
	_beacon = Control.new()
	add_child(_beacon)
	_beacon.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_beacon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_beacon.draw.connect(_draw_beacon)
	_tag = _panel(_beacon)
	_moon_text = _line(_tag,20)
	_moon_text.add_theme_color_override("font_color",MINT)
	_beacon.hide()
	var dock := CenterContainer.new()
	dock.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(dock)
	dock.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	dock.offset_top = -145
	dock.offset_bottom = -96
	_actions = _line(_panel(dock), 19)
	_actions.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_reticle = Panel.new()
	_reticle.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var style := StyleBoxFlat.new()
	style.set_corner_radius_all(4)
	style.bg_color = Color.WHITE
	style.set_border_width_all(1)
	style.border_color = Color(0, 0, 0, 0.72)
	_reticle.add_theme_stylebox_override("panel", style)
	add_child(_reticle)
	_reticle.set_anchors_preset(Control.PRESET_CENTER)
	_reticle.offset_left = -3
	_reticle.offset_right = 3
	_reticle.offset_top = -3
	_reticle.offset_bottom = 3


func _panel(parent: Node) -> PanelContainer:
	var panel := PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var style := StyleBoxFlat.new()
	style.bg_color = INK
	style.set_corner_radius_all(7)
	for side in [SIDE_LEFT, SIDE_RIGHT, SIDE_TOP, SIDE_BOTTOM]:
		style.set_content_margin(side, 14 if side in [SIDE_LEFT, SIDE_RIGHT] else 8)
	panel.add_theme_stylebox_override("panel", style)
	parent.add_child(panel)
	return panel


func _line(parent: Control, font_size: int) -> Label:
	var label := Label.new()
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_font_size_override("font_size", font_size)
	parent.add_child(label)
	return label


func _metres(value: float) -> String:
	return "%.1f км" % (value / 1000.0) if absf(value) >= 1000.0 else "%.1f м" % value


func navigation(camera: Camera3D, vector: Vector3, distance: float, flight: bool) -> void:
	_beacon.visible = false
	_moon_at_center = false
	if vector.length_squared() < 1. or distance < 500000.:
		return
	var size := _beacon.size
	var half := size*.5
	var local := camera.global_basis.transposed()*vector.normalized()
	var focal := half.y/tan(deg_to_rad(camera.fov)*.5)
	var ray := Vector2(local.x,-local.y)
	var point := half+ray*focal/maxf(-local.z,.00001)
	var margin := Vector2(38.,128.)
	var bounds := Rect2(margin,size-2.*margin)
	var ratio := preload("res://scripts/world/moon_range/site.gd").MOON_RADIUS/vector.length()
	_radius = focal*ratio/sqrt(maxf(.0001,1.-ratio*ratio))
	if _radius > half.y*.66:
		return
	_moon_at_center = local.z < 0. and point.distance_to(half) < _radius+7.
	_edge = Vector2.ZERO
	if local.z >= 0. or not bounds.has_point(point):
		if not flight:
			return
		_edge = ray.normalized() if ray.length_squared() > .000001 else Vector2.UP
		var limit := (half-margin)/_edge.abs().max(Vector2.ONE*.00001)
		point = half + _edge*minf(limit.x,limit.y)
	_target = point
	_beacon.visible = true
	var km := str(roundi(distance/1000.))
	if km.length() > 3:
		km = km.insert(km.length()-3," ")
	_moon_text.text = "ЛУНА    %s км" % km
	_tag.reset_size()
	var shift := (maxf(24.,_radius)+15.) if _edge == Vector2.ZERO else 27.
	var label_pos := point + Vector2(-_tag.size.x*.5,shift)
	if label_pos.y+_tag.size.y > size.y-132.:
		label_pos.y = point.y-shift-_tag.size.y
	_tag.position = label_pos.clamp(Vector2(12.,12.),size-_tag.size-Vector2(12.,12.))
	_beacon.queue_redraw()


func _draw_beacon() -> void:
	for width in [5.,2.]:
		var color := Color(0.,.05,.09,.84) if width > 2. else MINT
		if _edge != Vector2.ZERO:
			var a := _target-_edge*14.
			var wing := _edge.orthogonal()*10.
			_beacon.draw_polyline(PackedVector2Array([a-wing,_target,a+wing]),color,width,true)
		else:
			for i in 4:
				var a := i*PI*.5
				_beacon.draw_arc(_target,maxf(20.,_radius+12.),a-.34,a+.34,12,color,width,true)


func teleport_refused(reason: String) -> void:
	match reason:
		"TERRAIN": _teleport_notice = "В точке камеры грунт. Выберите свободное место."
		"WALL": _teleport_notice = "Переносу мешает строение или предмет."
		"BUSY": _teleport_notice = "Сервер занят. Повторите F2 через секунду."
		_: _teleport_notice = "Сервер отклонил телепортацию."
	_notice_until = Time.get_ticks_msec() + 3000


func refresh(identity: String, seam: Dictionary, peer: String, item: String,
		flight: bool, distance: float, third_person: bool, speed: float, altitude: float) -> void:
	# The inherited USER1 primary region "a" is served by the range worker B.
	var area := "Подключение"
	match seam.get("region_id", ""):
		"region/user1/a": area = "ПОЛИГОН   /   Сервер B"
		"region/user1/b": area = "ЗЕМЛЯ   /   Сервер A"
	if player_moon:
		area = "ЛУНА   /   Сервер C   ·   1,62 м/с²"
	if not flight:
		_notice_until = 0
		_location.text = "%s      ·      Игрок %s" % [area, identity.to_upper()]
		_peer.text = peer
	_location.add_theme_color_override("font_color", SAND if flight else MINT)
	_reticle.visible = not flight and not third_person and not _moon_at_center
	if flight:
		var selected := cruise_speed if cruising else speed
		var speed_text := _metres(selected) + "/с"
		if selected >= preload("earth_mvp_free_camera.gd").MAX_SPEED:
			speed_text = "1 c  (%.3f км/с)" % (selected / 1000.)
		_location.text = "Наблюдатель   ·   %s   ·   Высота %s" % [speed_text, _metres(altitude)]
		_location.text += "   ·   Луна" if lunar else "   ·   Земля"
		if magnification > 1.:
			_location.text += "   ·   ×%d" % int(magnification)
		_peer.text = "Тело в %s   ·   %s   ·   Игрок %s" % [_metres(distance), area, identity.to_upper()]
		if lunar != player_moon:
			_peer.text = "Тело на Луне" if player_moon else "Тело на Земле"
		if Time.get_ticks_msec() < _notice_until:
			_peer.text = _teleport_notice
		_actions.text = "WASD  Полёт    Колесо  Скорость    Z  Оптика    F2  Перенос    F3  В тело"
		if cruising:
			_actions.text = "Курс на лунную площадку    ·    WASD  Взять управление    F3  В тело"
		elif not lunar:
			_actions.text += "    M  Наведение"
	elif lunar:
		_actions.text = "ЛКМ  %s    J  Засыпать    K  Уплотнить    F3  Полёт    tp earth  Земля" % ("Кирка" if item == "Кирка" else "Копать")
	elif item.begins_with("Проба "):
		_actions.text = "%s     ЛКМ  Выстрел     Колесо  Шар     F4  Убрать" % item
	elif item == "Кирка":
		_actions.text = "ЛКМ  Удар киркой     E  Подобрать     Tab  Рюкзак     V  Камера     F3  Полёт"
	elif item == "Лопата":
		_actions.text = "ЛКМ  Копать    J  Засыпать    K  Уплотнить    Y  Передать    G  Положить    Tab  Рюкзак"
	elif not item.is_empty():
		_actions.text = "%s     Y  Передать     G  Положить     T  Бросить     Tab  Рюкзак" % item
	else:
		_actions.text = "1 – 0  Выбрать     E  Подобрать     Tab  Рюкзак     V  Камера     F3  Полёт"
	if operator and not lunar and not flight and item in ["","Кирка"]:
		_actions.text += "     F4  Пистолет"
