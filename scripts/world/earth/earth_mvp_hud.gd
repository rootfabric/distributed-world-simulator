extends CanvasLayer

# Keep the optical centre clear. All controls ignore the mouse so an ordinary
# click still reaches the world, even when the viewport is resized.
const INK := Color(0.035, 0.071, 0.09, 0.86)
const MINT := Color("97f7d9")
const SAND := Color("ffda93")
var _location: Label
var _peer: Label
var _surface: Label

var _climate: Label
var _actions: Label
var _reticle: Control
var cruising := false
var magnification := 1.
var in_space := false
var probe_temperature := 0.
var overheated := false
var sun_route := false
var cruise_speed := 0.
var lunar := false
var player_moon := false
var operator := false
var _meter := preload("earth_frame_meter.gd").new()
var _meter_panel: Control
var _rates := []
var _links := []
var _gaps: Label
var _ack: Label
var _queue: Label
var _prediction: Label
var _camera_step: Label
var walk := preload("earth_frame_meter.gd").Walk.new()
var _diagnosis: Label
var _next_log := 0
var _load_counts: Label
var cube_view: MultiMeshInstance3D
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
	_climate = _line(stack, 18)
	_peer = _line(stack, 19)
	_peer.add_theme_color_override("font_color", Color("e5f0f5"))
	_surface = _line(stack, 16)
	_surface.add_theme_color_override("font_color", MINT)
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


func surface_notice(message: String) -> void:
	_teleport_notice = message
	_notice_until = Time.get_ticks_msec() + 3500


func show_surface(info: Dictionary, flight: bool) -> void:
	if in_space:
		_surface.visible = true
		_surface.text = "Тестовый корпус   ·   %.0f K" % probe_temperature + ("   ·   ПЕРЕГРЕВ" if overheated else "")
		_surface.add_theme_color_override("font_color", Color("ff9772") if overheated else MINT)
		return
	_surface.add_theme_color_override("font_color", MINT)
	_surface.visible = not lunar and not info.is_empty()
	if _surface.visible:
		_surface.text = info.label + ("   ·   F4  Новый сид" if operator and flight else ("   ·   F1  surface" if operator else ""))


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


func show_climate(state: Dictionary) -> void:
	_climate.visible = not state.is_empty()
	if state.is_empty():
		return
	if state.has("flux_w_m2"):
		var name_ru: String = {"space":"Космос", "photosphere":"Фотосфера", "chromosphere":"Хромосфера",
			"transition":"Переходный слой", "corona":"Корона"}[state.layer]
		var temp := "   ·   %.0f K" % state.plasma_k if state.plasma_k > 0. else ""
		_climate.text = "%s%s   ·   %.1f Вт/м²" % [name_ru, temp, state.flux_w_m2]
		_climate.add_theme_color_override("font_color", SAND)
		return
	var sky := "День" if state.sun_elevation_sine > 0.0 else "Ночь"
	var description: String = {"clear":"ясно", "cloudy":"облачно", "rain":"дождь",
		"snow":"снег", "none":"лунный грунт"}[state.weather]
	_climate.text = "%s   ·   %+.1f °C   ·   %s" % [sky, state.temperature_c, description]
	_climate.add_theme_color_override("font_color", Color("abe0ff") if state.temperature_c <= 0.0 else SAND)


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
			speed_text = "1 а.е./с"
		elif selected >= 299792458.:
			speed_text = "%.2f c" % (selected / 299792458.)
		_location.text = "Наблюдатель   ·   %s   ·   Высота %s" % [speed_text, _metres(altitude)]
		_location.text += "   ·   Космос" if in_space else ("   ·   Луна" if lunar else "   ·   Земля")
		if magnification > 1.:
			_location.text += "   ·   ×%d" % int(magnification)
		_peer.text = "Тело в %s   ·   %s   ·   Игрок %s" % [_metres(distance), area, identity.to_upper()]
		if lunar != player_moon:
			_peer.text = "Тело на Луне" if player_moon else "Тело на Земле"
		if Time.get_ticks_msec() < _notice_until:
			_peer.text = _teleport_notice
		_actions.text = "WASD  Полёт    Колесо  Скорость    F2  Перенос    F3  В тело"
		if in_space:
			_actions.text = "WASD  Полёт    Колесо  Скорость    F3  В тело"
		if cruising:
			_actions.text = ("Курс к Солнцу" if sun_route else "Курс на лунную площадку") + "    ·    WASD  Взять управление    F3  В тело"
	elif lunar:
		_actions.text = "ЛКМ  %s    J  Засыпать    K  Уплотнить    F3  Полёт    tp earth  Земля" % ("Кирка" if item == "Кирка" else "Копать")
	elif item.begins_with("Проба "):
		_actions.text = "%s     ЛКМ  Выстрел     Колесо  Шар     F4  Убрать" % item
	elif item.begins_with("Топор"):
		_actions.text = "%s    ЛКМ  Рубить    N  Доски    E  Собрать    U  Стенка 40 л" % item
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
	grid.columns = 4
	grid.add_theme_constant_override("h_separation",16)
	grid.add_theme_constant_override("v_separation",0)
	stack.add_child(grid)
	var paired := OS.has_environment("DWS_M3_PAIR_CLIENT")
	for title in ["Узел","FPS","Шаг/с","Пик, мс"]:
		var heading := _line(grid,17)
		heading.text = title
		if title!="Узел":
			heading.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	for i in (5 if paired else 3):
		var row := []
		for col in 4:
			var label := _line(grid,19)
			if col>0:
				label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
			label.custom_minimum_size.x = [140,45,58,73][col]
			row.append(label)
		_rates.append(row)
	if paired:
		_diagnosis = _line(stack,18)
		for i in 2:
			_links.append(_line(stack,17))
		_gaps = _line(stack,17)
		_ack = _line(stack,17)
		_queue = _line(stack,17)
		_prediction = _line(stack,17)
		_camera_step = _line(stack,17)
	_load_counts = _line(stack,18)
	_load_counts.visible = false
	_physics = _line(stack,18)
	_pieces = _line(stack,18)
	_physics.add_theme_color_override("font_color",Color("e5f0f5"))
	_pieces.add_theme_color_override("font_color",Color("e5f0f5"))
	_draw_meter({})


func _rate(index: int,title: String,data: Dictionary,show_row := true) -> void:
	var row: Array = _rates[index]
	for label in row:
		label.visible = show_row
	row[0].text = title
	row[0].add_theme_color_override("font_color",MINT if index==1 else Color("e5f0f5"))
	for i in 3:
		var value := int(data.get(["fps","steps_hz","peak_ms"][i],-1))
		row[i+1].text = str(value) if value>=0 else "—"
		var low := value>=50 if i==2 else value<45
		var normal := Color("c2d2dd") if i==2 or value<0 else MINT
		row[i+1].add_theme_color_override("font_color",Color("ff9379") if low and value>=0 else normal)


func _ms(value: int) -> String:
	return str(value) if value>=0 else "—"


func _draw_movement(motion: Dictionary,streams: Dictionary,here: String,other: String) -> void:
	var queue: Dictionary = motion.get("queue",{})
	var gap := int(streams.get(here,{}).get("gap_ms",-1))
	var remote := int(streams.get(other,{}).get("gap_ms",-1))
	_gaps.text = "Макс. интервал за 5 с   %s %s  ·  %s %s мс" % [here,_ms(gap),other,_ms(remote)]
	var ack := int(motion.get("ack_ms",-1))
	var wait_ms := int(motion.get("waiting_ms",0))
	var peak := int(motion.get("ack_peak_ms",0))
	_ack.text = "Ввод %s   подтверждение %s мс" % [here,_ms(ack)]
	if wait_ms>maxi(peak,133):
		_ack.text += "  ·  ждём %d мс" % wait_ms
	elif peak>0:
		_ack.text += "  ·  пик %d" % peak
	_queue.text = "Очередь ввода   —" if queue.is_empty() else "Очередь ввода   %d/%d   ·   отказов %d" % [
		queue.pending,queue.capacity,queue.full]
	_prediction.text = "Пауз  %d  ·  ошибка прогноза за 5 с  %.1f см" % [
		motion.get("stops",0),motion.get("correction_cm",0.)]
	var deviation := float(walk.read(Time.get_ticks_msec()).step_error_cm)
	_camera_step.text = "Камера · отклонение шага за 5 с   " + ("%.1f см" % deviation if deviation>=0 else "—")
	var normal := Color("c2d2dd")
	_gaps.add_theme_color_override("font_color",SAND if gap>133 else normal)
	_ack.add_theme_color_override("font_color",SAND if maxi(wait_ms,ack)>133 else normal)
	_queue.add_theme_color_override("font_color",SAND if queue.get("pending",0)>=16 else normal)
	_prediction.add_theme_color_override("font_color",SAND if motion.get("capped",false) else normal)


func _paired(server: Dictionary) -> void:
	var here: String = server.get("region","B")
	var other := "A" if here=="B" else "B"
	var regions := {"A":server.get("outside",{}),"B":server}
	var streams: Dictionary = server.get("links",{})
	var motion: Dictionary = server.get("movement",{})
	_draw_movement(motion,streams,here,other)
	var warning := ""
	if not regions[here].has("steps_hz"):
		warning = "Нет замера M3 "+here
	elif regions[here].steps_hz<45:
		warning = "Замедлено движение на M3 "+here
	elif motion.get("capped",false):
		warning = "Пауза прогноза · ждём M3 "+here
	elif motion.get("queue",{}).get("pending",0)>=16:
		warning = "Растёт очередь ввода M3 "+here
	elif _meter.sample.get("fps",60)<45:
		warning = "Низкий FPS клиента"
	elif streams.get(here,{}).get("age_ms",-1)<0:
		warning = "Ожидание мира "+here
	elif streams.get(here,{}).get("age_ms",-1)>250:
		warning = "Давно нет обновлений от "+here
	elif regions[other].get("steps_hz",60)<45:
		warning = "Замедлен соседний M3 "+other
	for i in 2:
		var role: String = [here,other][i]
		var data: Dictionary = regions[role]
		_rate(i+1,("Ваш M3 " if i==0 else "Сосед M3 ")+role,data)
		var link: Dictionary = streams.get(role,{})
		var age := int(link.get("age_ms",-1))
		var rtt := int(link.get("rtt_ms",-1))
		_links[i].text = "Мир %s   %d/с   ·   %s мс назад   ·   RTT %s мс" % [
			role,link.get("hz",0),str(age) if age>=0 else "—",str(rtt) if rtt>=0 else "—"]
		_links[i].add_theme_color_override("font_color",SAND if age>250 else Color("c2d2dd"))
		var solver: Dictionary = data.get("items",{}).get("solver",{})
		_rate(i+3,"Физика "+role,solver)
		if warning.is_empty() and solver.get("steps_hz",0)<45:
			warning = ("Нет замера физики " if solver.is_empty() else "Замедлена физика ")+role
	_diagnosis.text = warning if not warning.is_empty() else "Движение M3 "+here+" в норме"
	_diagnosis.add_theme_color_override("font_color",MINT if warning.is_empty() else SAND)


func _client_sample() -> Dictionary:
	var sample: Dictionary = _meter.sample.duplicate()
	sample["camera"] = walk.read(Time.get_ticks_msec())
	sample["cube_instances"] = cube_view.multimesh.visible_instance_count if is_instance_valid(cube_view) else 0
	return sample


func _draw_meter(server: Dictionary) -> void:
	_rate(0,"Клиент",_meter.sample)
	if _links.is_empty():
		_rate(1,"Общий M3",server)
		_rate(2,"Здания B",{"fps":server.get("building_fps",-1),"peak_ms":server.get("building_peak_ms",-1)})
	else:
		_paired(server)
	var blocks: Dictionary = server.get("loose",{})
	var a := int(blocks.get("A",{}).get("count",0))
	var b := int(blocks.get("B",{}).get("count",0))
	var drawn := int(_client_sample().cube_instances)
	var shown := int(blocks.get("A",{}).get("shown",a))+int(blocks.get("B",{}).get("shown",b))
	_load_counts.visible = a+b > 0 or drawn>0
	_load_counts.text = "Блоки A %d  B %d   Клиент %d/%d" % [a,b,drawn,shown]
	if not server.has("active_bodies"):
		_physics.text = "Нет данных B" if not _links.is_empty() else "Нет данных сервера"
		_pieces.text = "Обломки   —"
	else:
		_physics.text = "Активных физ. тел    %d" % int(server.active_bodies)
		_pieces.text = "Обломки    %d движ.   ·   %d в покое" % [server.moving,server.parked]
	if not _links.is_empty():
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
		var server: Dictionary = client.earth_performance()
		_draw_meter(server)
		if not _links.is_empty() and Time.get_ticks_msec()>=_next_log:
			_next_log = Time.get_ticks_msec()+2000
			print("[earth-fps] ",JSON.stringify({"client":_client_sample(),"region":server.get("region"),
				"cubes":server.get("loose",{}),"pending_batches":server.get("pending_batches",0),
				"movement":server.get("movement"),"links":server.get("links"),"B":server.get("steps_hz"),
				"physics_B":server.get("items",{}).get("solver",{}).get("steps_hz"),
				"physics_A":server.get("outside",{}).get("items",{}).get("solver",{}).get("steps_hz"),
				"A":server.get("outside",{}).get("steps_hz")}))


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
	var data := {"enabled":_meter_panel.visible,"client":_client_sample(),"server":server}
	var message := "Показатели включены" if _meter_panel.visible else "Показатели скрыты"
	return {"success":true,"details":data,"output":message if mode!="status" else JSON.stringify(data)}


func set_driver(driving: bool, nearby: bool) -> void:
	if driving:
		_actions.text = "W / S  Ход      A / D  Руль      Пробел  Тормоз      C  Камера      E  Выйти"
		_reticle.visible = false
	elif nearby:
		_actions.text = _actions.text.replace("E  Подобрать", "E  Багги")
