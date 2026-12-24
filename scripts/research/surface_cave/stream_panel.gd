extends PanelContainer
const Grid = preload("res://scripts/research/surface_cave/stream_grid.gd")
var lat := LineEdit.new()
var lon := LineEdit.new()
var readout := Label.new()
var message := Label.new()
var stage := Label.new()
var bench := Label.new()
var rock_button: Button
var water_button: Button
var seed_text := LineEdit.new()
var site := Label.new()


func _button(row: HBoxContainer, title: String, callback: Callable) -> Button:
	var b := Button.new()
	b.text = title
	b.pressed.connect(callback)
	b.focus_mode = Control.FOCUS_NONE
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(b)
	return b


func setup(lab) -> void:
	var style := StyleBoxFlat.new()
	style.bg_color = Color("101e28ed")
	style.set_corner_radius_all(10)
	style.set_content_margin_all(15)
	add_theme_stylebox_override("panel",style)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation",8)
	add_child(box)
	stage.add_theme_color_override("font_color",Color("9bf1d3"))
	stage.add_theme_font_size_override("font_size",20)
	box.add_child(stage)
	box.add_child(readout)
	var fields := HBoxContainer.new()
	box.add_child(fields)
	for field in [lat,lon]:
		fields.add_child(field)
		field.custom_minimum_size.x = 107
		field.max_length = 14
		field.text_submitted.connect(func(_s):lab.go())
	lat.placeholder_text = "Широта"
	lon.placeholder_text = "Долгота"
	_button(fields,"К точке",lab.go)
	var buttons := HBoxContainer.new()
	box.add_child(buttons)
	_button(buttons,"O   Орбита",lab.orbit)
	_button(buttons,"P   Подлёт",lab.descend)
	_button(buttons,"F   Обзор",lab.survey)
	box.add_child(site)
	site.add_theme_color_override("font_color",Color("9bf1d3"))
	var options := HBoxContainer.new()
	box.add_child(options)
	rock_button = _button(options,"",lab.toggle_rocks)
	water_button = _button(options,"",lab.toggle_erosion)
	var seeds := HBoxContainer.new()
	box.add_child(seeds)
	_button(seeds," − ",lab.change_seed.bind(-1))
	seed_text.max_length = 10
	seed_text.custom_minimum_size.x = 104
	seed_text.tooltip_text = "Сид деталей от 0 до 2147483647"
	seed_text.text_submitted.connect(func(_s):_set_seed(lab))
	seeds.add_child(seed_text)
	_button(seeds," + ",lab.change_seed.bind(1))
	_button(seeds,"Сид",_set_seed.bind(lab))
	box.add_child(message)
	message.add_theme_color_override("font_color",Color("a6e0cf"))
	var help := Label.new()
	help.text = "ЛКМ   выбрать точку    ПКМ   обзор\nWASD   полёт    Колесо   высота\n1–5   места    B   замер    M   панель"
	help.add_theme_color_override("font_color",Color("b7cbd1"))
	box.add_child(help)
	box.add_child(bench)
	position = Vector2(22,22)
	coordinates(lab.up)


func coordinates(up: Vector3) -> void:
	var coords := Grid.coordinates(up)
	lat.text = "%.6f"%coords.x
	lon.text = "%.6f"%coords.y


func _set_seed(lab) -> void:
	var text := seed_text.text
	if not text.is_valid_int() or int(text)<0 or int(text)>2147483647:
		lab.note = "Сид от 0 до 2147483647"
		return
	seed_text.release_focus()
	lab.configure(lab.rocks,lab.erosion,int(text))


func editing() -> bool:
	return lat.has_focus() or lon.has_focus() or seed_text.has_focus()


func update(lab) -> void:
	rock_button.text = "G  Новые скалы" if lab.rocks else "G  Старые скалы"
	water_button.text = "H  Сток вкл." if lab.erosion else "H  Сток выкл."
	if not seed_text.has_focus(): seed_text.text = str(lab.local_seed)
	site.text = lab.landscape+"    ·    5  Влажные сопки"
	var t = lab.terrain
	var height: float = lab.altitude
	var unit := "%.1f км"%(height/1000) if height>=1000 else "%d м"%height
	stage.text = "Earth     /     "+unit
	var geo := Grid.coordinates(lab.up)
	readout.text = "φ %+.5f°     λ %+.5f°\nLOD %d     %d участков     %d FPS" % [
		geo.x,geo.y,t.depth,t.shown,Engine.get_frames_per_second()]
	message.text = "%s    ·    %d глыб"%["Вода" if lab.water else "Воксели  %d"%t.detailed,t.active]
	if not t.ready_world: message.text = "Строим сферу Earth…"
	if lab.previous: message.text = "Обновляем рельеф…"
	if t.failed: message.text = "Ошибка загрузки участка"
	bench.text = lab.note
	bench.visible = not lab.note.is_empty()
