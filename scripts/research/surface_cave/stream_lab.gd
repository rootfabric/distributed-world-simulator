extends Node3D
const TreeScript = preload("res://scripts/research/surface_cave/stream_tree.gd")
const Grid = TreeScript.Grid
const Metrics = preload("res://scripts/research/surface_cave/stream_metrics.gd")
const PanelScript = preload("res://scripts/research/surface_cave/stream_panel.gd")
const SITES := [Vector2(-55.133,61.225),Vector2(45,100),Vector2(26.956,84.888),Vector2(0,179.999),Vector2(46.92,158.76)]
const ORBIT := 14500000.0
const LAND := 112.0
const SECONDS := 16.0
var terrain := TreeScript.new()
var camera := Camera3D.new()
var sun := DirectionalLight3D.new()
var panel := PanelScript.new()
var grid := Grid.new()
var up := Grid.location(SITES[0])
var altitude := ORBIT
var heading := .05
var tilt := .002
var elevation := 0.0
var water := false
var journey := -1.0
var note := ""
var stats: Metrics
var report := {}
var phase := "idle"
var last_focus := Vector3.ZERO
var last_ui := 0
var status := {}
var motion_origin := Vector3.ZERO
var orbit_ready := false
var reference := Vector3.ZERO
var rocks := true
var erosion := false
var local_seed := -1
var landscape := ""
var local_view := false
var previous: TreeScript
var previous_camera: Transform3D
var previous_up: Vector3
var previous_altitude: float
var previous_depth: int
var quiet_time := 0.0


func _ready() -> void:
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(.78,.86,1)
	env.ambient_light_energy = .55
	env.fog_enabled = true
	env.fog_light_color = Color(.72,.81,.91)
	env.fog_sky_affect = 0
	camera.environment = env
	camera.fov = 41
	add_child(camera)
	sun.light_color = Color(1,.927,.815)
	sun.light_energy = 1.39
	add_child(sun)
	sun.look_at(Vector3(.48,-.58,-1))
	get_viewport().msaa_3d = Viewport.MSAA_2X
	add_child(terrain)
	var canvas := CanvasLayer.new()
	add_child(canvas)
	canvas.add_child(panel)
	panel.setup(self)
	if not grid.setup() or not terrain.start():
		panel.message.text = "Не удалось загрузить правила Earth"
		set_process(false)
		return
	local_seed = grid.noise.seed
	_view()


# Restart the local simulation when the generating field changes. No
# collision geometry, job result or saved pose can cross configurations.
func configure(strata: bool, watercourses: bool, number: int) -> void:
	var next_grid := Grid.new()
	var next := TreeScript.new()
	if not next_grid.setup(strata,watercourses,number) or not next.start(strata,watercourses,number):
		next.free()
		note = "Ошибка настройки Earth"
		return
	_stop()
	panel.seed_text.release_focus()
	if previous or not terrain.ready_world:
		terrain.queue_free()
	else:
		previous = terrain
		previous.process_mode = Node.PROCESS_MODE_DISABLED
		previous_camera = camera.transform
		previous_up = up
		previous_altitude = altitude
		previous_depth = terrain.depth
	quiet_time = 0.0
	next.visible = previous==null
	grid = next_grid
	terrain = next
	add_child(terrain)
	rocks = strata
	erosion = watercourses
	local_seed = number
	orbit_ready = false
	last_focus = Vector3.ZERO
	reference = Vector3.ZERO
	report.clear()
	_view()


func toggle_rocks() -> void:
	configure(not rocks,erosion,local_seed)


func toggle_erosion() -> void:
	configure(rocks,not erosion,local_seed)


func change_seed(step: int) -> void:
	configure(rocks,erosion,clampi(local_seed+step,0,2147483647))


func survey() -> void:
	_stop()
	altitude = 4800
	tilt = .54
	heading = .05


func _set_target(direction: Vector3) -> void:
	if up.distance_to(direction)*Grid.R>maxf(40,altitude*.05):
		terrain.last_plan = -1
	up = direction.normalized()


func go() -> void:
	var a := panel.lat.text.replace(",",".")
	var b := panel.lon.text.replace(",",".")
	if not a.is_valid_float() or not b.is_valid_float() or not is_finite(float(a)) or not is_finite(float(b)) or absf(float(a))>90 or absf(float(b))>180:
		note = "Широта ±90°   ·   долгота ±180°"
		return
	panel.lat.release_focus()
	panel.lon.release_focus()
	orbit()
	_set_target(Grid.location(Vector2(float(a),float(b))))
	panel.coordinates(up)


func orbit() -> void:
	_stop()
	altitude = ORBIT
	tilt = .002
	heading = .05


func descend() -> void:
	orbit()
	journey = 0
	motion_origin = up


func benchmark() -> void:
	if not orbit_ready or previous:
		note = "Дождитесь загрузки сферы"
		return
	descend()
	stats = Metrics.new()
	stats.begin(str(Grid.coordinates(up)),terrain)
	report.clear()


func _stop() -> void:
	stats = null
	phase = "idle"
	journey = -1
	note = ""


func _route(dt: float) -> void:
	journey += dt
	if journey<SECONDS:
		phase = "approach"
		var k := journey/SECONDS
		altitude = exp(lerpf(log(ORBIT),log(LAND),k))
		tilt = lerpf(.002,.87,smoothstep(.55,1,k))
	elif not stats:
		altitude = LAND
		_stop()
		return
	elif journey<SECONDS+4:
		phase = "arrival"
		altitude = LAND
	elif journey<SECONDS+12:
		phase = "traverse"
		var east := Grid.basis(motion_origin).x
		_set_target(motion_origin+east*((journey-SECONDS-4)*44.0/Grid.R))
	elif journey<SECONDS+15:
		phase = "rest"
	else:
		phase = "ascent"
		altitude = exp(lerpf(log(LAND),log(ORBIT),clampf((journey-SECONDS-15)/8,0,1)))
		tilt = .87-.868*smoothstep(SECONDS+15,SECONDS+19,journey)
	if stats:
		note = "Замер  %.1f / 39 с"%journey


func _pan(dt: float) -> void:
	if panel.editing(): return
	var forward := int(Input.is_key_pressed(KEY_W))-int(Input.is_key_pressed(KEY_S))
	var right := int(Input.is_key_pressed(KEY_D))-int(Input.is_key_pressed(KEY_A))
	var climb := int(Input.is_key_pressed(KEY_E))-int(Input.is_key_pressed(KEY_Q))
	if not (forward or right or climb):
		return
	_stop()
	var dt_speed := dt*(2.8 if Input.is_key_pressed(KEY_SHIFT) else 1.0)
	altitude = clampf(altitude*exp(climb*dt_speed),18,ORBIT)
	var speed := clampf(altitude*.32,8,3800000.0)
	var dir := Vector3(forward,0,right).rotated(Vector3.UP,heading)
	var step := Grid.basis(up)*dir*dt_speed*speed
	_set_target(up+step/Grid.R)


func _view() -> void:
	if last_focus!=up or local_view!=(altitude<20000):
		local_view = altitude<20000
		var sample := grid.rules.sample(up)
		landscape = Grid.Watershed.name_of(sample)
		elevation = grid.watershed.sample(up,sample,Grid.LAST).x if erosion and local_view else Grid.height(sample)
		water = sample.water_kind!=0
		last_focus = up
	# Retain small local coordinates for contacts. Rebase only on a long move.
	if reference==Vector3.ZERO or (up-reference).length()*Grid.R>maxf(1200,altitude*.10):
		reference = up
		terrain.rebase(Transform3D(Grid.basis(up),up*Grid.R))
	var inv := terrain.frame.affine_inverse()
	var target := inv*(up*(Grid.R+elevation))
	var basis := inv.basis*Grid.basis(up)
	var eye := Vector3(-sin(tilt),cos(tilt),0).rotated(Vector3.UP,heading)
	camera.position = target+basis*eye*altitude
	if altitude<1200 and not water:
		# An uphill camera can intersect a different ridge from its target.
		var global_eye := terrain.frame*camera.position
		var ground := grid.surface(global_eye)
		var lift := ground+Grid.R+21.0-global_eye.length()
		if lift>0:
			camera.position += basis.y*lift
	camera.look_at(target,basis.y)
	camera.near = maxf(.18,altitude*.018)
	camera.far = maxf(2300,altitude*4.5)
	var air := smoothstep(12000,240000,altitude)
	camera.environment.background_color = Color(.75,.85,.95).lerp(Color(.009,.018,.04),air)
	camera.environment.fog_density = (.024 if erosion else .128)/(altitude+160)*(1-air)
	sun.shadow_enabled = altitude<1450
	sun.directional_shadow_max_distance = clampf(altitude*2.2,120,2700)


func _pick(pixel: Vector2) -> void:
	var origin := terrain.frame*camera.project_ray_origin(pixel)
	var dir := terrain.frame.basis*camera.project_ray_normal(pixel)
	var b := dir.dot(origin)
	var det := b*b-origin.length_squared()+Grid.R*Grid.R
	if det<0 or b>=0: return
	var hit := origin-dir*(b+sqrt(det))
	_stop()
	_set_target(hit)
	panel.coordinates(up)


func _unhandled_input(e: InputEvent) -> void:
	if e is InputEventKey and e.pressed and not e.echo:
		if e.keycode>=KEY_1 and e.keycode<=KEY_5:
			orbit()
			_set_target(Grid.location(SITES[e.keycode-KEY_1]))
			panel.coordinates(up)
		match e.keycode:
			KEY_G: toggle_rocks()
			KEY_H: toggle_erosion()
			KEY_F: survey()
			KEY_BRACKETLEFT: change_seed(-1)
			KEY_BRACKETRIGHT: change_seed(1)
			KEY_O: orbit()
			KEY_P: descend()
			KEY_B: benchmark()
			KEY_M: panel.visible = not panel.visible
			KEY_ESCAPE: get_tree().quit()
	if e is InputEventMouseButton and e.pressed:
		if e.button_index==MOUSE_BUTTON_LEFT and altitude>20000:
			_pick(e.position)
		if e.button_index in [MOUSE_BUTTON_WHEEL_UP,MOUSE_BUTTON_WHEEL_DOWN]:
			_stop()
			altitude = clampf(altitude*(.78 if e.button_index==MOUSE_BUTTON_WHEEL_UP else 1.0/.78),18,ORBIT)
			if altitude<8000 and tilt<.01: tilt = .52
			if altitude>18000: tilt = .002
	if e is InputEventMouseMotion and Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT):
		_stop()
		if altitude>18000:
			var arc := Grid.basis(up)*Vector3(e.relative.y,0,-e.relative.x)
			_set_target(up+arc.rotated(up,heading)*minf(altitude/Grid.R,.9)*.0016)
		else:
			heading -= e.relative.x*.004
			tilt = clampf(tilt+e.relative.y*.004,.002,1.16)


func _process(delta: float) -> void:
	var start := Time.get_ticks_usec()
	var dt := minf(.05,delta)
	if journey>=0:
		_route(dt)
	else:
		_pan(dt)
	_view()
	terrain.update_view(up,altitude,dt)
	if previous:
		var moving := up!=previous_up or altitude!=previous_altitude
		# Turning drainage off can lower the target LOD at the same distance.
		# Allow several planning passes to confirm that the new tree is settled.
		var idle := terrain.ready_world and terrain.pending.is_empty() and terrain.morphing==0 and terrain.slots.all(func(s):return s.id==-1)
		quiet_time = quiet_time+dt if idle else 0.0
		var ready := terrain.depth>=previous_depth or quiet_time>.28
		if moving or ready or terrain.failed:
			previous.queue_free()
			previous = null
			terrain.show()
		else:
			camera.transform = previous_camera
	if terrain.ready_world and terrain.depth>=3:
		orbit_ready = true
	if stats:
		stats.measure(terrain,phase,Time.get_ticks_usec()-start)
		if journey>=39:
			report = stats.finish(terrain)
			_stop()
			note = "%.1f FPS    p95 %.1f мс    p99 %.1f мс"%[report.all.fps,report.all.p95_ms,report.all.p99_ms]
	var now := Time.get_ticks_msec()
	if now-last_ui>=180:
		last_ui = now
		panel.update(self)
		status = {"seed":local_seed,"strata":rocks,"erosion":erosion,"landscape":landscape,"altitude":altitude,"depth":terrain.depth,"tiles":terrain.tiles.size(),
			"visible":terrain.shown,"detail":terrain.detailed,"physics":terrain.active,
			"contacts":terrain.contacts,"evicted":terrain.evicted,"water":water,
			"location":Grid.coordinates(up),"phase":phase,"fps":Engine.get_frames_per_second()}
