extends "res://scripts/research/surface_cave/geology_panel.gd"
const Region = preload("res://scripts/research/surface_cave/regional_field.gd")
const STAGES := ["Рельеф","Порода","Прочность","Разломы","Сток","Массивы","Эрозия","Обвал","Итог"]
const HINTS := ["Высота • горизонтали в метрах","От грунта к породе • охра",
	"Слабая • рыжий   /   прочная • бирюза","Оранжевый • зоны разломов",
	"Голубой • накопленный сток","Объёмная порода до эрозии",
	"Промоины и подмытые края","B   повторить    F   к месту скола","Скалы, глыбы и старые осыпи"]
const PARAMS := ["Горизонтали","Масштаб пород","Прочность","Разломы","Осадки","Высота скал","Эрозия","Ослабление","Осыпь","Наклон пластов"]
var number: LineEdit
var lod_info: Label
var hint: Label
var current_seed: int
var sun_mode_button: Button
var pause_button: Button
var light_row2: HBoxContainer
var light_info: Label


func setup(lab) -> void:
	add_theme_stylebox_override("panel",_style(Color("101f26f5"),16))
	add_child(box)
	box.add_theme_constant_override("separation",6)
	var header := _row()
	_label(header,"Earth   /   384 × 384 м",Color.WHITE,20).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_label(header,"M   скрыть",ACCENT)
	_label(box,"55,133° ю. ш.    61,225° в. д.    Δ 91 м",ACCENT,14)
	var grid := GridContainer.new()
	grid.columns = 3
	box.add_child(grid)
	for i in STAGES.size():
		modes.append(_button(grid,"%d  %s" % [i+1,STAGES[i]],lab.select.bind(i+1)))
	hint = _label(box,"",ACCENT,14)
	var row := _row()
	_label(row,"Сид")
	number = LineEdit.new()
	number.max_length = 10
	number.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	number.text_changed.connect(func(_s): dirty())
	number.text_submitted.connect(func(_s): number.release_focus(); lab.apply_settings())
	row.add_child(number)
	_button(row,"Сброс",reset)
	apply = _button(row,"Применить",lab.apply_settings)
	for i in PARAMS.size():
		row = _row()
		_label(row,PARAMS[i]).custom_minimum_size.x = 128
		var slider := HSlider.new()
		slider.focus_mode = Control.FOCUS_NONE
		slider.min_value = Region.RANGES[i][0]
		slider.max_value = Region.RANGES[i][1]
		slider.step = 1
		slider.custom_minimum_size = Vector2(112,22)
		slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		slider.scrollable = false
		row.add_child(slider)
		sliders.append(slider)
		var value := _label(row,"",ACCENT)
		value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		value.custom_minimum_size.x = 56
		readouts.append(value)
		slider.value_changed.connect(_changed.bind(i))
	var views := _row()
	_button(views,"C   Обзор",lab.camera_view.bind(0))
	_button(views,"T   Сверху",lab.camera_view.bind(1))
	_button(views,"F   К сколу",lab.focus_fall)
	var flight := _row()
	_button(flight,"O   Орбита",lab.orbit)
	_button(flight,"P   Подлёт",lab.descend)
	_label(box,"СОЛНЦЕ И ОСВЕЩЕНИЕ",ACCENT,12)
	var light_row := _row()
	sun_mode_button = _button(light_row,"K  Живое",lab.toggle_sun_mode)
	pause_button = _button(light_row,"Space  Пауза",lab.toggle_pause)
	_button(light_row,"N  Время",lab.cycle_sun_preset)
	light_row2 = _row()
	var slower_b := _button(light_row2,"−",lab.scale_time_slower)
	slower_b.tooltip_text = "Медленнее ход времени (-)"
	slower_b.custom_minimum_size.x = 34
	var faster_b := _button(light_row2,"+",lab.scale_time_faster)
	faster_b.tooltip_text = "Быстрее ход времени (+)"
	faster_b.custom_minimum_size.x = 34
	_button(light_row2,"U  Обл.",lab.cycle_cloud_amount).tooltip_text = "Облачность неба (U)"
	_button(light_row2,"J  Фаза",lab.cycle_moon_phase).tooltip_text = "Следующая фаза Луны (J)"
	light_info = _label(box,"",ACCENT,12)
	lod_info = _label(box,"",ACCENT,14)
	_label(box,"ПКМ  поворот    WASD  полёт    Q / E  высота",Color("acc0c6"),14)
	footer = _label(box,"",ACCENT,14)
	footer.custom_minimum_size.y = 40
	set_recipe(Region.DEFAULT_SEED,Region.DEFAULTS)
	_resize()
	get_viewport().size_changed.connect(_resize)


func update_lighting_display(state: Dictionary, preset_label: String) -> void:
	if sun_mode_button == null or light_info == null:
		return
	var dynamic_mode: bool = bool(state.get("dynamic_sun", false))
	sun_mode_button.text = "K  Живое" if dynamic_mode else "K  Фикс.A/B"
	_select(sun_mode_button, dynamic_mode)
	var paused_mode: bool = bool(state.get("paused", false))
	if pause_button != null:
		pause_button.text = "Space  Старт" if paused_mode else "Space  Пауза"
		_select(pause_button, paused_mode)
	if not dynamic_mode:
		light_info.text = "Фиксированный свет (исходный A/B)"
		return
	var sun_alt: float = float(state.get("sun_elevation_deg", 0.0))
	var moon_pct: float = float(state.get("moon_lit_fraction", 0.0)) * 100.0
	var scale_value: float = float(state.get("time_scale", 1.0))
	var scale_text: String = ("%d" % roundi(scale_value)) if scale_value >= 10.0 else ("%.1f" % scale_value)
	light_info.text = "%s  ·  солнце %+.0f°  ·  ×%s\nЛуна %d%%%s · обл. %d%%" % [
		preset_label,
		sun_alt,
		scale_text,
		roundi(moon_pct),
		" ↑" if bool(state.get("moon_above_horizon", false)) else " ↓",
		roundi(float(state.get("cloud_amount", 0.0)) * 100.0),
	]
	light_info.custom_minimum_size.y = 30
	_resize()


func set_recipe(s: int, params: Array) -> void:
	current_seed = s
	number.text = str(s)
	config = params.duplicate()
	_set_values(params)


func show_stage(stage: int) -> void:
	for i in modes.size():
		_select(modes[i],stage==i+1)
	hint.text = HINTS[stage-1]


func reset() -> void:
	_set_values(Region.DEFAULTS)


func _changed(value: float, i: int) -> void:
	var unit := " %"
	if i in [Region.SPACING,Region.SCALE,Region.RISE]:
		unit = " м"
	if i==Region.DIP:
		unit = "°"
	readouts[i].text = str(roundi(value))+unit
	dirty()


func dirty() -> void:
	var ok := number.text.is_valid_int()
	ok = ok and int(number.text)>=0 and int(number.text)<=2147483647
	number.modulate = Color.WHITE if ok else Color("ff906d")
	apply.disabled = not ok or (values()==config and int(number.text)==current_seed)


func set_loading(loading: bool) -> void:
	super.set_loading(loading)
	number.editable = not loading
	if not loading:
		dirty()
