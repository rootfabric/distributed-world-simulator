extends PanelContainer
const Geo = preload("res://scripts/research/surface_cave/geology_field.gd")
const LABELS := ["Высота", "Отвесность", "Размер блока", "Трещины", "Угол пластов",
	"Разрушение", "Эрозия", "Осыпь", "Грунт"]
const ACCENT := Color("a8f1ce")
const INK := Color("102029")
var modes := []
var locations := []
var sliders := []
var readouts := []
var apply: Button
var compare: Button
var detach: Button
var footer: Label
var config: Array
var box := VBoxContainer.new()
var buttons := []


func _style(color: Color, padding: int) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = color
	style.set_corner_radius_all(6)
	style.set_content_margin_all(padding)
	return style


func _label(parent: Control, title: String, color := Color.WHITE, px := 14) -> Label:
	var label := Label.new()
	label.text = title
	label.add_theme_font_size_override("font_size", px)
	label.add_theme_color_override("font_color", color)
	parent.add_child(label)
	return label


func _row() -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	box.add_child(row)
	return row


func _button(parent: Control, title: String, callback: Callable) -> Button:
	var button := Button.new()
	button.text = title
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.focus_mode = Control.FOCUS_NONE
	button.custom_minimum_size.y = 30
	button.add_theme_font_size_override("font_size", 14)
	button.add_theme_stylebox_override("normal", _style(Color("2c414b"), 4))
	button.add_theme_stylebox_override("hover", _style(Color("446471"), 4))
	button.add_theme_stylebox_override("pressed", _style(ACCENT, 4))
	button.add_theme_color_override("font_pressed_color", INK)
	button.add_theme_color_override("font_hover_pressed_color", INK)
	button.pressed.connect(callback)
	parent.add_child(button)
	buttons.append(button)
	return button


func setup(lab) -> void:
	add_theme_stylebox_override("panel", _style(Color(0.032, 0.074, 0.092, 0.965), 16))
	add_child(box)
	box.add_theme_constant_override("separation", 6)
	var header := _row()
	_label(header, "Геология", Color.WHITE, 21).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_label(header, "M   свернуть", ACCENT)
	var sites := _row()
	for i in Geo.SITES.size():
		var btn := _button(sites, Geo.ZONES[i], lab.change_site.bind(i))
		locations.append(btn)
	_label(box, "ПОРОДА  /  1–6", ACCENT, 12)
	var grid := GridContainer.new()
	grid.columns = 2
	box.add_child(grid)
	for i in Geo.NAMES.size():
		modes.append(_button(grid, "%d   %s" % [i+1, Geo.NAMES[i]], lab.change_mode.bind(i)))
	_label(box, "ПАРАМЕТРЫ УЧАСТКА", ACCENT, 12)
	for i in LABELS.size():
		var row := _row()
		_label(row, LABELS[i]).custom_minimum_size.x = 108
		var slider := HSlider.new()
		slider.focus_mode = Control.FOCUS_NONE
		slider.min_value = Geo.RANGES[i][0]
		slider.max_value = Geo.RANGES[i][1]
		slider.step = 1
		slider.custom_minimum_size = Vector2(108, 20)
		slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		slider.scrollable = false
		row.add_child(slider)
		sliders.append(slider)
		var value := _label(row, "", ACCENT)
		value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		value.custom_minimum_size.x = 62
		readouts.append(value)
		slider.value_changed.connect(_changed.bind(i))
	var actions := _row()
	_button(actions, "По умолчанию", reset)
	apply = _button(actions, "Применить", lab.apply_settings)
	apply.add_theme_stylebox_override("normal", _style(ACCENT, 4))
	apply.add_theme_color_override("font_color", INK)
	var tools := _row()
	compare = _button(tools, "H   Исходный", lab.toggle_base)
	detach = _button(tools, "B   Обвал", lab.trigger_fall)
	footer = _label(box, "", ACCENT, 13)
	footer.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_resize()
	get_viewport().size_changed.connect(_resize)


func _resize() -> void:
	var area := get_viewport_rect().size
	size = get_combined_minimum_size()
	size.x = maxf(342.0, size.x)
	var ratio := minf(1.0, minf((area.y - 36.0) / size.y, area.x * 0.36 / size.x))
	scale = Vector2.ONE * ratio
	position = Vector2(area.x - size.x * ratio - 18, (area.y - size.y * ratio) / 2)


func sync(field: Geo) -> void:
	for i in modes.size():
		_select(modes[i], i == field.mode)
	for i in locations.size():
		_select(locations[i], Geo.SITES[i] == field.location)
	config = field.settings.duplicate()
	_set_values(config)


func set_loading(loading: bool) -> void:
	for button in buttons:
		button.disabled = loading
	for slider in sliders:
		slider.editable = not loading


func _select(button: Button, selected: bool) -> void:
	button.add_theme_stylebox_override("normal", _style(Color("396856") if selected else Color("263b44"), 4))
	button.add_theme_color_override("font_color", ACCENT if selected else Color("e3eaef"))


func reset() -> void:
	_set_values(Geo.DEFAULTS)


func _set_values(values: Array) -> void:
	for i in sliders.size():
		sliders[i].set_value_no_signal(values[i])
		_changed(values[i], i)


func _changed(v: float, i: int) -> void:
	var text := "%d %%" % roundi(v)
	match i:
		Geo.HEIGHT, Geo.SIZE: text = "%.1f м" % (v * 0.1)
		Geo.DIP: text = "%d°" % roundi(v)
		Geo.SOIL: text = "%d см" % roundi(v)
	readouts[i].text = text
	apply.disabled = values() == config


func values() -> Array:
	return sliders.map(func(s): return roundi(s.value))
