extends Node3D
const Body = preload("beam_body.gd")
const Span = preload("beam_span.gd")
const HUD = preload("beam_hud.gd")
const MATERIALS := ["stone","iron","steel"]
const ENERGY := [300,3000,9000,18000,32000,56000]
const MAX_ACTIVE := 48
const MASS := 12.0
const GAP := 1.04
const PITCH := 0.22
var bodies: Array[Body] = []
var shots := []
var trails := []
var hud: HUD
var level := 3
var aim := Span.LENGTH*0.5
var lane := 1
var misses := 0
var status := ""


func _ready() -> void:
	var camera := Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 4.15
	camera.rotation.x = -PITCH
	camera.position = Vector3(1.93,0,0)+camera.basis.z*9.0
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color("111a23")
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("d3e6ff")
	env.ambient_light_energy = 0.62
	camera.environment = env
	add_child(camera)
	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-48,-28,0)
	light.light_energy = 1.65
	light.light_color = Color("fff6e3")
	add_child(light)
	for row in 3:
		_stand(row)
	var layer := CanvasLayer.new()
	add_child(layer)
	hud = HUD.new()
	hud.rig = self
	layer.add_child(hud)
	hud.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_reset()


func _block(at: Vector3,size: Vector3,tint: Color) -> void:
	var item := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	var mat := StandardMaterial3D.new()
	mat.albedo_color = tint
	box.material = mat
	item.mesh = box
	item.position = at
	add_child(item)


func _stand(row: int) -> void:
	var y := GAP*(1-row)
	for x in [0.0,Span.LENGTH]:
		_block(Vector3(x,y-0.05,-0.07),Vector3(0.21,0.53,0.5),Color("314252"))
		_block(Vector3(x,y,0.16),Vector3(0.2,0.32,0.1),Color("658095"))
		_block(Vector3(x,y+0.185,0.02),Vector3(0.205,0.04,0.41),Color("eea644"))
		for dy in [-0.09,0.09]:
			_block(Vector3(x,y+dy,0.22),Vector3(0.053,0.053,0.03),Color("222f3a"))
	var tray := StaticBody3D.new()
	tray.position = Vector3(Span.LENGTH/2,y-0.79,0)
	tray.collision_layer = 1<<row
	tray.collision_mask = 1<<row
	var shape := CollisionShape3D.new()
	shape.shape = BoxShape3D.new()
	shape.shape.size = Vector3(12,0.1,12)
	tray.add_child(shape)
	add_child(tray)
	_block(tray.position,Vector3(5.2,0.01,0.045),Color("425565"))


func _reset() -> void:
	for b in bodies:
		b.free()
	bodies.clear()
	shots.clear()
	trails.clear()
	misses = 0
	for i in 3:
		var b := Body.new(MATERIALS[i])
		b.collision_layer = 1<<i
		b.collision_mask = 1<<i
		b.position.y = GAP*(1-i)
		add_child(b)
		bodies.append(b)
	_refresh()


func _refresh() -> void:
	var samples := []
	for body in bodies:
		var p := body.span
		samples.append({"hits":p.hits,"sag":p.residual(),"missing":p.removed,
			"dent":p.max_dent(),"state":p.state(),"bakes":body.patch.revisions})
	status = JSON.stringify({"samples":samples,"misses":misses,"level":level,"busy":not shots.is_empty() or bodies.any(func(b):return b.span.moving)})
	hud.queue_redraw()


func fire(row: int, x: float) -> void:
	if shots.size() >= MAX_ACTIVE:
		return
	var energy: float = ENERGY[level]
	shots.append({"lane":row,"x":x,"y":0.43,"energy":energy,"speed":sqrt(2*energy/MASS)})
	_refresh()


func fire_all(x: float) -> void:
	# A comparison is valid only if all lanes start on the same tick.
	if shots.size()+bodies.size() > MAX_ACTIVE:
		return
	for i in bodies.size():
		fire(i,x)


func _physics_process(dt: float) -> void:
	var active := not shots.is_empty()
	if trails:
		for trail in trails.duplicate():
			trail.life -= dt*4
			if trail.life <= 0:
				trails.erase(trail)
		hud.queue_redraw()
	for b in bodies:
		if b.span.moving:
			active = true
			b.span.advance(dt)
	if not active:
		return
	for shot in shots.duplicate():
		var p := bodies[shot.lane].span
		var surface := p.top(shot.x)
		var from: float = shot.y
		shot.y -= shot.speed*dt
		if from >= surface and shot.y <= surface:
			if not p.impact(shot.x,shot.energy):
				misses += 1
		elif shot.y > -0.74:
			continue
		else:
			misses += 1
		trails.append({"lane":shot.lane,"x":shot.x,"life":1.0,"to":maxf(surface,-0.74)})
		shots.erase(shot)
	for b in bodies:
		b.publish()
	_refresh()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion or event is InputEventMouseButton:
		var at: Vector2 = hud.to_design(event.position)
		aim = clampf((at.x-hud.start)/hud.scale_x,0.11,Span.LENGTH-0.11)
		lane = clampi(roundi((at.y-490)/hud.step_y)+1,0,2)
		hud.queue_redraw()
		if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
			if at.x >= hud.start and at.x <= hud.start+hud.scale_x*Span.LENGTH and at.y>132 and at.y<817:
				fire(lane,aim)
	if event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_1,KEY_2,KEY_3,KEY_4,KEY_5,KEY_6:
				level = event.keycode-KEY_1
				_refresh()
			KEY_H:
				_reset()
			KEY_F,KEY_SPACE:
				fire_all(aim if event.keycode==KEY_F else Span.LENGTH*0.5)
