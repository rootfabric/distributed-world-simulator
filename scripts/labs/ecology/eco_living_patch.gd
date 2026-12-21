extends Node3D
const Patch = preload("res://scripts/research/ecology/v2/living_patch/patch.gd")
const Record = preload("res://scripts/research/ecology/v2/living_patch/record.gd")
var use_batches := true
var batches := preload("grove_batches.gd").new()
var pending := []
const Woody = preload("woody_mesh.gd")
const Geometry = preload("patch_mesh.gd")
const Foliage = preload("patch_foliage.gdshader")
@export var grove := false
@export_enum("8:8","16:16","32:32") var side: int = 8
var SAVE := "user://eco-living-patch-v1.bin"
const INK := Color("e9f3ee")
const SOFT := Color("a1bdb7")
const MINT := Color("8ce6b6")
const GOLD := Color("f6cb7f")
var model := Patch.new()
var display := Patch.new()
var state := {}
var worker := Thread.new()
var backend: Button
var running := false
var parallel := true
var period := 1.0
var debt := 0.0
var history := []
var plants := {}
var meshes := {}
var camera := Camera3D.new()
var ground := MeshInstance3D.new()
var scatter := MultiMeshInstance3D.new()
var ring := MeshInstance3D.new()
var yaw := 0.34
var pitch := 0.66
var zoom := 12.4
var target := Vector3(0,0.32,0)
var selected := -1
var style := 0
var section := false
var panel := VBoxContainer.new()
var header: Label
var summary: Label
var climate: Label
var surface := MultiMeshInstance3D.new()
var layer_index := 0
var visible_tier := -1
var horizon := 0
var legend: Label
var detail: Label
var note: Label
var run_button: Button
var chart := Control.new()
var input := LineEdit.new()
var modes := OptionButton.new()
var genes := OptionButton.new()
var dry_button: Button
var render_ms := 0
var last_perf := {}

func _ready() -> void:
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	get_viewport().msaa_3d = Viewport.MSAA_4X
	build_landscape()
	build_panel()
	if grove:
		SAVE = "user://eco-grove-wide-v1.bin" if side==16 else "user://eco-grove-v1.bin"
	if side==32:
		SAVE="user://eco-grove-128.bin"
	reset(16 if side==32 else (44 if grove else 24))

func build_landscape() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color("172b32")
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("dce9ff")
	env.ambient_light_energy = 0.59
	var world := WorldEnvironment.new()
	world.environment = env
	add_child(world)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-52,-33,0)
	sun.light_color = Color("fff2d8")
	sun.light_energy = 0.88
	sun.shadow_bias = 0.025
	sun.shadow_normal_bias = 0.35
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = maxf(28,side*2.5)
	add_child(sun)
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	add_child(camera)
	ground.mesh = Geometry.new().ground()
	ground.scale = Vector3(side/8.0,1,side/8.0)
	var soil := StandardMaterial3D.new()
	soil.cull_mode = BaseMaterial3D.CULL_DISABLED
	soil.vertex_color_use_as_albedo = true
	ground.material_override = soil
	add_child(ground)
	var torus := TorusMesh.new()
	torus.inner_radius = 0.37
	torus.outer_radius = 0.4
	ring.mesh = torus
	var marker := StandardMaterial3D.new()
	marker.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	marker.albedo_color = GOLD
	ring.material_override = marker
	add_child(ring)
	var pebble := SphereMesh.new()
	pebble.radius = 0.041
	pebble.height = 0.058
	pebble.radial_segments = 6
	pebble.rings = 3
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	pebble.material = mat
	scatter.multimesh = MultiMesh.new()
	scatter.multimesh.transform_format = MultiMesh.TRANSFORM_3D
	scatter.multimesh.use_colors = true
	scatter.multimesh.mesh = pebble
	add_child(scatter)
	var tile := PlaneMesh.new()
	tile.size = Vector2(0.985,0.985)
	var overlay := StandardMaterial3D.new()
	overlay.vertex_color_use_as_albedo = true
	overlay.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	overlay.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	tile.material = overlay
	surface.multimesh = MultiMesh.new()
	surface.multimesh.transform_format = MultiMesh.TRANSFORM_3D
	surface.multimesh.use_colors = true
	surface.multimesh.mesh = tile
	surface.multimesh.instance_count = side*side
	surface.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(surface)
	update_camera()

func update_camera() -> void:
	var center := target - Vector3(cos(yaw),0,-sin(yaw))*zoom*0.205
	camera.size = zoom
	camera.position = center + Vector3(sin(yaw)*cos(pitch),sin(pitch),cos(yaw)*cos(pitch))*maxf(17,side*1.6)
	camera.look_at(center)

func row() -> HBoxContainer:
	var box := HBoxContainer.new()
	box.add_theme_constant_override("separation",7)
	panel.add_child(box)
	return box

func label(title: String, size: int, color: Color = INK) -> Label:
	var l := Label.new()
	l.text = title
	l.add_theme_font_size_override("font_size",size)
	l.add_theme_color_override("font_color",color)
	panel.add_child(l)
	return l

func button(box: Control, title: String, callback: Callable, accent := false) -> Button:
	var b := Button.new()
	b.text = title
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(callback)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.custom_minimum_size.y = 36
	for key in ["normal","hover","pressed"]:
		var fill := StyleBoxFlat.new()
		fill.bg_color = Color("286653") if accent else Color("24414b")
		if key != "normal":
			fill.bg_color = fill.bg_color.lightened(0.14)
		fill.set_corner_radius_all(7)
		b.add_theme_stylebox_override(key,fill)
	box.add_child(b)
	return b

func build_panel() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	var base := ColorRect.new()
	base.color = Color("0d2028")
	base.set_anchors_preset(Control.PRESET_LEFT_WIDE)
	base.offset_right = 382
	layer.add_child(base)
	var scroll := ScrollContainer.new()
	base.add_child(scroll)
	scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scroll.offset_left = 20
	scroll.offset_top = 15
	scroll.offset_bottom = -9
	scroll.add_child(panel)
	panel.custom_minimum_size.x = 342
	panel.add_theme_constant_override("separation",8)
	label("ARCH2     /     ЭКОЛОГИЯ      •      LAB",14,MINT)
	header = label("",28)
	var r := row()
	run_button = button(r,"Пуск",toggle,true)
	button(r,"Шаг",single)
	for speed in [1,3,6]:
		button(r,"%d×" % speed,change_speed.bind(speed))
	summary = label("",18)
	chart.custom_minimum_size = Vector2(336,55)
	panel.add_child(chart)
	chart.draw.connect(draw_chart)
	climate = label("",16,SOFT)
	r = row()
	dry_button = button(r,"Засуха",intervene.bind("weather"))
	button(r,"Полог слева" if grove else "Убрать полог слева",intervene.bind("clear"))
	if grove:
		button(r,"Срез",intervene.bind("top"))
	label("НАБЛЮДЕНИЕ",14,MINT)
	r = row()
	button(r,"Участок",view.bind(0))
	button(r,"Сверху",view.bind(1))
	button(r,"Сбоку",view.bind(2))
	button(r,"Разрез",view.bind(3))
	r = row()
	button(r,"Цвет",set_style.bind(0))
	button(r,"Граф",set_style.bind(1))
	button(r,"Б/ч",set_style.bind(2))
	button(r,"К особи",focus_plant)
	detail = label("",16,INK)
	detail.custom_minimum_size.y = 153
	label("НОВЫЙ ОПЫТ   /   SEED И МУТАЦИИ",14,MINT)
	r = row()
	modes.add_item("Сообщество")
	modes.add_item("Один предок")
	r.add_child(modes)
	genes.add_item("Структурные")
	genes.add_item("Малые")
	genes.add_item("Без мутаций")
	r.add_child(genes)
	r = row()
	input.text = "20260912"
	input.custom_minimum_size.x = 114
	input.max_length = 9
	r.add_child(input)
	button(r,"С начала",reset.bind(0),true)
	button(r,"+ Seed",new_seed)
	r = row()
	button(r,"Сохранить",save)
	button(r,"Открыть",restore)
	backend = button(r,"16/4",switch_backend)
	note = label("",14,GOLD)
	var layers := HBoxContainer.new()
	layer.add_child(layers)
	layers.position = Vector2(420,25)
	layers.custom_minimum_size = Vector2(520,36)
	for i in 4:
		button(layers,[" Почва "," Вода "," Питание "," Тень "][i],show_layer.bind(i))
	legend = Label.new()
	layers.add_child(legend)
	legend.add_theme_color_override("font_color",INK)
	if grove:
		var filters := HBoxContainer.new()
		layer.add_child(filters)
		filters.position = Vector2(420,72)
		filters.custom_minimum_size = Vector2(475,36)
		for i in 4:
			button(filters,["Все ярусы","Травы","Кусты","Деревья"][i],show_tier.bind(i-1))
		var depth := OptionButton.new()
		for name in ["Верхний грунт","Средний грунт","Глубокий грунт"]:
			depth.add_item(name)
		depth.item_selected.connect(select_depth)
		filters.add_child(depth)
	var help := Label.new()
	help.text = "ЛКМ   выбрать        ПКМ   вращать        Колесо   масштаб        Пробел   пуск / пауза"
	help.add_theme_font_size_override("font_size",16)
	help.add_theme_color_override("font_color",INK)
	help.add_theme_color_override("font_outline_color",Color("10282e"))
	help.add_theme_constant_override("outline_size",6)
	layer.add_child(help)
	help.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	help.position = Vector2(470,848)
	help.mouse_filter = Control.MOUSE_FILTER_IGNORE

func select_depth(index: int) -> void:
	horizon = index
	show_layer(layer_index if layer_index in [1,2] else 1)

func show_tier(index: int) -> void:
	visible_tier = index
	selected = -1
	for p in state.plants:
		plants[p.id].visible = index<0 or Patch.Grove.layer(p.g)==index
		if selected<0 and plants[p.id].visible:
			selected = p.id
	refresh()

func show_layer(index: int) -> void:
	layer_index = index
	legend.text = ["","   0  →  128 мг","   0  →  300 мг","   0  →  94 %   до роста и отмирания"][index]
	surface.visible = index > 0
	if index == 0:
		return
	for i in side*side:
		var c: Dictionary = state.cells[i]
		var stock: Dictionary = c.stocks if horizon==0 else c.layers[horizon-1]
		var v: float = [0,stock.water_mg/128.0,stock.nutrient_mg/300.0,c.shade/940.0][index]
		var color := Color("433122").lerp([Color.WHITE,Color("38cdff"),Color("ade95d"),Color("9469ff")][index],clampf(v,0,1))
		color.a = 0.62
		surface.multimesh.set_instance_transform(i,Transform3D(Basis.IDENTITY,location(i)+Vector3.UP*0.015))
		surface.multimesh.set_instance_color(i,color)

func draw_chart() -> void:
	chart.draw_rect(Rect2(0,0,340,55), Color("172f39"))
	var scale_y := 0.78 if history.any(func(c): return c.max()>31) else 1.65
	for k in 4:
		var points := PackedVector2Array()
		for i in history.size():
			points.append(Vector2(i*340.0/maxi(history.size()-1,10),53-history[i][k]*scale_y*(30.0/(side*side) if grove else 1.0)))
		if points.size() > 1:
			chart.draw_polyline(points,[MINT,GOLD,Color("9fbfff"),Color("fb947e")][k],2,true)

func reset(warm: int) -> void:
	if not idle() or not input.text.is_valid_int():
		return
	running = false
	debt = 0
	selected = -1
	history.clear()
	clear_meshes()
	state = model.create(input.text.to_int(), ["community","ancestor"][modes.selected],
		["structural","small","off"][genes.selected],{"succession":true,"spatial":true,"morph":true,"grove":true,"side":side} if grove else {})
	for i in warm:
		history.append(counts_for(state))
		state = model.step(state,parallel)
	last_perf = model.perf if warm else {}
	view(0)
	publish()

func idle() -> bool:
	if worker.is_started():
		note.text = "Идёт расчёт шага"
		return false
	return true

func new_seed() -> void:
	if idle():
		input.text = str((input.text.to_int()+1)%1000000000)
		reset(0)

func save() -> void:
	if not idle():
		return
	var bytes := Record.encode(state)
	if bytes.size()>Record.MAX_BYTES:
		note.text = "Снимок больше 128 МиБ. Предыдущий сохранён."
		return
	var file := FileAccess.open(SAVE,FileAccess.WRITE)
	if file:
		file.store_buffer(bytes)
		file.close()
		note.text = "Снимок сохранён   •   шаг %d" % state.tick
	else:
		note.text = "Ошибка записи"

func restore() -> void:
	if not idle():
		return
	var next := Record.decode(FileAccess.get_file_as_bytes(SAVE)) if FileAccess.file_exists(SAVE) else {}
	if next.is_empty() or next.opts.get("grove",false)!=grove or next.opts.get("side",8)!=side:
		note.text = "Нет совместимого снимка"
		return
	running = false
	debt = 0
	state = next
	selected = -1
	input.text = str(state.seed)
	modes.select(int(state.mode == "ancestor"))
	genes.select(["structural","small","off"].find(state.mutation))
	history.clear()
	last_perf = {}
	clear_meshes()
	publish()

func switch_backend() -> void:
	if idle():
		parallel = not parallel
		refresh()

func toggle() -> void:
	running = not running
	debt = 0
	refresh()

func change_speed(speed: int) -> void:
	period = 1.0/speed
	if not running:
		toggle()
	refresh()

func single() -> void:
	running = false
	debt = 0
	if idle():
		launch("")

func intervene(action: String) -> void:
	if not idle():
		return
	if action == "weather":
		action = "rain" if state.opts.dry else "dry"
	launch(action)

func launch(action: String) -> void:
	var code := worker.start(model.step.bind(state,parallel,action))
	if code != OK:
		running = false
		note.text = "Не удалось запустить расчёт"

func _process(delta: float) -> void:
	if not pending.is_empty():
		drain()
		return
	if worker.is_started() and not worker.is_alive():
		var result: Variant = worker.wait_to_finish()
		if not result is Dictionary or result.is_empty():
			running = false
			note.text = "Остановка   " + model.error
			return
		state = result
		last_perf = model.perf
		publish(true)
	if running:
		debt += delta
		if debt >= period and not worker.is_started() and pending.is_empty():
			debt -= period
			launch("")

func _exit_tree() -> void:
	if worker.is_started():
		worker.wait_to_finish()

func location(i: int) -> Vector3:
	return Vector3(i%side-(side-1)*0.5,0,i/side-(side-1)*0.5)

func clear_meshes() -> void:
	pending.clear()
	for item in plants.values():
		item.queue_free()
	plants.clear()
	meshes.clear()
	display.cache.clear()

func counts_for(s: Dictionary) -> Array:
	var counts := [0,0,0,0]
	for p in s.plants:
		counts[Patch.Grove.layer(p.g) if grove else p.line] += 1
	return counts

func publish(spread := false) -> void:
	history.append(counts_for(state))
	if history.size() > 90:
		history.pop_front()
	chart.queue_redraw()
	if not state.plants.any(func(p): return p.id == selected):
		selected = -1 if state.plants.is_empty() else state.plants[0].id
	draw_plants(spread)
	if visible_tier>=0 and (not plants.has(selected) or not plants[selected].visible):
		show_tier(visible_tier)
	refresh()

# Only the render thread touches the scene. Interactive updates amortize
# dirty crowns over frames. Inspection, restore and screenshots flush eagerly.
func drain():
	var start := Time.get_ticks_usec()
	while not pending.is_empty():
		var job: Array = pending.pop_back()
		batches.crown(job[0],job[1],job[2])
		job[0].set_meta("key",job[3])
		if Time.get_ticks_usec()-start>=4500:
			break
	render_ms+=(Time.get_ticks_usec()-start)/1000
	if pending.is_empty():
		refresh()

func draw_plants(spread := false) -> void:
	pending.clear()
	var start := Time.get_ticks_usec()
	show_layer(layer_index)
	var present := {}
	if display.cache.size() > side*side*3:
		display.cache.clear()
	if meshes.size() > side*side*3:
		meshes.clear()
	for p in state.plants:
		var key := [p.g,p.stage,style,zoom < 5 and p.id == selected,section]
		var fast: bool = use_batches and p.has("site") and not key[3] and not section
		key.append(fast)
		present[p.id] = true
		if not plants.has(p.id):
			var instance := MeshInstance3D.new()
			var shader := ShaderMaterial.new()
			shader.shader = Foliage
			instance.material_override = shader
			instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_DOUBLE_SIDED
			instance.position = location(p.cell)
			if grove:
				instance.position += Patch.Grove.position(p)
				instance.scale = Vector3.ONE*0.25
			instance.rotation.y = Patch.orientation(p)
			add_child(instance)
			plants[p.id] = instance
		var node: MeshInstance3D = plants[p.id]
		node.visible = visible_tier<0 or Patch.Grove.layer(p.g)==visible_tier
		var mat: ShaderMaterial = node.material_override
		if p.has("crown"):
			key.append(p.crown.revision)
		if node.get_meta("key",[]) != key:
			if node.get_meta("fast",false)!=fast:
				for child in node.get_children():
					node.remove_child(child)
					child.queue_free()
				node.set_meta("sections",{})
				node.set_meta("fast",fast)
			var deferred := false
			var m := {} if fast and (p.has("crown") or (p.g.habit>=4 and p.stage>0 and style!=1)) else display.form(p)
			if p.has("crown") and fast:
				node.mesh=null
				if spread:
					pending.append([node,p.crown,style==1,key])
					deferred=true
				else:
					batches.crown(node,p.crown,style==1)
			elif fast and p.g.habit>=4 and p.stage>0 and style!=1:
				node.mesh=batches.grass(p.g.habit,p.stage)
			elif p.has("crown"):
				var local: Dictionary = node.get_meta("sections",{})
				Woody.new().build(p.crown,style==1,key[3],0,p.crown.clock,node,mat,local)
				node.set_meta("sections",local)
				var roots := [p.g,p.stage,style,"roots"]
				if not meshes.has(roots):
					var underground := m.duplicate()
					underground.body=m.body.filter(func(w):return w.role=="absorber")
					meshes[roots]=Geometry.new().plant(underground,p.g,style,false)
				node.mesh=meshes[roots]
			else:
				if not meshes.has(key):
					meshes[key] = Geometry.new().plant(m,p.g,style,key[3])
				node.mesh = meshes[key]
			if not deferred:
				node.set_meta("key",key)
			mat.set_shader_parameter("root_view",float(section))
			mat.set_shader_parameter("mono",style==2)
			if not fast:
				mat.set_shader_parameter("previous",float(node.get_meta("size",0))/m.body.size())
				node.set_meta("size",m.body.size())
				mat.set_shader_parameter("bloom",0.0)
				node.create_tween().tween_property(mat,"shader_parameter/bloom",1.0,0.24)
		mat.set_shader_parameter("stress",clampf(0.2*p.stress+maxf(0,float(p.age)/p.g.span-0.72)*2.8,0,0.92))
	for id in plants.keys():
		if not present.has(id):
			plants[id].queue_free()
			plants.erase(id)
	var mm := scatter.multimesh
	if grove:
		ground.visible=not section
		scatter.visible=false
		render_ms=(Time.get_ticks_usec()-start)/1000
		return
	mm.instance_count = state.bank.size() + side*side
	for i in state.bank.size():
		var seed: Dictionary = state.bank[i]
		var angle := hash(seed.key)*0.00001
		var at: Vector3 = location(seed.cell)+Vector3(cos(angle),0.055,sin(angle))*(0.19+i%11*0.027)
		mm.set_instance_transform(i,Transform3D(Basis.IDENTITY,at))
		mm.set_instance_color(i,Color("ffc064") if seed.wake > state.tick else Color("da973f"))
	for i in side*side:
		var c: Dictionary = state.cells[i]
		var size := Vector3(4.5,0.28,4.5) if c.litter > 0 else Vector3.ONE*0.0001
		mm.set_instance_transform(state.bank.size()+i,Transform3D(Basis.from_scale(size),location(i)))
		mm.set_instance_color(state.bank.size()+i,Color("644026"))
	ground.visible = not section
	scatter.visible = not section and not grove
	render_ms = (Time.get_ticks_usec()-start)/1000

func refresh() -> void:
	backend.text = "16/4" if parallel else "1 поток"
	var s := state
	var k := history.back() as Array
	var totals := Patch.F.totals(s.cells)
	if grove:
		for c in s.cells:
			for lower in c.layers:
				totals.water_mg += lower.water_mg
				totals.nutrient_mg += lower.nutrient_mg
	header.text = "Живой участок   /   %03d" % s.tick
	run_button.text = ("Пауза" if running else "Пуск") + "  %d×" % roundi(1/period)
	summary.text = "%d из 64 мест   ·   %d семян\nA  %d       B  %d       C  %d       D  %d" % [s.plants.size(),s.bank.size(),k[0],k[1],k[2],k[3]]
	if grove:
		header.text = "Роща %d м   /   %03d" % [side*4,s.tick]
		summary.text = "%d растений   ·   %d семян\nТравы %d   Кусты %d   Деревья %d" % [s.plants.size(),s.bank.size(),k[0],k[1],k[2]]
	if s.opts.get("succession",false):
		var forms := {}
		var reserve := 0
		for plant in s.plants:
			forms[plant.g.habit]=true
		for cell in s.cells:
			reserve+=cell.humus+cell.wood_pool
		summary.text+="\nФорм %d/8   ·   Древесина и гумус %d мг" % [forms.size(),reserve]
	dry_button.text = "Вернуть дождь" if s.opts.dry else "Засуха"
	climate.text = "%s    •    Вода  %d мг\nПитание  %d    ·    Опад  %d мг" % [
		"Засуха" if s.opts.dry else ["Дожди","Спад","Сухой сезон"][0 if s.tick%24<9 else (1 if s.tick%24<17 else 2)],
		totals.water_mg,totals.nutrient_mg,totals.organic_mg]
	detail.text = "Семена в почве" if not s.bank.is_empty() else "Участок пуст"
	ring.visible = false
	for p in s.plants:
		if p.id != selected or not plants[p.id].visible:
			continue
		ring.position = plants[p.id].position+Vector3.UP*0.05
		ring.visible = true
		var rec: Dictionary = s.history[p.id]
		var m := display.form(p)
		var b: Dictionary = p.budget
		var children := 0
		for i in range(p.id+1,s.history.size()):
			children += int(s.history[i].parent==p.id)
		detail.text = "%s · №%d    %s    /    поколение %d\n" % ["ABCD"[p.line],p.id,"основатель" if rec.parent<0 else "от №%d" % rec.parent,rec.generation]
		if grove:
			detail.text = "%s №%d · пок. %d\n" % [Patch.Grove.NAMES[p.g.habit],p.id,rec.generation]
		detail.text += "Возраст %d/%d   ·   %s\n" % [p.age,p.g.span,p.reason]
		detail.text += "Вверх %d   ·   корни %d мм   ·   %d узл.\n" % [m.height,m.depth,p.crown.wood.size() if p.has("crown") else m.body.size()]
		detail.text += "Семян %d   ·   укоренилось %d\n" % [p.seeds,children]
		detail.text += "Запас  %d мДж   %d мг воды   %d мг пищи" % [p.energy,p.water,p.food]
		if not b.is_empty():
			detail.text += "\nСвет +%d   ·   вода +%d   ·   пища +%d\nЖизнь −%d   ·   рост −%d   ·   семена −%d" % [
				b.sun,b.water,b.food,b.maintenance,b.growth,b.reproduction]
		break
	note.text = "%s    •    шаг %d мс    •    вид %d мс" % ["16/4" if parallel else "Серия", int(last_perf.get("us",0)/1000),render_ms]

func view(index: int) -> void:
	section = index == 3
	yaw = [0.34,0.0,0.0,0.13][index]
	pitch = [0.66,1.569,0.085,0.23][index]
	zoom = [10.8,9.45,7.6,8.0][index]
	target = Vector3(0,1.05 if grove and index!=1 else 0.32,0)
	if grove and index==0:
		zoom = 11.7
	if side>=16:
		zoom *= 1.87*side/16.0
	update_camera()
	if not history.is_empty():
		draw_plants()

func set_style(value: int) -> void:
	style = value
	draw_plants()

func focus_plant() -> void:
	if plants.has(selected) and plants[selected].visible:
		target = plants[selected].position+Vector3.UP*(0.24 if section else 0.72)
		zoom = 4.65 if grove else 3.55
		pitch = 0.24
		update_camera()
		draw_plants()

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and event.keycode == KEY_SPACE and not event.echo:
		toggle()
	elif event is InputEventMouseMotion and event.button_mask & MOUSE_BUTTON_MASK_RIGHT:
		yaw -= event.relative.x*0.007
		pitch = clampf(pitch+event.relative.y*0.006,0.025,1.569)
		update_camera()
	elif event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_LEFT:
			var best := INF
			for p in state.plants:
				if not plants[p.id].visible:
					continue
				var pos: Vector3 = plants[p.id].position
				var a := camera.unproject_position(pos)
				var b := camera.unproject_position(pos+Vector3.UP*display.form(p).height*(0.00025 if grove else 0.001))
				var distance := Geometry2D.get_closest_point_to_segment(event.position,a,b).distance_to(event.position)
				if distance < best:
					best = distance
					selected = p.id
			if grove and zoom<5:
				draw_plants()
			refresh()
		elif event.button_index in [MOUSE_BUTTON_WHEEL_UP,MOUSE_BUTTON_WHEEL_DOWN]:
			var previous := zoom
			zoom = clampf(zoom*(0.86 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 1.16),1.2,side*2.25)
			update_camera()
			if (zoom < 5) != (previous < 5):
				draw_plants()
