extends Node3D

const Surface = preload("res://scripts/research/earth_flight/surface.gd")
const EYE := 1.72
const ORBIT := 12800000.0
const LIMIT := 66000000.0
const DURATION := 13.0
const SITES := [
	# Latitude, longitude, height above ground and compass bearing.
	Vector4(46.607273, 7.920481, 0., 176.),
	Vector4(20.82, -156.68, 450., 113.),
	Vector4(24.2, 12.7, 1., 318.),
	Vector4(27.92, 86.89, 1400., 345.),
	Vector4(41., 14., 2000000., 0.),
	Vector4(46.58, 7.925, 5500., 172.),
]
const MOVE_KEYS := {
	"move_forward": KEY_W, "move_back": KEY_S, "move_left": KEY_A, "move_right": KEY_D,
	"move_up": KEY_SPACE, "move_down": KEY_CTRL, "boost": KEY_SHIFT,
}
var earth := Surface.new()
var zoomed := false
var lateral := false
var phases := {}
var last_phase := ""
var traverse_m := 0.
var auto_bearing := 0.
var landing_bearing := 0.
var camera := Camera3D.new()
var frame := Basis.IDENTITY
var pitch := -0.15
var altitude := 0.0
var speed_factor := 1.0
var travel := Vector2.ZERO
var flight := false
var velocity := Vector3.ZERO
var vertical := 0.0
var solar := Vector3.RIGHT
var time_index := 0
var route := ""
var elapsed := 0.0
var start_alt := 0.0
var start_pitch := 0.0
var hud := Label.new()
var help := Label.new()
var timer := 0.0
var bench := false
var timings := PackedFloat64Array()
var slow_frames := []
var previous_tick := 0
var report := {}
var grade := 0.0
var yaw_offset := 0.0

func _ready() -> void:
	name = "EarthFlight"
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	for action in MOVE_KEYS:
		if not InputMap.has_action(action):
			InputMap.add_action(action)
			var key := InputEventKey.new()
			key.physical_keycode = MOVE_KEYS[action]
			InputMap.action_add_event(action, key)
	var env := Environment.new()

	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(.38,.39,.42)
	env.ambient_light_energy = .22
	env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	camera.environment = env
	camera.fov = 66.0
	add_child(camera)
	earth.name = "EarthSurface"
	add_child(earth)
	earth.setup(env)
	_home()
	var layer := CanvasLayer.new()
	add_child(layer)
	for label in [hud, help]:
		layer.add_child(label)
		label.add_theme_font_size_override("font_size", 16 if label == hud else 14)
		var glass := StyleBoxFlat.new()
		glass.bg_color = Color(.018,.04,.066,.66)
		glass.set_corner_radius_all(8)
		glass.content_margin_left = 16.
		glass.content_margin_right = 16.
		glass.content_margin_top = 9.
		glass.content_margin_bottom = 9.
		label.add_theme_stylebox_override("normal",glass)
		label.add_theme_constant_override("outline_size", 1)
		label.add_theme_color_override("font_color", Color(.92,.96,1.))
	hud.position = Vector2(20,19)
	help.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	help.position = Vector2(20,get_viewport().get_visible_rect().size.y-60)
	help.text = "WASD   Движение      F   Полёт      Пробел / Ctrl   ↑ ↓      Shift   Быстрее      O   Орбита      G   Посадка      1–6   Места      L   Свет      H   Скрыть      Esc   Курсор"
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	_update_camera()
	print("EARTH_FLIGHT_READY")

func _home(site := 0) -> void:
	var loc: Vector4 = SITES[site]
	var up := Surface.direction(loc.x, loc.y)
	var east := Vector3.UP.cross(up).normalized()
	yaw_offset = 0.
	zoomed = false
	landing_bearing = wrapf(deg_to_rad(loc.w),-PI,PI)
	frame = Basis(east, up, east.cross(up))
	_turn(deg_to_rad(loc.w))
	time_index = 3 if site == 4 else 0
	_light()
	pitch = -.07 if site == 0 else (-1.43 if site == 4 else -.33)
	altitude = loc.z
	travel = Vector2.ZERO
	vertical = 0.
	speed_factor = 1.
	flight = altitude > 0.
	velocity = Vector3.ZERO
	_cancel()

func _light() -> void:
	var local: Vector3 = [Vector3(.8,.64,.28),Vector3(-.4,.98,.15),
		Vector3(.94,.07,-.22),Vector3(-.86,-.48,.18)][time_index]
	solar = (frame.rotated(frame.y, yaw_offset) * local).normalized()

func _cancel() -> void:
	route = ""
	bench = false

func _turn(delta_yaw: float) -> void:
	frame = frame.rotated(frame.y, -delta_yaw).orthonormalized()
	yaw_offset = wrapf(yaw_offset + delta_yaw, -PI, PI)

func _begin(name_of_route: String) -> void:
	start_alt = altitude
	start_pitch = pitch
	auto_bearing = yaw_offset
	if name_of_route == "up":
		landing_bearing = yaw_offset
	elapsed = 0.
	route = name_of_route
	zoomed = false
	flight = true
	velocity = Vector3.ZERO
	vertical = 0.

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_LEFT:
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			speed_factor = minf(8., speed_factor*1.5)
		if event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			speed_factor = maxf(.0625, speed_factor/1.5)
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED and route.is_empty():
		var sensitivity := .0018 * camera.fov / 66.
		_turn(event.relative.x*sensitivity)
		pitch = clampf(pitch-event.relative.y*sensitivity, -PI*.5, PI*.5)
	if not (event is InputEventKey and event.pressed and not event.echo):
		return
	var code: int = event.physical_keycode if event.physical_keycode else event.keycode
	match code:
		KEY_ESCAPE:
			_cancel()
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
			velocity = Vector3.ZERO
		KEY_1, KEY_2, KEY_3, KEY_4, KEY_5, KEY_6:
			_home(code - KEY_1)
		KEY_Z:
			zoomed = not zoomed
		KEY_F11:
			var window := get_window()
			window.mode = Window.MODE_WINDOWED if window.mode == Window.MODE_FULLSCREEN else Window.MODE_FULLSCREEN
		KEY_H:
			hud.visible = not hud.visible
			help.visible = hud.visible
		KEY_F, KEY_F3:
			_cancel()
			if flight and altitude > .05:
				_begin("down")
			else:
				flight = not flight
				vertical = 0.
				velocity = Vector3.ZERO
		KEY_SPACE:
			if not flight and altitude <= .001 and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
				vertical = 4.4
		KEY_O, KEY_G:
			_cancel()
			_begin("up" if code == KEY_O else "down")
		KEY_HOME:
			_home()
		KEY_L:
			time_index = (time_index+1)%4
			_light()
		KEY_P, KEY_B:
			_start_bench(code == KEY_B)

func _start_bench(with_traverse: bool) -> void:
	_home()
	bench = true
	lateral = with_traverse
	traverse_m = 0.
	report.clear()
	timings.clear()
	slow_frames.clear()
	phases.clear()
	previous_tick = 0
	_begin("up")

func _process(delta: float) -> void:
	if bench:
		var now := Time.get_ticks_usec()
		if previous_tick != 0:
			var ms := (now-previous_tick)*.001
			timings.append(ms)
			phases[last_phase].append(ms)
			if ms > 33.33 and slow_frames.size() < 20:
				slow_frames.append([last_phase, altitude, ms])
		if route.is_empty():
			_finish_bench()
		else:
			previous_tick = now
			last_phase = route
			if not phases.has(route):
				phases[route] = []
	var dt := minf(delta, .05)
	var move := Vector3.ZERO
	if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		move = Vector3(Input.get_axis("move_left", "move_right"), Input.get_axis("move_down", "move_up"),
			Input.get_axis("move_forward", "move_back"))
	if not route.is_empty() and move != Vector3.ZERO:
		_cancel()
	if route.is_empty():
		_manual(dt, move, Input.is_action_pressed("boost"))
	else:
		_auto(dt)
	_update_camera(dt)
	timer -= dt
	if timer <= 0.:
		timer = .10
		var mode := "ПОЛЁТ" if flight else "ПЕШКОМ"
		if not flight and grade<.01:
			mode = "НА ВОДЕ"
		if flight and altitude > 650000.:
			mode = "ОРБИТА"
		if not route.is_empty():
			mode = {"up":"ПОДЪЁМ", "down":"ПОСАДКА", "side":"ОБЛЁТ"}[route]
		if Input.mouse_mode == Input.MOUSE_MODE_VISIBLE:
			mode = "КЛИКНИТЕ ДЛЯ УПРАВЛЕНИЯ"
		var height := "%.2f км" % (altitude/1000.) if altitude >= 1000 else "%.1f м" % altitude
		hud.reset_size()
		hud.text = "EARTH FLIGHT     •     %s      %s      │      %.3f°    %.3f°      │      ×%.2f      %d FPS" % [mode, height,
			rad_to_deg(asin(clampf(frame.y.y,-1.,1.))),rad_to_deg(atan2(-frame.y.z,frame.y.x)),speed_factor,Engine.get_frames_per_second()]

func _manual(dt: float, move: Vector3, boost: bool) -> void:
	var speed := 5.2 if boost else 2.1
	if flight:
		speed = minf(7800000., (7. + altitude*.65) * speed_factor * (4. if boost else 1.))
		# Radial rise and descent stay independent of the camera pitch.
		var forward := move.z
		var orbit_blend := smoothstep(150000., 650000., altitude)
		move.z = forward * lerpf(cos(pitch), 1., orbit_blend)
		move.y -= forward * sin(pitch) * (1.-orbit_blend)
	else:
		move.y = 0.
		vertical -= earth.GRAVITY * dt
		altitude = maxf(0., altitude+vertical*dt)
		if altitude <= 0.:
			vertical = 0.
	velocity = velocity.lerp(move.limit_length() * speed, 1.-exp(-dt*9.))
	if flight:
		velocity = velocity.limit_length(maxf(12.,(altitude+3.)*4.))
		# Cap descent in terms of remaining clearance even after a fast dive.
		velocity.y = maxf(velocity.y, -maxf(5.,altitude*2.8))
		altitude = clampf(altitude + velocity.y*dt, 0., LIMIT)
		if altitude == 0. and velocity.y < 0.:
			velocity.y = 0.
	if not flight and altitude<.6:
		var step := Vector2(velocity.x,velocity.z).rotated(yaw_offset)*dt
		var slide := earth.cover.slide(earth.cover_travel,step,grade).rotated(-yaw_offset)/maxf(dt,1.e-6)
		velocity.x = slide.x
		velocity.z = slide.y
	var along := frame.x*velocity.x + frame.z*velocity.z
	if along.length_squared() > .000001:
		var angle := along.length()*dt/(earth.RADIUS + altitude)
		frame = frame.rotated(frame.y.cross(along).normalized(),angle).orthonormalized()
		travel += Vector2(velocity.x,velocity.z).rotated(yaw_offset)*dt*earth.RADIUS/(earth.RADIUS+altitude)

func _auto(dt: float) -> void:
	elapsed += dt
	if route == "side":
		# Exercise the manual strafe path, including acceleration and braking.
		var before := travel
		_manual(dt,Vector3.LEFT if elapsed < 3.5 else Vector3.ZERO,true)
		traverse_m += travel.distance_to(before)
		if elapsed >= 4.5:
			_begin("down")
		return
	var target := ORBIT if route == "up" else 0.
	var length := clampf(absf(log((target+5.)/(start_alt+5.)))*.94, 1.,DURATION)
	var t := minf(elapsed/length,1.)
	var k := t*t*(3.-2.*t)
	altitude = maxf(0., exp(lerpf(log(start_alt+5.), log(target+5.),k))-5.)
	var look := -PI*.5 if route == "up" else -.07
	var blend := smoothstep(0.,.44,t) if route == "up" else smoothstep(.56,1.,t)
	pitch = lerpf(start_pitch,look,blend)
	if route == "up":
		_turn(wrapf(auto_bearing*(1.-smoothstep(.32,.94,t))-yaw_offset,-PI,PI))
	if route == "down":
		_turn(wrapf(auto_bearing+wrapf(landing_bearing-auto_bearing,-PI,PI)*smoothstep(.05,.65,t)-yaw_offset,-PI,PI))
	if t >= 1.:
		altitude = target
		flight = target > 0.
		route = ""
		if bench and flight:
			_begin("side" if lateral else "down")

func _finish_bench() -> void:
	bench = false
	timings.sort()
	var stats := {}
	for phase in phases:
		var intervals: Array = phases[phase]
		intervals.sort()
		var count := intervals.size()
		stats[phase] = {"frames":count,"p99_ms":intervals[int(.99*count)],"max_ms":intervals.back()}
	var n := timings.size()
	var slow := 0
	for ms in timings:
		if ms > 50.:
			slow += 1
	report = {"phases":stats,"traverse_m":traverse_m, "frames":n, "median_ms":timings[n/2], "p95_ms":timings[int(.95*n)],
		"p99_ms":timings[int(.99*n)], "max_ms":timings[n-1], "over_50_ms":slow, "slow_frames":slow_frames,
		"viewport":str(get_viewport().size),"altitude":altitude,"orbit_m":ORBIT}
	print("EARTH_FLIGHT_RESULT ",JSON.stringify(report))

func _update_camera(dt := 0.) -> void:
	camera.fov = lerpf(camera.fov, 8. if zoomed else 66., 1.-exp(-dt*11.))
	var fixed := frame.rotated(frame.y,yaw_offset)
	camera.basis = Basis(Vector3.UP, -yaw_offset) * Basis(Vector3.RIGHT,pitch)
	camera.near = clampf(.055+altitude*.008,.055,24000.)
	camera.far = altitude + earth.RADIUS * 2.6
	grade = earth.get_surface_height(fixed.y) * (1. - smoothstep(30000.,250000.,altitude))
	earth.update_surface(fixed, EYE+altitude, grade, solar, travel)
