extends Node3D

const Surface = preload("res://scripts/research/lunar_flight/surface.gd")
const EYE := 1.72
const ORBIT := 3450000.0
const LIMIT := 26000000.0
const DURATION := 13.0
const HOME := Vector3(1, -0.0432, -0.00082)
const MOVE_KEYS := {
	"move_forward": KEY_W, "move_back": KEY_S, "move_left": KEY_A, "move_right": KEY_D,
	"move_up": KEY_SPACE, "move_down": KEY_CTRL, "boost": KEY_SHIFT,
}
var moon := Surface.new()
var sky := preload("res://scripts/research/lunar_flight/sky.gd").new()
var zoomed := false
var aim := ""
var horizon_note := ""
var note_time := 0.
var target_pitch := 0.
var target_yaw := 0.
var lateral := false
var phases := {}
var last_phase := ""
var traverse_m := 0.
var camera := Camera3D.new()
var frame := Basis.IDENTITY
var pitch := -0.15
var altitude := 0.0
var speed_factor := 1.0
var travel := Vector2.ZERO
var flight := false
var velocity := Vector3.ZERO
var vertical := 0.0
var solar := Vector3(.44,.18,.88).normalized()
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
	name = "LunarFlight"
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	for action in MOVE_KEYS:
		if not InputMap.has_action(action):
			InputMap.add_action(action)
			var key := InputEventKey.new()
			key.physical_keycode = MOVE_KEYS[action]
			InputMap.action_add_event(action, key)
	var env := Environment.new()
	sky.setup(env)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(.38,.39,.42)
	env.ambient_light_energy = .22
	env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	camera.environment = env
	camera.fov = 66.0
	add_child(camera)
	moon.name = "MoonWorld"
	add_child(moon)
	moon.setup()
	_home()
	var layer := CanvasLayer.new()
	add_child(layer)
	for label in [hud, help]:
		layer.add_child(label)
		label.add_theme_font_size_override("font_size", 17)
		label.add_theme_constant_override("outline_size", 6)
		label.add_theme_color_override("font_outline_color", Color(.015,.018,.025,.85))
	hud.position = Vector2(24,22)
	help.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	help.position = Vector2(24,get_viewport().get_visible_rect().size.y-52)
	help.text = "WASD  движение     F  полёт     Пробел / Ctrl  ↑ ↓     Shift  быстрее     Колесо  скорость     O  орбита     G  посадка     E  Земля     R  Солнце     Z  зум     L  свет     H  интерфейс     Esc  курсор"
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	_update_camera()
	print("LUNAR_FLIGHT_READY")

func _home() -> void:
	var up := HOME.normalized()
	var east := Vector3.UP.cross(up).normalized()
	yaw_offset = 0.0
	zoomed = false
	frame = Basis(east, up, east.cross(up))
	solar = Vector3(.44,.18,.88).normalized()
	pitch = -.15
	altitude = 0.
	travel = Vector2.ZERO
	vertical = 0.
	speed_factor = 1.
	flight = false
	velocity = Vector3.ZERO
	_cancel()

# A repeatable low pass. Position alone does not encode tangent transport.
func _low_pass() -> void:
	_home()
	frame = Basis(Vector3(.21322859446685,.68539924343729,-.69624811927738),
		Vector3(.92877672720828,.07892701529019,.36213853323509),
		Vector3(.30316226265479,-.72387733999137,-.61975336961492)).orthonormalized()
	yaw_offset = 1.27257472969717
	pitch = -.8655
	travel = Vector2(-3664260.06473904,5680350.37865546)
	altitude = 15.6060412833754
	flight = true

func _cancel() -> void:
	route = ""
	aim = ""
	note_time = 0.
	bench = false

func _turn(delta_yaw: float) -> void:
	frame = frame.rotated(frame.y, -delta_yaw).orthonormalized()
	yaw_offset = wrapf(yaw_offset + delta_yaw, -PI, PI)

func _aim_at(body: String) -> void:
	_cancel()
	aim = body
	var fixed := frame.rotated(frame.y, yaw_offset)
	var offset: Vector3 = sky.earth_position - frame.y*(moon.MOON_RADIUS + grade + EYE + altitude)
	var look := fixed.transposed() * (offset.normalized() if body == "earth" else solar)
	target_pitch = asin(clampf(look.y,-1.,1.))
	var dip := acos(moon.MOON_RADIUS/(moon.MOON_RADIUS+altitude+EYE))
	if target_pitch < -dip - .02:
		horizon_note = "ЗЕМЛЯ ЗА ГОРИЗОНТОМ" if body == "earth" else "СОЛНЦЕ ЗА ГОРИЗОНТОМ"
		note_time = 3.
	target_yaw = atan2(look.x,-look.z)
	velocity = Vector3.ZERO

func _begin(name_of_route: String) -> void:
	start_alt = altitude
	start_pitch = pitch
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
		aim = ""
		var sensitivity := .0018 * camera.fov / 66.
		_turn(event.relative.x*sensitivity)
		pitch = clampf(pitch-event.relative.y*sensitivity, -PI*.5, PI*.5)
	if not (event is InputEventKey and event.pressed and not event.echo):
		return
	match event.physical_keycode:
		KEY_ESCAPE:
			_cancel()
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
			velocity = Vector3.ZERO
		KEY_E, KEY_R:
			_aim_at("earth" if event.physical_keycode == KEY_E else "sun")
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
				vertical = 2.15
		KEY_O, KEY_G:
			_cancel()
			_begin("up" if event.physical_keycode == KEY_O else "down")
		KEY_F6:
			_low_pass()
		KEY_HOME:
			_home()
		KEY_L:
			solar = (frame.y*.88 - frame.x*.4 + frame.z*.20).normalized()
		KEY_P, KEY_B:
			_start_bench(event.physical_keycode == KEY_B)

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
	var dt := minf(delta, .066)
	var move := Vector3.ZERO
	if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		move = Vector3(Input.get_axis("move_left", "move_right"), Input.get_axis("move_down", "move_up"),
			Input.get_axis("move_forward", "move_back"))
	if (not route.is_empty() or not aim.is_empty()) and move != Vector3.ZERO:
		_cancel()
	if not aim.is_empty():
		var amount := 1.-exp(-dt*10.)
		var angle := wrapf(target_yaw-yaw_offset,-PI,PI)
		_turn(angle*amount)
		pitch = lerpf(pitch,target_pitch,amount)
		if absf(angle)+absf(target_pitch-pitch) < .00001:
			aim = ""
	if route.is_empty():
		_manual(dt, move, Input.is_action_pressed("boost"))
	else:
		_auto(dt)
	_update_camera(dt)
	timer -= dt
	note_time -= dt
	if timer <= 0.:
		timer = .10
		var mode := "ПОЛЁТ" if flight else "ПЕШКОМ"
		if flight and altitude > 650000.:
			mode = "ОРБИТА"
		if not route.is_empty():
			mode = {"up":"ПОДЪЁМ", "down":"ПОСАДКА", "side":"ОБЛЁТ"}[route]
		if note_time > 0.:
			mode = horizon_note
		if Input.mouse_mode == Input.MOUSE_MODE_VISIBLE:
			mode = "КЛИКНИТЕ ДЛЯ УПРАВЛЕНИЯ"
		var height := "%.2f км" % (altitude/1000.) if altitude >= 1000 else "%.1f м" % altitude
		hud.text = "ЛУНА    /    %s      %s     %.3f°   %.3f°      ×%.2f      %d FPS" % [mode, height,
			rad_to_deg(asin(clampf(frame.y.y,-1.,1.))),rad_to_deg(atan2(-frame.y.z,frame.y.x)),speed_factor,Engine.get_frames_per_second()]

func _manual(dt: float, move: Vector3, boost: bool) -> void:
	var speed := 5.2 if boost else 2.1
	if flight:
		speed = minf(3500000., (7. + altitude*.65) * speed_factor * (4. if boost else 1.))
		# Radial rise and descent stay independent of the camera pitch.
		var forward := move.z
		var orbit_blend := smoothstep(150000., 650000., altitude)
		move.z = forward * lerpf(cos(pitch), 1., orbit_blend)
		move.y -= forward * sin(pitch) * (1.-orbit_blend)
	else:
		move.y = 0.
		vertical -= moon.MOON_GRAVITY * dt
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
	var along := frame.x*velocity.x + frame.z*velocity.z
	if along.length_squared() > .000001:
		var angle := along.length()*dt/(moon.MOON_RADIUS + altitude)
		frame = frame.rotated(frame.y.cross(along).normalized(),angle).orthonormalized()
		travel += Vector2(velocity.x,velocity.z).rotated(yaw_offset)*dt*moon.MOON_RADIUS/(moon.MOON_RADIUS+altitude)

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
	var look := -PI*.5 if route == "up" else -.15
	var blend := smoothstep(0.,.44,t) if route == "up" else smoothstep(.56,1.,t)
	pitch = lerpf(start_pitch,look,blend)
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
	print("LUNAR_FLIGHT_RESULT ",JSON.stringify(report))

func _update_camera(dt := 0.) -> void:
	camera.fov = lerpf(camera.fov, 8. if zoomed else 66., 1.-exp(-dt*11.))
	var fixed := frame.rotated(frame.y,yaw_offset)
	camera.basis = Basis(Vector3.UP, -yaw_offset) * Basis(Vector3.RIGHT,pitch)
	camera.near = clampf(.055+altitude*.008,.055,24000.)
	camera.far = altitude + moon.MOON_RADIUS * 2.6
	grade = moon.get_surface_height(fixed.y) * (1. - smoothstep(30000.,250000.,altitude))
	moon.update_surface(fixed, EYE+altitude, grade, solar, travel)
	var pixel_angle := 2. * tan(deg_to_rad(camera.fov)*.5) / maxf(1.,get_viewport().size.y)
	sky.update(fixed, moon.MOON_RADIUS+grade+EYE+altitude, solar, pixel_angle, dt)
