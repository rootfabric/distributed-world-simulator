extends "rock_stage.gd"
const Assembly = preload("blender_assembly.gd")
const Paint = preload("ev_skin.gd")
const ENERGY := [140.0,950.0,3600.0,16000.0]
var source := Assembly.SAMPLE
var model: Assembly
var meter: Label
var info: Label
var power := 0
var orbit := false
var status := ""
var selected := ""
var markers := false
var pins := []


func _ready() -> void:
	DisplayServer.window_set_title("FABRIC   /   Сборка из Blender")
	_prepare_stage()
	for child in get_children():
		if child is Land:
			child.free()
	# The simulator uses zero global gravity. Only this range gets local gravity.
	var gravity := Area3D.new()
	gravity.gravity_space_override = Area3D.SPACE_OVERRIDE_REPLACE
	gravity.gravity_direction = Vector3.DOWN
	gravity.gravity = 9.81
	var zone := CollisionShape3D.new()
	zone.shape = BoxShape3D.new()
	zone.shape.size = Vector3.ONE*400.0
	gravity.add_child(zone)
	add_child(gravity)
	var floor_body := StaticBody3D.new()
	var col := CollisionShape3D.new()
	col.shape = BoxShape3D.new()
	col.shape.size = Vector3(200,.2,200)
	floor_body.add_child(col)
	add_child(floor_body)
	floor_body.position.y = -.1
	Paint.box(floor_body,Vector3.ZERO,col.shape.size,"485a6b")
	for i in range(-12,13):
		Paint.box(floor_body,Vector3(i,.103,0),Vector3(.009,.002,24),"607586")
		Paint.box(floor_body,Vector3(0,.103,i),Vector3(24,.002,.009),"607586")
	var args := OS.get_cmdline_user_args()
	if args and args[0].ends_with(".json"):
		source = args[0]
	_box(28,24,1544,100)
	_label(55,39,"FABRIC    /    СБОРКА ИЗ BLENDER",18,MINT)
	meter = _label(55,74,"",23,Color.WHITE)
	_box(28,768,1544,108)
	info = _label(55,782,"",22,GOLD)
	_label(55,831,"ЛКМ   Удар      1–4   Энергия      М   Крепления      ПКМ   Обзор      Колесо   Масштаб      H   Перезагрузить файл",20,DIM)
	_reset()


func _reset() -> void:
	var next := Assembly.new()
	add_child(next)
	var error := next.load_file(source)
	if error:
		next.free()
		info.text = error
		return
	if model:
		model.free()
	model = next
	pins.clear()
	for e in model.graph.bonds:
		var col: CollisionShape3D = model.colliders[e.a]
		var sphere := SphereMesh.new()
		sphere.radius = .023
		sphere.height = .046
		var pin := Paint.mesh(col,sphere,e.point-model.graph.parts[e.a].center,"5dfccc",1.4)
		pin.material_override.no_depth_test = true
		pin.visible = markers
		pins.append(pin)
	# The author may have built away from Blender's origin. Keep part coordinates
	# intact and move the complete assembly to ground level for the local trial.
	model.position = -model.bounds.get_center()+Vector3.UP*(model.bounds.size.y*.5+.002)
	look = model.position+model.bounds.get_center()
	distance = maxf(.3,model.bounds.size.length()*1.41)
	camera.far = maxf(120,distance*10)
	camera.environment.fog_density = .009
	pitch = .14
	yaw = .26
	_orbit()
	selected = "Выберите деталь ударом"
	_readout()


func _readout() -> void:
	if not model:
		return
	var graph := model.graph
	meter.text = "%s     •     %d деталей     •     %d / %d связей     •     %d тел     •     %.2f кг"%[
		source.get_file(),graph.parts.size(),graph.bonds.size()-graph.broken,graph.bonds.size(),model.bodies.size(),model.total-model.shed]
	info.text = "%.0f Дж     /     %s"%[ENERGY[power],selected]
	for i in pins.size():
		if is_instance_valid(pins[i]):
			pins[i].visible = markers and graph.bonds[i].damage<1
	status = JSON.stringify({"parts":graph.parts.size(),"bodies":model.bodies.size(),"broken":graph.broken,
		"selected":selected,"markers":markers,"energy":ENERGY[power]})


func _input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		var key: int = event.physical_keycode if event.physical_keycode else event.keycode
		if key==KEY_H:
			_reset()
			return
		if key==KEY_M:
			markers = not markers
		if key>=KEY_1 and key<=KEY_4:
			power = key-KEY_1
		_readout()
	if not model:
		return
	if event is InputEventMouseButton:
		if event.button_index==MOUSE_BUTTON_RIGHT:
			orbit = event.pressed
		if not event.pressed:
			return
		if event.button_index in [MOUSE_BUTTON_WHEEL_UP,MOUSE_BUTTON_WHEEL_DOWN]:
			distance = clampf(distance*(.89 if event.button_index==MOUSE_BUTTON_WHEEL_UP else 1.12),.12,camera.far*.8)
			_orbit()
		if event.button_index==MOUSE_BUTTON_LEFT and event.position.y>124 and event.position.y<768:
			var hit := model.pick(camera.position,camera.project_ray_normal(event.position))
			if not hit:
				return
			var p: Dictionary = model.graph.parts[hit.id]
			model.strike(hit,ENERGY[power])
			selected = "%s   •   %s   •   %s   •   %.2f кг"%[p.name,p.grade.name,"%.2f мм"%p.mm if p.mm else "Объём",p.kg]
			if p.get("cell") is Assembly.TriangleSheet:
				selected += "    •    %s   %.1f мм    •    удалено %d граней"%[p.cell.last,p.cell.depth*1000,p.cell.lost]
			_readout()
	if event is InputEventMouseMotion and orbit:
		yaw -= event.relative.x*.01
		pitch = clampf(pitch+event.relative.y*.008,-.1,1.38)
		_orbit()
