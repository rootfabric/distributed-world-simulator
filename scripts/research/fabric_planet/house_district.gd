extends Node3D
## Interactive observer for the same hundred-house World3D as house_bench.
const Town = preload("res://scripts/research/fabric_planet/house_town.gd")
const HouseMesh = preload("res://scripts/research/fabric_planet/house_mesh.gd")
var town := Town.new()
var models := []
var camera := Camera3D.new()
var info := Label.new()
var hint := Label.new()
var close := false
var cut := false
var half := false
var status := ""
var title := "Квартал"
var selection := 99
var decks := 0
var bodies := 0
var marker := MeshInstance3D.new()
var updating := {}


func _block(at: Vector3, size: Vector3, color: String) -> void:
	var m := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(color)
	box.material = mat
	m.mesh = box
	m.position = at
	add_child(m)


func _label(label: Label, y: float, color: String) -> void:
	var pane := ColorRect.new()
	pane.color = Color("112332ed")
	pane.position = Vector2(16,y)
	pane.size = Vector2(get_viewport().get_visible_rect().size.x-32,40)
	pane.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE,Control.PRESET_MODE_KEEP_HEIGHT,16)
	pane.position.y = y
	add_child(pane)
	label.position = Vector2(12,7)
	label.add_theme_font_size_override("font_size",16)
	label.add_theme_color_override("font_color",Color(color))
	pane.add_child(label)


func _ready() -> void:
	get_window().title = "FABRIC   /   Испытание квартала"
	add_child(town)
	town.setup()
	_block(Vector3.DOWN*0.2,Vector3(500,0.36,500),"486258")
	for i in 11:
		var v := (i-5)*Town.SPACING
		_block(Vector3(v,-0.029,0),Vector3(3,0.04,123),"323e48")
		_block(Vector3(0,-0.032,v),Vector3(123,0.04,3),"323e48")
	for h in town.homes:
		var model := HouseMesh.new()
		model.setup(town.plan)
		h.add_child(model)
		models.append(model)
		_block(h.position+Vector3.DOWN*0.05,Vector3(6.2,0.1,5.7),"ada794")
	var ring := TorusMesh.new()
	ring.inner_radius = 3.75
	ring.outer_radius = 3.92
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color("ffce67")
	ring.material = mat
	marker.mesh = ring
	add_child(marker)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color("9fc8dc")
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("e0efff")
	env.ambient_light_energy = 0.53
	camera.environment = env
	camera.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	add_child(camera)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-48,-31,0)
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 250
	sun.light_energy = 0.71
	add_child(sun)
	_camera()
	_label(info,12,"74efde")
	_label(hint,59,"f3e4c5")
	hint.text = "1   Дом     2   Ряд     3   Все 100     4   Волны     ЛКМ   Выбор     Z   Вид     R   Крыша     H   Сброс"
	_report()


func _camera() -> void:
	marker.visible = not close
	marker.position = town.homes[selection].position+Vector3.UP*0.05
	var aim := town.homes[selection].position+Vector3.UP*1.35 if close else Vector3(0,7,0)
	camera.projection = Camera3D.PROJECTION_PERSPECTIVE if close else Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 132.0
	camera.fov = 47
	camera.position = aim+(Vector3(-5,3.5,8.6) if close else Vector3(-22,78,130))
	camera.look_at(aim)


func _refresh(i: int) -> void:
	var h := town.homes[i]
	models[i].draw(h.snapshot(),cut)


func _report() -> void:
	info.text = "%s   /   100 домов     56 000 деталей     Активны %d     В очереди %d     Тел %d     Упало секций %d" % [
		title,town.active.size(),town.queued,bodies,decks]
	status = JSON.stringify({"busy":town.busy(),"active":town.active.size(),"decks":decks,"peak":town.peak,
		"ticks":town.ticks,"failed":town.failed,"houses":models.size(),"close":close,"cut":cut})


func _input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index==MOUSE_BUTTON_LEFT and not close:
		var point = Plane(Vector3.UP).intersects_ray(camera.project_ray_origin(event.position),
			camera.project_ray_normal(event.position))
		if point!=null and absf(point.x)<60 and absf(point.z)<60:
			selection = floori(point.x/12+5)+10*floori(point.z/12+5)
			close = true
			_camera()
			_report()
	if not event is InputEventKey or not event.pressed or event.echo:
		return
	var key: int = event.physical_keycode
	if key==KEY_Z:
		close = not close
		_camera()
	elif key==KEY_R:
		cut = not cut
		for i in models.size():
			_refresh(i)
	elif not town.busy() and key in [KEY_H,KEY_1,KEY_2,KEY_3,KEY_4]:
		for i in models.size():
			if town.homes[i].shots:
				models[i].restore()
		town.reset()
		decks = 0
		bodies = 0
		updating.clear()
		if cut:
			for i in models.size():
				_refresh(i)
		match key:
			KEY_H: title = "Квартал"
			KEY_1:
				title = "Один дом"
				town.shoot(selection,town.plan.cells[Vector3i(0,5,2)])
			KEY_2:
				title = "Ряд"
				town.volley(10)
			KEY_3:
				title = "Залп"
				town.volley(100)
			KEY_4:
				title = "Волны"
				town.volley(100,2)
	_report()


func _physics_process(_delta: float) -> void:
	half = not half
	if half or not town.busy():
		return
	for i in town.active:
		updating[i] = true
	town.tick()
	for i in town.active:
		updating[i] = true
	bodies = 0
	decks = 0
	for i in town.homes.size():
		var h := town.homes[i]
		decks += h.decks
		bodies += h.moving.size()
	for i in updating.keys():
		_refresh(i)
		if town.homes[i].phase==0:
			updating.erase(i)
	_report()
