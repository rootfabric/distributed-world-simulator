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
var cruising := false
var magnification := 1.
var cruise_speed := 0.
var lunar := false
var player_moon := false
var operator := false
var _meter := preload("earth_frame_meter.gd").new()
var _meter_panel: Control
var _rates := []
var _load_counts: Label
var _physics: Label
var _pieces: Label
var _teleport_notice := ""
var _notice_until := 0


func _ready() -> void:
	layer = 92
	_setup_meter()
	var panel := _panel(self)
	panel.position = Vector2(16, 16)
	var stack := VBoxContainer.new()
	stack.mouse_filter = Control.MOUSE_FILTER_IGNORE
	stack.add_theme_constant_override("separation", 1)
	panel.add_child(stack)
	_location = _line(stack, 22)
	_peer = _line(stack, 19)
	_peer.add_theme_color_override("font_color", Color("e5f0f5"))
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
	_reticle.visible = not flight and not third_person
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
		_actions.text = "WASD  Полёт    Колесо  Скорость    F2  Перенос    F3  В тело"
		if cruising:
			_actions.text = "Курс на лунную площадку    ·    WASD  Взять управление    F3  В тело"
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


func _setup_meter() -> void:
	var corner := MarginContainer.new()
	corner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(corner)
	corner.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	corner.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	corner.offset_top = 16
	corner.offset_right = -16
	_meter_panel = corner
	var stack := VBoxContainer.new()
	stack.mouse_filter = Control.MOUSE_FILTER_IGNORE
	stack.add_theme_constant_override("separation",2)
	_panel(corner).add_child(stack)
	var grid := GridContainer.new()
	grid.mouse_filter = Control.MOUSE_FILTER_IGNORE
	grid.columns = 3
	grid.add_theme_constant_override("h_separation",16)
	grid.add_theme_constant_override("v_separation",0)
	stack.add_child(grid)
	var titles := ["Клиент","Общий M3","Здания B"]
	if OS.has_environment("DWS_M3_PAIR_CLIENT"):
		titles = ["Клиент","M3 B","Здания B","M3 A"]
	for title in titles:
		var label := _line(grid,19)
		label.text = title
		var fps := _line(grid,20)
		fps.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		fps.custom_minimum_size.x = 79
		var peak := _line(grid,18)
		peak.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		peak.custom_minimum_size.x = 105
		_rates.append([fps,peak,label])
	_load_counts = _line(stack,18)
	_load_counts.visible = false
	_physics = _line(stack,18)
	_pieces = _line(stack,18)
	_physics.add_theme_color_override("font_color",Color("e5f0f5"))
	_pieces.add_theme_color_override("font_color",Color("e5f0f5"))
	_draw_meter({})


func _rate(index: int, data: Dictionary) -> void:
	var fps: Label = _rates[index][0]
	var peak: Label = _rates[index][1]
	var rate := int(data.get("fps",-1))
	var ms := int(data.get("peak_ms",-1))
	fps.text = "%d FPS" % rate if rate>=0 else "— FPS"
	peak.text = "пик %d мс" % ms if ms>=0 else "пик — мс"
	fps.add_theme_color_override("font_color",MINT if rate>=50 else SAND)
	peak.add_theme_color_override("font_color",Color("ff9379") if ms>=50 else Color("c2d2dd"))


func _draw_meter(server: Dictionary) -> void:
	_rate(0,_meter.sample)
	_rate(1,server)
	_rate(2,{"fps":server.get("building_fps",-1),"peak_ms":server.get("building_peak_ms",-1)})
	if _rates.size() == 4:
		_rate(3,server.get("outside",{}))
		for index in [1,3]:
			var role := "B" if index==1 else "A"
			var local: bool = server.get("region")==role
			var label: Label = _rates[index][2]
			label.text = "M3 "+role+(" · ваш" if local else "")
			label.add_theme_color_override("font_color",MINT if local else Color("c2d2dd"))
	var blocks: Dictionary = server.get("loose",{})
	var a := int(blocks.get("A",{}).get("count",0))
	var b := int(blocks.get("B",{}).get("count",0))
	_load_counts.visible = a+b > 0
	_load_counts.text = "Блоки    A  %d     ·     B  %d" % [a,b]
	var shown := int(blocks.get("A",{}).get("shown",a))+int(blocks.get("B",{}).get("shown",b))
	if shown<a+b:
		_load_counts.text += "    ·    видно %d" % shown
	if not server.has("active_bodies"):
		_physics.text = "Нет данных B" if _rates.size() == 4 else "Нет данных сервера"
		_pieces.text = "Обломки   —"
	else:
		_physics.text = "Активных физ. тел    %d" % int(server.active_bodies)
		_pieces.text = "Обломки    %d движ.   ·   %d в покое" % [server.moving,server.parked]
	if _rates.size() == 4:
		var outside: Dictionary = server.get("outside",{})
		_physics.text = "Активные тела    A  %s     ·     B  %s" % [
			outside.get("active_bodies","—"),server.get("local_active","—")]
		if a+b > 0:
			_physics.text = "В движении    A  %d     ·     B  %d" % [
				blocks.get("A",{}).get("moving",0),blocks.get("B",{}).get("moving",0)]
		var parts := int(outside.get("items",{}).get("rubble",0))
		if parts>0:
			_pieces.text += "   ·   A  %d" % parts


func sample_performance(client) -> void:
	if _meter.tick(Time.get_ticks_usec()) and _meter_panel.visible:
		_draw_meter(client.earth_performance())


func meter_command(mode: String,client) -> Dictionary:
	match mode:
		"toggle": _meter_panel.visible = not _meter_panel.visible
		"on": _meter_panel.show()
		"off": _meter_panel.hide()
		"status": pass
		_:
			return {"success":false,"error_code":"FPS_BAD_MODE","output":"fps [on|off|status]"}
	var server: Dictionary = client.earth_performance()
	_draw_meter(server)
	var data := {"enabled":_meter_panel.visible,"client":_meter.sample,"server":server}
	var message := "Показатели включены" if _meter_panel.visible else "Показатели скрыты"
	return {"success":true,"details":data,"output":message if mode!="status" else JSON.stringify(data)}


func set_driver(driving: bool, nearby: bool) -> void:
	if driving:
		_actions.text = "W / S  Ход      A / D  Руль      Пробел  Тормоз      C  Камера      E  Выйти"
		_reticle.visible = false
	elif nearby:
		_actions.text = _actions.text.replace("E  Подобрать", "E  Багги")
