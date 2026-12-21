extends Node3D
const Target = preload("rock_target.gd")
const Schedule = preload("mono_schedule.gd")
const Land = preload("rock_land.gd")
const TITLES := ["Молоток","Кирка","Кувалда"]
const GOLD := Color("ffbf62")
const MINT := Color("89dfcc")
const DIM := Color("c6d1d4")
var target := Target.new()
var schedule := Schedule.new()
var camera := Camera3D.new()
var yaw := 0.47
var pitch := 0.30
var distance := 4.48
var look := Vector3(0,0.49,0)
var ui := CanvasLayer.new()
var buttons := []
var tool := 1
var scan := false
var state: Label
var summary: Label
var removed: Label
var pieces: Label
var note: Label
var scan_button: Button
var auto := false
var next := 0.0
var stage := 0
var status := ""
var player := AudioStreamPlayer.new()
var sounds := []


func _ready() -> void:
	get_window().title = "FABRIC    /    Каменоломня"
	add_child(camera)
	camera.fov = 34
	camera.near = 0.035
	camera.far = 100
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_horizon_color = Color("ffe8c8")
	sky_mat.sky_top_color = Color("648fb1")
	sky_mat.sky_curve = 0.27
	sky.sky_material = sky_mat
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("d0def9")
	env.ambient_light_energy = 0.56
	env.fog_enabled = true
	env.fog_density = 0.041
	env.fog_light_color = Color("9bb6c6")
	env.fog_sky_affect = 0.18
	camera.environment = env
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-43,-51,0)
	sun.light_color = Color("ffe3bf")
	sun.light_energy = 1.07
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 16
	add_child(sun)
	add_child(Land.new())
	add_child(target)
	add_child(player)
	for i in 3:
		sounds.append(_sound(i))
	add_child(ui)
	_hud()
	_orbit()
	_select(1)
	auto = "--demo" in OS.get_cmdline_user_args()
	next = 1.3


func _sound(i: int) -> AudioStreamWAV:
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = 22050
	var bytes := PackedByteArray()
	bytes.resize(16000)
	var rng := RandomNumberGenerator.new()
	rng.seed = 170+i
	for j in 8000:
		var t := j/22050.0
		var tone := sin(TAU*(340-i*95)*t)*exp(-33*t)
		var ring := sin(TAU*(2200-i*340)*t)*exp(-23*t)
		var grit := rng.randf_range(-1,1)*exp(-17*t)
		bytes.encode_s16(j*2,roundi(6700*(tone+0.38*ring+grit)))
	stream.data = bytes
	return stream


func _box(x: float,y: float,w: float,h: float) -> void:
	var panel := Panel.new()
	panel.position = Vector2(x,y)
	panel.size = Vector2(w,h)
	var style := StyleBoxFlat.new()
	style.bg_color = Color("121c24ed")
	style.set_corner_radius_all(12)
	panel.add_theme_stylebox_override("panel",style)
	ui.add_child(panel)


func _label(x: float,y: float,text: String,size: int,color: Color) -> Label:
	var item := Label.new()
	item.position = Vector2(x,y)
	item.text = text
	item.add_theme_font_size_override("font_size",size)
	item.add_theme_color_override("font_color",color)
	ui.add_child(item)
	return item


func _button(x: float,y: float,w: float,title: String,action: Callable) -> Button:
	var b := Button.new()
	b.position = Vector2(x,y)
	b.size = Vector2(w,51)
	b.text = title
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_size_override("font_size",19)
	for key in ["normal","hover","pressed"]:
		var style := StyleBoxFlat.new()
		style.bg_color = Color("293641") if key=="normal" else Color("45545c")
		style.set_corner_radius_all(7)
		b.add_theme_stylebox_override(key,style)
	b.pressed.connect(action)
	ui.add_child(b)
	return b


func _hud() -> void:
	_box(28,24,412,98)
	_label(51,40,"FABRIC     /     КАМЕНОЛОМНЯ",16,MINT)
	_label(49,65,"Гранит",30,Color.WHITE)
	state = _label(195,76,"",17,DIM)
	_box(1084,24,488,98)
	_label(1107,40,"МАССА ВАЛУНА           ОТКОЛОТО          ЧАСТЕЙ",16,DIM)
	summary = _label(1107,70,"",23,Color.WHITE)
	removed = _label(1283,70,"",23,GOLD)
	pieces = _label(1412,70,"",23,Color.WHITE)
	_box(28,755,1544,117)
	for i in 3:
		buttons.append(_button(45+i*194,771,181,"%d   %s"%[i+1,TITLES[i]],_select.bind(i)))
	scan_button = _button(1128,771,226,"",_toggle)
	_button(1368,771,187,"R   Сбросить",_reset)
	note = _label(658,781,"",20,GOLD)
	_label(49,834,"ЛКМ    удар по камню          Пробел    удар в центр          ПКМ    вращение          Колесо    масштаб",17,DIM)
	_label(1320,834,"D    демонстрация",17,MINT)


func _select(i: int) -> void:
	auto = false
	tool = i
	for j in 3:
		var b: Button = buttons[j]
		var style: StyleBoxFlat = b.get_theme_stylebox("normal")
		style.bg_color = GOLD if i==j else Color("293641")
		b.add_theme_color_override("font_color",Color("14212a") if i==j else Color.WHITE)
	note.text = "Выберите точку на поверхности"
	_refresh()


func _toggle() -> void:
	scan = not scan
	_refresh()


func _refresh() -> void:
	var r := target.rock
	var count := target.chips.active.size()
	state.text = "В движении   %d"%count if count else "Покой    /    Удары   %d"%r.hits
	summary.text = ("%.1f кг"%(r.volume*r.RHO)).replace(".",",")
	removed.text = ("%.1f кг"%((r.original-r.volume)*r.RHO)).replace(".",",")
	pieces.text = str(target.chips.parked.size()+count)
	scan_button.text = "F   "+("Скрыть границы" if scan else "Границы скола")
	if target.view.mesh:
		target.view.mesh.surface_get_material(0).set_shader_parameter("scan",scan)
	status = JSON.stringify({"tool":tool,"hits":r.hits,"scan":scan,"busy":target.busy(),
		"parts":r.broken.size(),"kg":r.volume*r.RHO,"static":target.chips.parked.size(),
		"visits":schedule.visits,"auto":auto,"stage":stage,"yaw":yaw,"pitch":pitch})


func _orbit() -> void:
	camera.position = look+distance*Vector3(sin(yaw)*cos(pitch),sin(pitch),cos(yaw)*cos(pitch))
	camera.look_at(look)


func _reset() -> void:
	auto = false
	schedule.active.clear()
	target.reset()
	yaw = 0.47
	pitch = 0.30
	distance = 4.48
	scan = false
	stage = 0
	_orbit()
	_select(1)


func _dust(hit: Dictionary) -> void:
	var dust := CPUParticles3D.new()
	dust.amount = 36 if target.last_count else 12
	dust.lifetime = 0.43
	dust.explosiveness = 1.0
	dust.one_shot = true
	dust.position = hit.point
	dust.direction = hit.normal+Vector3.UP*0.48
	dust.spread = 54
	dust.gravity = Vector3.DOWN*6.0
	dust.initial_velocity_min = 0.48
	dust.initial_velocity_max = 1.7
	dust.scale_amount_min = 0.003
	dust.scale_amount_max = 0.024
	dust.mesh = BoxMesh.new()
	dust.mesh.size = Vector3.ONE
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color("c5ab90")
	dust.material_override = mat
	dust.finished.connect(dust.queue_free)
	add_child(dust)
	dust.emitting = true


func _strike(screen: Vector2) -> void:
	var hit := target.hit(camera.position,camera.project_ray_normal(screen),tool)
	if not hit:
		note.text = "Наведите на оставшийся камень"
		return
	player.stream = sounds[tool]
	player.play()
	_dust(hit)
	if target.last_count:
		note.text = ("Скол    %.1f кг      •      Фрагментов   %d"%[target.last_kg,target.last_count]).replace(".",",")
	else:
		note.text = "Трещина    %.0f%%     •     Ударьте ещё раз"%(100*hit.progress)
	schedule.wake(target)
	_refresh()


func _physics_process(dt: float) -> void:
	if schedule.active:
		var previous := target.chips.active.size()
		schedule.step(dt)
		if previous!=target.chips.active.size():
			_refresh()
	if auto:
		next -= dt
		if next<=0:
			if stage<5:
				_select([0,1,2,2,2][stage])
				auto = true
				var shift: Vector2 = [Vector2.ZERO,Vector2.ZERO,Vector2(115,-46),Vector2(-118,-20),Vector2(42,-90)][stage]
				stage += 1
				_strike(Vector2(800,450)+shift)
				next = 1.15
			else:
				auto = false
				_refresh()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and event.button_mask&MOUSE_BUTTON_MASK_RIGHT:
		auto = false
		yaw -= event.relative.x*0.008
		pitch = clampf(pitch+event.relative.y*0.007,0.04,1.49)
		_orbit()
		_refresh()
	if event is InputEventMouseButton and event.pressed:
		auto = false
		match event.button_index:
			MOUSE_BUTTON_LEFT: _strike(event.position)
			MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN:
				distance = clampf(distance*(0.90 if event.button_index==MOUSE_BUTTON_WHEEL_UP else 1.11),1.95,6.0)
				_orbit()
	if event is InputEventKey and event.pressed and not event.echo:
		auto = false
		match event.keycode:
			KEY_1,KEY_2,KEY_3: _select(event.keycode-KEY_1)
			KEY_SPACE: _strike(Vector2(800,450))
			KEY_R: _reset()
			KEY_F: _toggle()
			KEY_D:
				_reset()
				auto = true
				next = 0.55
				_refresh()
