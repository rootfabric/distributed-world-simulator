extends Node3D
const Kart = preload("kart.gd")
const Pilot = preload("kart_pilot.gd")
const Track = preload("kart_track.gd")
const SPAWN := Vector3(.16,.01,2.1)
const STOP := .42
var track := Track.new()
var camera := Camera3D.new()
var car: Kart
var pilot := Pilot.new()
var seated := false
var inside := false
var held := {}
var yaw := .70
var pitch := .33
var distance := 4.65
var orbit := false
var interact := false
var nearby := false
var restart := false
var locked := false
var safety_brake := false
var message := ""
var notice_time := 0.0
var status := ""
var heading: Label
var readout: Label
var prompt: Label
var keys: Label


func _ready() -> void:
	add_child(track)
	add_child(pilot)
	add_child(camera)
	camera.current = true
	camera.near = .035
	camera.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_hud()
	reset()


func reset() -> void:
	if seated:
		pilot.reparent(self,false)
		pilot.collider.disabled = false
	if car:
		car.free()
	car = Kart.new()
	add_child(car)
	seated = false
	inside = false
	pilot.helmet.visible = true
	pilot.transform = Transform3D(Basis(Vector3.UP,2.15),SPAWN)
	pilot.velocity = Vector3.ZERO
	pilot.pose(null,0)
	pilot.reset_physics_interpolation()
	yaw = .70
	pitch = .33
	distance = 4.65
	_cancel_input()
	notice_time = 0
	_camera(0,true)


func _cancel_input() -> void:
	held.clear()
	orbit = false
	interact = false
	restart = false
	locked = false


func _notification(what: int) -> void:
	if what==NOTIFICATION_APPLICATION_FOCUS_OUT:
		_cancel_input()
		safety_brake = seated


func _input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		if event.button_index==MOUSE_BUTTON_RIGHT:
			orbit = event.pressed and not inside
		elif event.pressed:
			if event.button_index==MOUSE_BUTTON_WHEEL_UP:
				distance = maxf(3,distance-.4)
			if event.button_index==MOUSE_BUTTON_WHEEL_DOWN:
				distance = minf(9,distance+.4)
	if event is InputEventMouseMotion and orbit and not inside:
		yaw -= event.relative.x*.006
		pitch = clampf(pitch+event.relative.y*.004,.08,1.1)
	if not event is InputEventKey or event.echo:
		return
	var key: int = event.physical_keycode if event.physical_keycode else event.keycode
	if not event.pressed:
		held.erase(key)
		return
	safety_brake = false
	held[key] = true
	match key:
		KEY_E: interact = true
		KEY_H: restart = true
		KEY_C:
			if seated:
				inside = not inside
				pilot.helmet.visible = not inside


func _still() -> bool:
	return car.main.linear_velocity.length()<STOP and car.main.angular_velocity.length()<.35 and car.main.basis.y.y>.85


func _beside() -> bool:
	var p := car.frame(0).affine_inverse()*pilot.position
	if absf(p.x)>=.63 or absf(p.z)<=.62 or absf(p.z)>=1.8 or absf(p.y)>=.32:
		return false
	# A pilot behind the divider cannot climb through it to reach the seat.
	var path := PhysicsRayQueryParameters3D.create(pilot.position+Vector3.UP*.67,
		car.frame(0)*Vector3(-.12,.67,.57*signf(p.z)))
	path.exclude = [pilot.get_rid(),car.main.get_rid()]
	return get_world_3d().direct_space_state.intersect_ray(path).is_empty()


func _exit_point(side: int) -> Variant:
	var base := car.frame(0)
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = pilot.collider.shape
	var space := get_world_3d().direct_space_state
	var out: Vector3
	# Overlapping upright capsules cover the passage from the step to the floor.
	for z in [.94,1.18,1.42]:
		out = base*Vector3(-.07,0,z*side)
		var ray := PhysicsRayQueryParameters3D.create(out+Vector3.UP*.4,out-Vector3.UP*.45)
		var floor_hit := space.intersect_ray(ray)
		if not floor_hit or floor_hit.normal.y<.9:
			return null
		out = floor_hit.position+Vector3.UP*.025
		query.transform = Transform3D(Basis.IDENTITY,out+pilot.collider.position)
		if space.intersect_shape(query,1):
			return null
	return out


func _notice(text: String) -> void:
	message = text
	notice_time = 1.6


func use_seat() -> void:
	if not _still():
		_notice("Сначала остановите машину")
		return
	if not seated:
		if not nearby:
			_notice("Подойдите к креслу сбоку")
			return
		pilot.collider.disabled = true
		pilot.velocity = Vector3.ZERO
		pilot.reparent(car.main,false)
		pilot.transform = Transform3D(Basis.IDENTITY,Kart.SEAT-car.model.groups[0].center)
		seated = true
		orbit = false
		pilot.pose(car,0)
	else:
		var point = _exit_point(1)
		if point==null:
			point = _exit_point(-1)
		if point==null:
			_notice("Обе стороны заняты")
			return
		car.controls(0,0,true)
		car.set_helm(0)
		pilot.reparent(self,false)
		pilot.position = point
		pilot.rotation = Vector3(0,car.main.rotation.y,0)
		pilot.collider.disabled = false
		pilot.helmet.visible = true
		pilot.pose(null,0)
		seated = false
		inside = false
	# A walking key held during boarding cannot start the engine.
	locked = true
	notice_time = 0
	pilot.reset_physics_interpolation()


func _physics_process(dt: float) -> void:
	if restart:
		reset()
	nearby = not seated and _beside()
	if interact:
		interact = false
		use_seat()
	var forward := int(held.has(KEY_W))-int(held.has(KEY_S))
	var turn := int(held.has(KEY_A))-int(held.has(KEY_D))
	if locked:
		locked = held.has(KEY_W) or held.has(KEY_S) or held.has(KEY_A) or held.has(KEY_D)
		forward = 0
		turn = 0
	if seated:
		car.command(forward,turn,held.has(KEY_SPACE) or safety_brake,dt)
		pilot.pose(car,0)
	else:
		var dir := Vector3(-turn,0,-forward).rotated(Vector3.UP,yaw)
		pilot.walk(dir.normalized(),dt)
	notice_time -= dt
	_display()


func _process(dt: float) -> void:
	_camera(dt,false)


func _camera(dt: float,snap: bool) -> void:
	var at := car.main.get_global_transform_interpolated()
	var front := at.basis.x.slide(Vector3.UP).normalized()
	if seated and inside:
		camera.fov = 83
		camera.global_position = at*(Kart.SEAT-car.model.groups[0].center+Vector3(.1,.71,0))
		camera.look_at(camera.position+at.basis.x-at.basis.y*.28,at.basis.y)
		return
	camera.fov = 49
	if seated and not orbit:
		yaw = lerp_angle(yaw,atan2(-front.x,-front.z),1-exp(-5*dt))
	var focus := pilot.get_global_transform_interpolated().origin+Vector3.UP*.88
	var offset := distance
	if seated:
		focus = at.origin+front*.56+Vector3.UP*.55
		offset += 1.5
	else:
		var target := at.origin+Vector3.UP*.33
		var weight := clampf(1-focus.distance_to(target)/5,0,.5)
		focus = focus.lerp(target,weight)
	var eye := focus+Vector3(0,sin(pitch),cos(pitch)).rotated(Vector3.UP,yaw)*offset
	camera.position = eye if snap else camera.position.lerp(eye,1-exp(-14*dt))
	camera.look_at(focus)


func _label(layer: CanvasLayer,at: Vector2,size: Vector2,px: int,ink: String) -> Label:
	var label := Label.new()
	label.position = at
	label.size = size
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size",px)
	label.add_theme_color_override("font_color",Color(ink))
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color("0e202eee")
	bg.set_corner_radius_all(12)
	label.add_theme_stylebox_override("normal",bg)
	layer.add_child(label)
	return label


func _hud() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	heading = _label(layer,Vector2(26,26),Vector2(310,55),21,"ffbe72")
	readout = _label(layer,Vector2(1165,26),Vector2(409,55),21,"83ecdb")
	prompt = _label(layer,Vector2(565,742),Vector2(470,58),23,"fff3d7")
	keys = _label(layer,Vector2(175,817),Vector2(1250,57),20,"deebf3")


func _display() -> void:
	var m := car.model
	var battery := 100*m.reserve(m.battery)/m.PACK_J
	heading.text = "БАГГИ    /    "+("ЗА РУЛЁМ" if seated else "ПЕШКОМ")
	readout.text = "%d км/ч     •     %.1f кВт     •     %.1f %%"%[roundi(absf(car.speed())*3.6),m.watts*.001,battery]
	keys.text = "W / S   Ход     A / D   Руль     Пробел   Тормоз     C   Камера     E   Выйти     H   Сброс" if seated else "WASD   Идти       E   Сесть       ПКМ   Обзор       Колесо   Масштаб       H   Сброс"
	prompt.visible = notice_time>0 or not seated
	prompt.text = message if notice_time>0 else ("E    Сесть за руль" if nearby else "Подойдите к креслу сбоку")
	status = JSON.stringify({"seated":seated,"near":not seated and nearby,"inside":inside,"speed":car.speed(),
		"x":car.main.position.x,"z":car.main.position.z,"charge":battery,"steer":car.steering,"watts":m.watts,
		"parked":car.parked,"bodies":car.bodies.size(),"orbit":orbit,"yaw":yaw,"driver":pilot.global_position,"locked":locked,"demand":car.throttle,"braking":car.brake,"visits":car.visits})
