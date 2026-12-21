extends Node3D
const Target = preload("res://scripts/research/fabric_planet/mono_target.gd")
const NAMES := ["КЛАДКА","БЕТОН","КАМЕНЬ"]
const WEIGHTS := [3.0,24.0,84.0]
const MINT := "78f2cc"
const GOLD := "ffc169"
var schedule := preload("res://scripts/research/fabric_planet/mono_schedule.gd").new()
var panels: Array[Target] = []
var camera := Camera3D.new()
var cursor := MeshInstance3D.new()
var actor := CharacterBody3D.new()
var picked := 1
var choice := 1
var speed := 12
var close := false
var debug := false
var walking := false
var crossed := false
var inside := false
var status := ""
var auto := false
var pause := 0
var stage := 0
var ui := CanvasLayer.new()
var header := Label.new()
var summary := Label.new()
var controls := Label.new()
var labels := []
var report := ""
var dirty := true


func _block(parent: Node,at: Vector3,dims: Vector3,color: String) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = dims
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(color)
	mesh.material = mat
	node.mesh = mesh
	node.position = at
	parent.add_child(node)
	return node


func _label(node: Label,at: Vector2,width: float,font: int,tint: String) -> void:
	node.position = at
	node.size = Vector2(width,42)
	node.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	node.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	node.add_theme_font_size_override("font_size",font)
	node.add_theme_color_override("font_color",Color(tint))
	var panel := StyleBoxFlat.new()
	panel.bg_color = Color("0a1925ee")
	panel.set_corner_radius_all(7)
	node.add_theme_stylebox_override("normal",panel)
	ui.add_child(node)


func _ready() -> void:
	get_window().title = "FABRIC   /   M1–M7   /   Полигон"
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color("203447")
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("d3e4ff")
	env.ambient_light_energy = 0.48
	camera.environment = env
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.keep_aspect = Camera3D.KEEP_WIDTH
	camera.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	add_child(camera)
	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-42,28,0)
	light.shadow_enabled = true
	light.light_energy = 0.51
	add_child(light)
	var floor_body := StaticBody3D.new()
	var col := CollisionShape3D.new()
	col.shape = BoxShape3D.new()
	col.shape.size = Vector3(140,1,140)
	col.position.y = -0.5
	floor_body.add_child(col)
	add_child(floor_body)
	_block(self,Vector3.DOWN*0.52,Vector3(140,1,140),"384957")
	for i in range(-16,17):
		_block(self,Vector3(i,0,0),Vector3(0.012,0.004,28),"475a66")
		_block(self,Vector3(0,0,i),Vector3(32,0.004,0.012),"475a66")
	for i in 3:
		var x := (i-1)*7.0
		for side in [-1,1]:
			_block(self,Vector3(x,0.005,side*0.62),Vector3(6.5,0.01,0.05),"ffb84f")
			_block(self,Vector3(x+side*3.25,0.005,0),Vector3(0.05,0.01,1.29),"ffb84f")
			for j in 7:
				_block(self,Vector3(x+side*3.49,0.006,j+1.0),Vector3(0.04,0.008,0.52),"6a818b")
			_block(self,Vector3(x+side*3.23,0.12,-0.45),Vector3(0.16,0.24,0.22),"d29744")
	_block(self,Vector3(0,0.008,3.85),Vector3(21,0.01,0.04),"efb452")
	for i in range(-20,21):
		_block(self,Vector3(i*0.5,0.008,4),Vector3(0.023,0.01,0.15 if i%2 else 0.28),"efb452")
	var capsule := CollisionShape3D.new()
	capsule.shape = CapsuleShape3D.new()
	capsule.shape.radius = 0.24
	capsule.shape.height = 1.72
	actor.add_child(capsule)
	add_child(actor)
	_block(actor,Vector3.UP*0.17,Vector3(0.4,0.66,0.27),"ff9a24")
	_block(actor,Vector3.UP*0.26,Vector3(0.41,0.067,0.28),"eeeecc")
	_block(actor,Vector3.UP*0.64,Vector3(0.29,0.29,0.29),"e2ac77")
	_block(actor,Vector3.UP*0.78,Vector3(0.35,0.12,0.34),"e99121")
	for sign_x in [-1,1]:
		_block(actor,Vector3(sign_x*0.12,-0.49,0),Vector3(0.18,0.72,0.24),"233645")
		_block(actor,Vector3(sign_x*0.25,0.14,0),Vector3(0.10,0.52,0.19),"e98420")
	actor.collision_layer = 2
	actor.collision_mask = 1
	var ring := TorusMesh.new()
	ring.inner_radius = 0.087
	ring.outer_radius = 0.111
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(MINT)
	ring.material = mat
	cursor.mesh = ring
	cursor.rotation.x = PI*0.5
	add_child(cursor)
	add_child(ui)
	_label(header,Vector2(32,20),1536,26,MINT)
	_label(summary,Vector2(32,726),1536,20,"f5f0dd")
	_label(controls,Vector2(32,786),1536,20,GOLD)
	var bottom := Label.new()
	_label(bottom,Vector2(32,835),1536,19,"d2e5ec")
	bottom.text = "Z   крупный план       R   повреждения       G   расколоть обломок       V   проход / WASD       H   сброс       D   показ"
	for i in 3:
		var label := Label.new()
		_label(label,Vector2(0,0),366,20,"eef5fb")
		labels.append(label)
	reset()
	auto = OS.get_cmdline_user_args().has("--demo")
	_camera()


func reset() -> void:
	schedule.active.clear()
	for t in panels:
		t.free()
	panels.clear()
	for i in 3:
		var t := Target.new()
		t.position.x = (i-1)*7-3
		add_child(t)
		t.setup(i)
		t.overlay(debug)
		panels.append(t)
	walking = false
	crossed = false
	actor.visible = false
	actor.position = Vector3(0,0.87,12)
	report = ""
	dirty = true


func _camera() -> void:
	var focus := Vector3((picked-1)*7 if close else 0,1.28,0)
	camera.size = 10.25 if close else 23.0
	camera.position = focus+Vector3(0,5.1 if close else 8.0,16)
	camera.look_at(focus)
	for i in 3:
		labels[i].visible = not close or i==picked
		labels[i].position = camera.unproject_position(panels[i].position+Vector3(3,3.38,0))-Vector2(183,42)


func _busy() -> bool:
	return not schedule.active.is_empty()


func _aim(pixel: Vector2) -> Vector2:
	cursor.visible = false
	var p = Plane(Vector3.BACK,0.3).intersects_ray(camera.project_ray_origin(pixel),camera.project_ray_normal(pixel))
	if p!=null:
		for t in panels:
			var pt := Vector2(p.x-t.position.x,p.y)
			if Target.Slab.cell(pt)>=0 and (not close or picked==t.kind):
				picked = t.kind
				cursor.visible = true
				cursor.position = p+Vector3.BACK*0.012
				return pt
	return Vector2(-1,-1)


func _shoot(all: bool,point: Vector2) -> void:
	if walking or _busy():
		return
	report = ""
	for t in panels:
		if all or t.kind==picked:
			t.fire(point,WEIGHTS[choice],speed)
			schedule.wake(t)
	dirty = true


func _split() -> void:
	if picked==0 or _busy() or walking:
		return
	report = "Повторный раскол" if panels[picked].debris.split() else "Нет крупного обломка"
	schedule.wake(panels[picked])


func _input(e: InputEvent) -> void:
	if panels.is_empty():
		return
	dirty = true
	if e is InputEventMouseMotion and not walking and not auto:
		_aim(e.position)
	if e is InputEventMouseButton and e.pressed and not auto and not walking:
		if e.button_index==MOUSE_BUTTON_LEFT:
			var pt := _aim(e.position)
			if pt.x>=0:
				_shoot(false,pt)
		elif e.button_index==MOUSE_BUTTON_WHEEL_UP:
			speed = mini(36,speed+2)
		elif e.button_index==MOUSE_BUTTON_WHEEL_DOWN:
			speed = maxi(4,speed-2)
	if not e is InputEventKey or not e.pressed or e.echo:
		return
	var k: int = e.physical_keycode
	if k==KEY_H or (k==KEY_D and not walking):
		reset()
		auto = k==KEY_D
		stage = 0
		pause = 0
		picked = 1
		close = false
		_camera()
		return
	if auto:
		return
	match k:
		KEY_1,KEY_2,KEY_3: choice = k-KEY_1
		KEY_EQUAL,KEY_KP_ADD: speed = mini(36,speed+2)
		KEY_MINUS,KEY_KP_SUBTRACT: speed = maxi(4,speed-2)
		KEY_SPACE: _shoot(true,Vector2(3,1.12))
		KEY_G: _split()
		KEY_R:
			debug = not debug
			for t in panels:
				t.overlay(debug)
		KEY_Z:
			close = not close
			_camera()
		KEY_V:
			if not _busy():
				walking = not walking
				actor.visible = walking
				actor.position = Vector3((picked-1)*7,0.87,3.3 if walking else 12.0)
				cursor.visible = false
				inside = false
				crossed = false


func _demo() -> void:
	if _busy():
		return
	pause += 1
	if pause<85:
		return
	pause = 0
	report = ""
	match stage:
		0:
			choice = 1
			speed = 10
			_shoot(true,Vector2(3,1.12))
		1:
			close = true
			_camera()
			choice = 2
			speed = 32
			_shoot(true,Vector2(3,1.12))
		2: _split()
		3:
			close = false
			_camera()
			auto = false
			report = "Управление передано"
	stage += 1
	dirty = true


func _physics_process(dt: float) -> void:
	if _busy():
		schedule.step(dt)
		dirty = true
	if auto:
		_demo()
	if walking:
		var axis := Vector3(int(Input.is_physical_key_pressed(KEY_D))-int(Input.is_physical_key_pressed(KEY_A)),0,
			int(Input.is_physical_key_pressed(KEY_S))-int(Input.is_physical_key_pressed(KEY_W)))
		walk(axis,dt)
		if absf(actor.position.x-(picked-1)*7)>2.75 or actor.position.z>0.6:
			inside = false
		elif actor.position.z>0 and actor.position.z<Target.Slab.D:
			inside = true
		elif inside and actor.position.z< -0.28:
			crossed = true
		dirty = true
	if dirty:
		_report()
		dirty = false


func walk(axis: Vector3,dt: float) -> void:
	var motion := axis.normalized()*2.8*dt
	var rise := Vector3.UP*0.24
	# Step over a low lip only with free headroom and a clear landing.
	if motion!=Vector3.ZERO and actor.test_move(actor.global_transform,motion):
		var high := actor.global_transform.translated(rise)
		if not actor.test_move(actor.global_transform,rise) and not actor.test_move(high,motion):
			actor.move_and_collide(rise)
	actor.move_and_collide(motion)
	actor.move_and_collide(Vector3.DOWN*0.25)


func _report() -> void:
	var target := panels[picked]
	var state := "ПОКАЗ" if auto else ("ДИНАМИКА" if _busy() else "ПОКОЙ")
	header.text = "FABRIC    /    M1–M7                %s              %d кг     ×     %d м/с              %d Дж" % [
		state,WEIGHTS[choice],speed,WEIGHTS[choice]*speed*speed*0.5]
	for t in panels:
		var mass: float = t.slab.mass if t.slab else (Target.Brick.COUNT-t.brick.rubble.size())*Target.Brick.KG
		labels[t.kind].text = "%s     ·     %.1f кг" % [NAMES[t.kind],mass]
		labels[t.kind].modulate = Color(MINT if t.kind==picked else "ffffff")
	if target.slab:
		var s := target.slab
		summary.text = "Участков при ударе %d   ·   Связей разорвано %d   ·   Тел %d   ·   Отделено %.1f кг   ·   Расчёт %.2f мс   ·   Геометрия %.2f мс" % [
			s.refined,s.broken,target.debris.active.size(),s.material_kg-s.mass,s.last_us*0.001,target.build_us*0.001]
	else:
		summary.text = "Кирпичей выбито %d     ·     Без опоры %d     ·     Перегрузка %d" % [
			target.brick.direct,target.brick.unsupported,target.brick.overloaded]
	controls.text = "ЛКМ   выстрел         1–3   масса         Колесо / ±   скорость         Пробел   залп по трём стенам"
	if walking:
		controls.text = "WASD   ход       V   вернуться к стрельбе       "+("Проход выполнен" if crossed else "Пройдите в отверстие")
	elif report!="":
		controls.text += "      ·      "+report
	elif target.missed:
		controls.text += "      ·      Мимо"
	var pixel := camera.unproject_position(Vector3(0,1.12,0.3))
	status = JSON.stringify({"target":[roundi(pixel.x),roundi(pixel.y)],"panel":picked,"busy":_busy(),
		"shots":panels[1].shots,"holes":panels[1].slab.holes,"mass":panels[1].slab.mass,
		"splits":panels[1].debris.splits,"live":panels[1].debris.active.size(),"crossed":crossed,
		"walk":walking,"z":actor.position.z,"speed":speed,"stage":stage,"auto":auto,"debug":debug})
