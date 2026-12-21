extends Node3D
const Flex = preload("crash_flex.gd")
const Rig = preload("crash_rig.gd")
const HullArt = preload("crash_skin.gd")
const Schedule = preload("mono_schedule.gd")
const MINT := Color("76f5d1")
const GOLD := Color("ffc36c")
const LIGHT := Color("e2eaf1")
const DIM := Color("9aafc0")
var cam := Camera3D.new()
var hud := CanvasLayer.new()
var skin := HullArt.new()
var schedule := Schedule.new()
var rig: Rig
var kind := 2
var mode := 2
var level := 2
var barrier := true
var knobs := []
var readings := []
var switches := {}
var wall_button: Button
var launch_button: Button
var caption: Label
var numbers: Label
var log_line: Label
var plan: Label
var guide: Node3D
var requested := false
var status := ""
var yaw := -0.59
var pitch := 0.52
var zoom := 1.0
var focus := Vector3.ZERO
var width := 1.0
var demo := 0
var peak_us := 0
var flexible := true
var materials := true
var tyre_mode := Flex.MaterialSpec.Tyre.STANDARD
var material_button: Button
var tyre_button: Button
var readings_panel: Label
var heat := false
var map_button: Button
var version_button: Button
var legend: Label
var marked := 0
var stop_on_hit := false
var stop_button: Button


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	get_window().title = "FABRIC    /    Испытания корпусов"
	add_child(cam)
	cam.fov = 38
	get_viewport().msaa_3d = Viewport.MSAA_4X
	cam.far = 1800
	cam.environment = Environment.new()
	cam.environment.background_mode = Environment.BG_COLOR
	cam.environment.background_color = Color("536e87")
	cam.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	cam.environment.ambient_light_color = Color("d4e3fc")
	cam.environment.ambient_light_energy = 0.74
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-51,-47,0)
	sun.light_energy = 0.96
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 75
	add_child(sun)
	_apron()
	add_child(hud)
	_ui()
	_preset()
	if "--demo" in OS.get_cmdline_user_args():
		demo = 100


func _apron() -> void:
	var apron := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(2000,2000)
	var shader := Shader.new()
	shader.code = """
shader_type spatial;
varying vec2 pos;
void vertex(){pos=VERTEX.xz;}
void fragment(){
	vec2 delta=abs(fract(pos/2.0+0.5)-0.5)/max(fwidth(pos/2.0),vec2(0.001));
	float grid=1.0-smoothstep(0.0,1.1,min(delta.x,delta.y));
	float stripe=step(abs(abs(pos.y)-5.0),0.045)*step(fract(pos.x/2.0),0.55);
	float ring=step(abs(length(pos)-4.45),0.032);
	float fade=1.0-smoothstep(16.0,75.0,length(pos));
	ALBEDO=mix(vec3(0.14,0.20,0.26),vec3(0.07,0.105,0.14)+grid*0.055,fade);
	ALBEDO=mix(ALBEDO,vec3(0.90,0.56,0.16),max(stripe,ring)*fade);
}"""
	var mat := ShaderMaterial.new()
	mat.shader = shader
	plane.material = mat
	apron.mesh = plane
	add_child(apron)


func _panel(x: float,y: float,w: float,h: float) -> void:
	var p := ColorRect.new()
	p.position = Vector2(x,y)
	p.size = Vector2(w,h)
	p.color = Color("0d1b29f5")
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud.add_child(p)


func _label(x: float,y: float,txt: String,size := 20,tint := LIGHT) -> Label:
	var l := Label.new()
	l.position = Vector2(x,y)
	l.text = txt
	l.add_theme_color_override("font_color",tint)
	l.add_theme_font_size_override("font_size",size)
	hud.add_child(l)
	return l


func _button(rect: Rect2,txt: String,fn: Callable) -> Button:
	var button := Button.new()
	button.position = rect.position
	button.size = rect.size
	button.text = txt
	button.focus_mode = Control.FOCUS_NONE
	button.add_theme_font_size_override("font_size",18)
	for state in ["normal","hover","pressed"]:
		var bg := StyleBoxFlat.new()
		bg.bg_color = Color("20364b" if state=="normal" else "2e5666")
		bg.set_corner_radius_all(6)
		button.add_theme_stylebox_override(state,bg)
	button.pressed.connect(fn)
	hud.add_child(button)
	return button


func _row(group: int,y: int,titles: Array) -> void:
	switches[group] = []
	for i in 3:
		switches[group].append(_button(Rect2(1127+i*145,y,138,49),titles[i],_change.bind(group,i)))


func _ui() -> void:
	_panel(22,22,1055,72)
	_label(42,44,"FABRIC",19,MINT)
	material_button = _button(Rect2(143,34,240,48),"",_material)
	tyre_button = _button(Rect2(396,34,230,48),"",_tyre)
	_panel(22,99,1055,43)
	readings_panel = _label(43,107,"",18,MINT)
	caption = _label(641,41,"",23)
	_panel(1103,22,474,856)
	_label(1127,44,"01     КОРПУС",17,DIM)
	_row(0,78,["Тележка","Машина","Турболёт"])
	_label(1127,149,"02     СЦЕНАРИЙ",17,DIM)
	_row(1,182,["Падение","Боком","Под углом"])
	_row(2,241,["Мягко","Средне","Жёстко"])
	_label(1127,314,"03     БРОСОК    /    импульс за 0,2 с",17,DIM)
	var titles := ["Высота","Сила X","Сила Y","Сила Z","Крен","Рыскание","Тангаж"]
	for i in 7:
		var y := 352+i*47
		_label(1127,y,titles[i],17)
		var slider := HSlider.new()
		slider.position = Vector2(1224,y+2)
		slider.size = Vector2(200,26)
		slider.focus_mode = Control.FOCUS_NONE
		slider.min_value = 0.05 if i==0 else -180.0
		slider.max_value = 60.0 if i==0 else 180.0
		slider.step = 0.05 if i==0 else 1.0
		slider.value_changed.connect(_tune)
		knobs.append(slider)
		hud.add_child(slider)
		readings.append(_label(1437,y,"",16,MINT))
	plan = _label(1127,688,"",18,GOLD)
	wall_button = _button(Rect2(1127,733,256,46),"",_toggle)
	_button(Rect2(1394,733,161,46),"R    Сброс",_preset)
	launch_button = _button(Rect2(1127,791,428,65),"ПРОБЕЛ     /     БРОСИТЬ",_launch)
	launch_button.add_theme_color_override("font_color",MINT)
	launch_button.add_theme_font_size_override("font_size",22)
	stop_button = _button(Rect2(22,676,310,46),"F    Стоп при ударе   /   выкл",_stop_mode)
	legend = _label(46,149,"Синий   →   бирюзовый   →   жёлтый   →   красный      /      рост смещения",17,MINT)
	legend.add_theme_color_override("font_shadow_color",Color.BLACK)
	map_button = _button(Rect2(344,676,302,46),"",_map)
	version_button = _button(Rect2(658,676,419,46),"",_version)
	_panel(22,735,1055,143)
	numbers = _label(44,750,"",23,MINT)
	log_line = _label(44,794,"",19,GOLD)
	_label(44,837,"1–3   корпус      Q / W / E   сценарий      ПКМ   обзор      Колесо   масштаб      P   пауза",18,DIM)


func _material() -> void:
	if not flexible:
		return
	materials = not materials
	_reset(false)


func _tyre() -> void:
	if not flexible or not materials or kind==2:
		return
	tyre_mode = (tyre_mode+1)%Flex.MaterialSpec.TYRE_NAMES.size()
	_reset(false)


func _version() -> void:
	flexible = not flexible
	_reset(false)


func _map() -> void:
	if not flexible:
		return
	heat = not heat
	var d := rig as Flex
	d.heat = heat
	for id in rig.visuals.size():
		rig.visuals[id].apply_cage(d.cells[id],heat)
	_refresh()


func _stop_mode() -> void:
	stop_on_hit = not stop_on_hit
	stop_button.text = "F    Стоп при ударе   /   "+("вкл" if stop_on_hit else "выкл")


func _change(group: int,index: int) -> void:
	match group:
		0: kind = index
		1: mode = index
		2: level = index
	_preset()


func _preset() -> void:
	var preset := Rig.preset(mode,level)
	barrier = preset.barrier
	var kg: float = Rig.Stock.new(kind).kg
	for i in 7:
		var value: float = preset.height
		if i>0 and i<4:
			var bound := 40.0*kg/Rig.PUSH_TIME
			knobs[i].min_value = -bound
			knobs[i].max_value = bound
			value = preset.v[i-1]*kg/Rig.PUSH_TIME
		elif i>=4:
			value = preset.tilt[i-4]
		knobs[i].set_value_no_signal(value)
	yaw = -0.37 if barrier else 0.71
	pitch = 0.98 if mode==2 else 0.55
	zoom = 1
	_reset(true)


func _toggle() -> void:
	barrier = not barrier
	_reset(false)


func _tune(_value: float) -> void:
	requested = true


func _reset(standard: bool) -> void:
	requested = false
	demo = 0
	get_tree().paused = false
	schedule.active.clear()
	peak_us = 0
	marked = 0
	if rig:
		rig.free()
	rig = Flex.new() if flexible else Rig.new()
	rig.process_mode = Node.PROCESS_MODE_PAUSABLE
	add_child(rig)
	var force := Vector3(knobs[1].value,knobs[2].value,knobs[3].value)
	var tilt := Vector3(knobs[4].value,knobs[5].value,knobs[6].value)
	if flexible:
		(rig as Flex).materials = materials
		(rig as Flex).tyre_mode = tyre_mode
	rig.setup(kind,knobs[0].value,force,tilt,barrier)
	skin.attach(rig)
	if flexible:
		var d := rig as Flex
		d.heat = heat
		for id in rig.visuals.size():
			rig.visuals[id].prepare(d.cells[id],heat)
	if barrier:
		skin.holder = rig.wall
		skin.box(Vector3.ZERO,Vector3(8,80,2000),Color("31465a"))
		for j in range(-12,13):
			skin.box(Vector3(-4.01,0,j*3),Vector3(0.04,80,0.062),HullArt.STEEL)
			for h in range(0,25,2):
				skin.box(Vector3(-4.02,h-38.6,j*3),Vector3(0.055,0.13,0.7),HullArt.OCHRE)
	guide = Node3D.new()
	rig.add_child(guide)
	skin.holder = guide
	for i in range(1,37):
		var t := i*0.09
		var point: Vector3 = rig.bodies[0].position+rig.start_speed*t+Vector3.DOWN*Rig.GRAVITY*t*t/2
		if point.y<0 or (barrier and point.x>Rig.WALL_X):
			break
		var dot: float = rig.stock.span*0.013
		skin.box(point,Vector3.ONE*dot,MINT)
	for i in 7:
		var v: float = knobs[i].value
		readings[i].text = "%.2f м"%v if i==0 else ("%+.2f кН"%(v/1000) if i<4 else "%+d°"%v)
	for group in switches:
		for i in 3:
			var selected: bool = i==[kind,mode,level][group] and (group==0 or standard)
			switches[group][i].add_theme_color_override("font_color",MINT if selected else DIM)
	wall_button.text = "Барьер   •   включён" if barrier else "Барьер   •   выключен"
	plan.text = "Старт  %.1f м/с      Масса  %d кг" % [rig.start_speed.length(),rig.stock.kg]
	focus = rig.bodies[0].position
	width = rig.stock.span
	_follow(1.0)
	_refresh()


func _launch() -> void:
	get_tree().paused = false
	if requested or rig.ticks>0:
		_reset(false)
	demo = 0
	guide.hide()
	rig.launch()
	schedule.wake(rig)
	_refresh()


func _physics_process(dt: float) -> void:
	if requested:
		_reset(false)
	if get_tree().paused:
		return
	if demo>0:
		demo -= 1
		if demo==0:
			_launch()
	if rig.busy():
		var first := stop_on_hit and rig.hits.is_empty()
		var start := Time.get_ticks_usec()
		schedule.step(dt)
		peak_us = maxi(peak_us,Time.get_ticks_usec()-start)
		if first and rig.hits:
			get_tree().paused = true
		_refresh()
	_follow(0.2)


func _follow(blend: float) -> void:
	var bounds: AABB = AABB(rig.bodies[0].position,Vector3.ZERO)
	for body in rig.bodies:
		bounds = bounds.expand(body.position)
	focus = focus.lerp(bounds.get_center(),blend if rig.lost else 1.0)
	width = lerpf(width,maxf(rig.stock.span,bounds.size.length()+rig.stock.span*0.45),blend)
	var distance := width*zoom*2.09
	var direction := Vector3(sin(yaw)*cos(pitch),sin(pitch),cos(yaw)*cos(pitch))
	cam.position = focus+distance*direction
	cam.look_at(focus)
	cam.position += (cam.basis.x*0.191-cam.basis.y*0.026)*distance
	if barrier:
		rig.wall.visible = cam.position.x<Rig.WALL_X-0.10


func _refresh() -> void:
	var phase := "ПОЛЁТ" if rig.busy() else ("ГОТОВ" if not rig.ticks else "ПОКОЙ")
	if rig.busy() and rig.hits:
		phase = "УДАР"
	caption.text = "%s   /   %s" % [Rig.Stock.NAMES[kind].to_upper(),phase]
	if get_tree().paused:
		caption.text = "ПАУЗА   /   P   продолжить"
	numbers.text = "Разрывы   %d / %d      Тел   %d      Время   %.2f с      Пик скрипта   %.2f мс"%[
		rig.lost,rig.wear.size()-1,rig.bodies.size(),rig.ticks/60.0,peak_us/1000.0]
	launch_button.text = "ПРОБЕЛ     /     ПОВТОРИТЬ" if rig.ticks else "ПРОБЕЛ     /     БРОСИТЬ"
	log_line.text = "X  к барьеру      Y  вверх      Z  вдоль барьера      •      точки показывают путь центра масс"
	if rig.hits:
		var hit: Dictionary = rig.hits.front()
		log_line.text = "Первый удар    %s   /   %s    %.1f м/с по нормали     •     Событий   %d"%[
			"грунт" if hit.surface=="Ground" else "барьер",rig.stock.parts[hit.part].title,hit.speed,rig.hits.size()]
	while marked<rig.hits.size():
		var event: Dictionary = rig.hits[marked]
		for id in event.broken:
			var part: Dictionary = rig.stock.parts[id]
			skin.holder = rig.visuals[id]
			var at: Vector3 = rig.stock.parts[part.parent].at-part.at
			var extent: Vector3 = part.size*0.49
			skin.box(at.clamp(-extent,extent),Vector3.ONE*0.11,HullArt.RED)
		marked += 1
	material_button.disabled = not flexible
	material_button.text = "M   "+("Разные материалы" if materials else "Один материал")
	tyre_button.disabled = not flexible or not materials or kind==2
	tyre_button.text = "T   Шина  /  "+("—" if tyre_button.disabled else Flex.MaterialSpec.TYRE_NAMES[tyre_mode])
	readings_panel.text = "Для сравнения включите деформируемый корпус и разные материалы"
	version_button.text = "D    Корпус    /    "+("деформируемый" if flexible else "жёсткий")
	legend.visible = flexible and heat
	map_button.disabled = not flexible
	map_button.text = "C    Карта смятия   /   "+("вкл" if heat and flexible else "выкл")
	var stage := 0
	if flexible:
		var d := rig as Flex
		stage = d.peak_stage
		if materials:
			var frame_info := "Каркас   %.1f мм       Обшивка   %.1f мм"%[d.frame_bend*1000,d.shell_set*1000]
			if kind==2:
				readings_panel.text = frame_info+"       •       Киль и пилоны усилены"
			else:
				readings_panel.text = "Шина   пик %.1f  /  след %.1f мм       Диск   %.1f мм       "%[
					d.peak_tyre*1000,d.tyre_set*1000,d.rim_set*1000]+frame_info
		if stage>0:
			log_line.text = "Пик    %d    %s      Упруго    %.1f мм      Смятие, пик    %.1f мм      Первый удар    %.1f м/с"%[
				stage,Flex.STATES[stage],1000*d.peak_spring,1000*d.permanent,rig.hits[0].speed]
	var rim_mm := (rig as Flex).rim_set*1000 if flexible else 0.0
	status = JSON.stringify({"materials":materials,"tyre":tyre_mode,"rim_mm":rim_mm,"flex":flexible,"heat":heat,"stage":stage,"kind":kind,"mode":mode,"level":level,"wall":barrier,
		"ticks":rig.ticks,"busy":rig.busy(),"lost":rig.lost,"speed":rig.start_speed.length(),
		"stop":stop_on_hit,"height":rig.height,"hits":rig.hits.size(),"pause":get_tree().paused})


func _input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		var key: int = event.keycode
		if key==KEY_P:
			get_tree().paused = not get_tree().paused
			_refresh()
		elif key==KEY_M:
			_material()
		elif key==KEY_T:
			_tyre()
		elif key==KEY_C:
			_map()
		elif key==KEY_D:
			_version()
		elif key==KEY_F:
			_stop_mode()
		elif key==KEY_SPACE:
			_launch()
		elif key==KEY_R:
			_preset()
		elif key in [KEY_1,KEY_2,KEY_3]:
			_change(0,key-KEY_1)
		elif key in [KEY_Q,KEY_W,KEY_E]:
			_change(1,[KEY_Q,KEY_W,KEY_E].find(key))
	if event is InputEventMouseMotion and event.button_mask&MOUSE_BUTTON_MASK_RIGHT:
		yaw -= event.relative.x*0.006
		pitch = clampf(pitch+event.relative.y*0.005,0.07,1.47)
		_follow(1.0)
	if event is InputEventMouseButton and event.pressed and event.position.x<1100:
		if event.button_index in [MOUSE_BUTTON_WHEEL_DOWN,MOUSE_BUTTON_WHEEL_UP]:
			zoom = clampf(zoom*(1.12 if event.button_index==MOUSE_BUTTON_WHEEL_DOWN else 0.89),0.42,3.0)
			_follow(1.0)
