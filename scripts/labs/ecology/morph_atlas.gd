extends Node3D
const M = preload("res://scripts/research/ecology/v2/living_patch/meristem.gd")
const Geo = preload("patch_mesh.gd")
const COLORS := ["285e44","749335","5e8134","92ae47","466b34","648441"]
var states := []
var models := []
var captions := []
var bare := false
var compare := false
var seed_value := 19
var azimuth := 0.0
var info := Label.new()
var saved := []
var screens := [0,0,0,0,0,0]
var mat := StandardMaterial3D.new()

func _ready():
	get_viewport().msaa_3d = Viewport.MSAA_4X
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color("f2f0e6")
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color.WHITE
	env.ambient_light_energy = 0.65
	var world := WorldEnvironment.new()
	world.environment = env
	add_child(world)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-47,-35,0)
	sun.light_energy = 0.85
	add_child(sun)
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = 18
	cam.position = Vector3(0,0,30)
	add_child(cam)
	mat.vertex_color_use_as_albedo = true
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	var canvas := CanvasLayer.new()
	add_child(canvas)
	var bar := ColorRect.new()
	bar.color = Color("173933")
	bar.size = Vector2(1600,70)
	canvas.add_child(bar)
	canvas.add_child(info)
	info.position = Vector2(28,15)
	info.add_theme_font_size_override("font_size",26)
	var row := HBoxContainer.new()
	row.position = Vector2(618,14)
	row.add_theme_constant_override("separation",9)
	canvas.add_child(row)
	for title in ["Сначала","+ Шаг","Новый seed","Скелет","Свет","Поворот"]:
		var button := Button.new()
		button.text = title
		button.custom_minimum_size = Vector2(148,42)
		button.pressed.connect(action.bind(title))
		row.add_child(button)
	for i in 6:
		var node := MeshInstance3D.new()
		node.material_override = mat
		add_child(node)
		models.append(node)
		var label := Label.new()
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		label.size = Vector2(530,62)
		label.position = Vector2(i%3*533,420+406*(i/3))
		label.add_theme_color_override("font_color",Color("214138"))
		label.add_theme_font_size_override("font_size",19)
		canvas.add_child(label)
		captions.append(label)
	reset(15)

func reset(ticks: int):
	states.clear()
	for i in 6:
		var kind: int = (1 if i<3 else 4) if compare else i
		screens[i] = (i%3-1) if compare else 0
		states.append(M.garden([kind],seed_value))
	for t in ticks:
		grow()
	draw_all()

func grow():
	for i in 6:
		if not M.step(states[i],screens[i]):
			push_error("MORPH_BALANCE")

func _unhandled_key_input(event):
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode==KEY_F5:
			saved = [states.map(func(s):return M.Record.encode(s)),seed_value,compare,screens.duplicate()]
			info.text = "Снимок в памяти   ·   F9 вернуть"
		if event.keycode==KEY_F9 and not saved.is_empty():
			var next: Array = saved[0].map(func(data):return M.restore(data))
			if not next.has({}):
				states = next
				seed_value = saved[1]
				compare = saved[2]
				screens = saved[3].duplicate()
				draw_all()

func action(title: String):
	match title:
		"Сначала":
			reset(1)
			return
		"Новый seed":
			seed_value += 1
			reset(15)
			return
		"Свет":
			compare = not compare
			reset(15)
			return
		"Скелет": bare = not bare
		"+ Шаг": grow()
		"Поворот":
			azimuth += PI/4
			for node in models:
				node.rotation.y = azimuth
			return
	draw_all()

func draw_all():
	info.text = ("Свет и рост" if compare else "Морфогенез") + "   /   шаг %02d    ·    seed %d" % [states[0].tick,seed_value]
	var sizes := []
	for i in 6:
		var p: Dictionary = states[i].plants[0]
		var geo := Geo.new()
		var extent := 0.0
		var height := 0.0
		var color := Color(COLORS[p.kind])
		var idx := 0
		for seg in p.wood:
			var a: Vector3 = seg.start
			var b: Vector3 = seg.end
			var r := M.radius(seg)
			var thickness := r*(1.24 if p.kind<4 else 0.47)
			geo.tube(a,b,thickness*1.07,thickness*0.87,Color("624331"),7)
			height = maxf(height,b.y)
			extent = maxf(extent,Vector2(b.x,b.z).length())
			if not bare and seg.load<=5:
				var scale := 0.38 if p.kind<4 else 0.125
				var tone := color.darkened(0.4*(1-seg.light/1000.0))
				for j in 11:
					var phi := j*2.39996+idx*1.97
					var dir := Vector3(cos(phi),sin(phi*3.21)*0.84- (0.85 if p.kind==3 else 0.0),sin(phi))
					var center := b.lerp(a,j*0.047)
					geo.blade(center,center+dir*scale*(0.8+0.31*sin(phi*7)),scale*0.46,tone.lightened(j*0.009),phi,3)
			idx += 1
		models[i].mesh = geo.mesh.commit()
		models[i].position = Vector3((i%3-1)*10.66,0.94-8.12*(i/3),0)
		models[i].rotation.y = azimuth
		var pad := 0.62 if p.kind<4 else 0.21
		sizes.append(minf(6.22/(height+pad),4.88/(extent+pad)))
		var name: String = ["Свет слева","Открытое место","Свет справа"][i%3] if compare else M.NAMES[p.kind]
		captions[i].text = "%s\n%.2f м   ·   %d сегм." % [name,height,idx]
	for i in 6:
		var factor: float = sizes.slice(i/3*3,i/3*3+3).min() if compare else sizes[i]
		models[i].scale = Vector3.ONE*factor
