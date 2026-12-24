extends Node3D
const Lod = preload("res://scripts/research/surface_cave/regional_lod.gd")
const Region = preload("res://scripts/research/surface_cave/regional_field.gd")
const Failure = preload("res://scripts/research/surface_cave/regional_failure.gd")
const Stone = preload("res://scripts/research/surface_cave/rock_body.gd")
const PanelScript = preload("res://scripts/research/surface_cave/regional_panel.gd")
const ROCK_SHADER = preload("res://scripts/research/surface_cave/stone.gdshader")
const GROUND_SHADER = preload("res://scripts/research/surface_cave/regional.gdshader")
var camera := Camera3D.new()
var sun := DirectionalLight3D.new()
var panel := PanelScript.new()
var job := Thread.new()
var field := Region.new()
var failure: Failure
var surface := MeshInstance3D.new()
var background := MeshInstance3D.new()
var deposit := MultiMeshInstance3D.new()
var collider := CollisionShape3D.new()
var material := ShaderMaterial.new()
var rock_mat := ShaderMaterial.new()
var globe := MeshInstance3D.new()
var cap := MeshInstance3D.new()
var lod := -1
var flying := false
var flight_time := 0.0
var triangles := 0
var meshes := {}
var bodies := []
var suspended := []
var stage := 9
var busy := false
var status := Label.new()
var views := [
	[Vector3(-307,191,14),Vector3(-18,-11,2),41],
	[Vector3(0,500,.1),Vector3(0,-8,0),46],
	[Vector3(-174,78,193),Vector3(-29,-23,-28),43],
	[Vector3(-156,48,36),Vector3(-46,-11,-6),42]
]


func _ready() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(.75,.85,.95)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(.78,.86,1)
	env.ambient_light_energy = .53
	env.fog_enabled = true
	env.fog_sky_affect = 0.0
	env.fog_light_color = Color(.72,.81,.91)
	camera.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	camera.environment = env
	camera.far = 2300
	camera.near = .18
	add_child(camera)
	add_child(sun)
	sun.light_color = Color(1,.906,.77)
	sun.light_energy = 1.43
	sun.shadow_enabled = true
	sun.shadow_bias = .035
	sun.shadow_normal_bias = 1.4
	sun.look_at(Vector3(.54,-.48,-1))
	get_viewport().msaa_3d = Viewport.MSAA_4X
	material.shader = GROUND_SHADER
	rock_mat.shader = ROCK_SHADER
	rock_mat.set_shader_parameter("landscape",true)
	surface.material_override = material
	background.material_override = ShaderMaterial.new()
	background.material_override.shader = GROUND_SHADER
	deposit.material_override = rock_mat
	var planet := ShaderMaterial.new()
	planet.shader = GROUND_SHADER
	planet.set_shader_parameter("stage",-1)
	globe.material_override = planet
	cap.material_override = planet
	add_child(globe)
	add_child(cap)
	add_child(background)
	add_child(surface)
	add_child(deposit)
	var bedrock := StaticBody3D.new()
	bedrock.add_child(collider)
	add_child(bedrock)
	var canvas := CanvasLayer.new()
	add_child(canvas)
	canvas.add_child(panel)
	panel.setup(self)
	panel.show_stage(stage)
	canvas.add_child(status)
	status.position = Vector2(42,46)
	status.add_theme_font_size_override("font_size",24)
	status.add_theme_color_override("font_shadow_color",Color.BLACK)
	camera_view(0)
	_start(Region.DEFAULT_SEED,Region.DEFAULTS)


func _start(number: int, params: Array) -> void:
	busy = true
	panel.set_loading(true)
	panel.footer.text = "Строим рельеф и проверяем опоры…"
	status.text = "Earth   /   расчёт участка 384 × 384 м"
	status.show()
	if job.start(_build.bind(field,number,params,not globe.mesh))!=OK:
		_error()


# Only the worker touches the survey while a rebuild is running. Mesh upload,
# collision creation and adding/removing bodies stay on the scene thread.
static func _build(f: Region, number: int, params: Array, build_globe: bool) -> Dictionary:
	if f.heights.is_empty() and not f.survey():
		return {}
	f.prepare(number,params)
	var result := {1:f.maps()}
	if build_globe:
		result.planet = Lod.globe(f)
		if result.planet.is_empty():
			return {}
		result.cap = Lod.cover(f)
	for step in [4,16]:
		result[step*10+1] = Lod.proxy(f,null,step)
	var fresh := f.volume(false)
	Failure.anchor(fresh)
	result[6] = fresh.extract()
	for step in [4,16]:
		result[step*10+6] = Lod.proxy(f,fresh,step)
	fresh = null
	var worn := f.volume(true)
	var anchors := Failure.anchor(worn)
	result[7] = worn.extract()
	for step in [4,16]:
		result[step*10+7] = Lod.proxy(f,worn,step)
	var fall := Failure.new()
	fall.release(f,worn,anchors)
	result[8] = worn.extract() if fall.removed else result[7]
	for step in [4,16]:
		result[step*10+8] = Lod.proxy(f,worn,step)
	fall.deposits(f,worn,result[8])
	result.failure = fall
	return result


func _mesh(data: Array) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,data)
	return mesh


func _install(result: Dictionary) -> void:
	if result.is_empty():
		_error()
		return
	if not background.mesh:
		background.mesh = _mesh(field.backdrop)
		globe.mesh = _mesh(result.planet)
		cap.mesh = _mesh(result.cap)
	for i in result:
		if not i is int:
			continue
		meshes[i] = _mesh(result[i])
	collider.shape = meshes[8].create_trimesh_shape()
	failure = result.failure
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	Stone._weathered(tool,Vector3.ONE,Stone.M.TYPES[Stone.M.ROCK].tint,field.local_seed)
	tool.generate_normals()
	var stones := MultiMesh.new()
	stones.transform_format = MultiMesh.TRANSFORM_3D
	stones.mesh = tool.commit()
	stones.instance_count = failure.gravel.size()
	for i in stones.instance_count:
		stones.set_instance_transform(i,failure.gravel[i])
	deposit.multimesh = stones
	busy = false
	status.hide()
	panel.set_recipe(field.local_seed,field.settings)
	panel.set_loading(false)
	material.set_shader_parameter("dip",tan(deg_to_rad(field.settings[Region.DIP])))
	material.set_shader_parameter("spacing",float(field.settings[Region.SPACING]))
	_clear_bodies()
	suspended.clear()
	lod = -1
	select(stage)
	print("Regional ready ",field.local_seed," bodies ",failure.pieces.size()," kg ",failure.mass," scree ",stones.instance_count)


func _error() -> void:
	busy = false
	status.text = "Не удалось построить участок Earth"
	panel.footer.text = status.text
	panel.set_loading(false)


func _clear_bodies() -> void:
	for b in bodies:
		remove_child(b)
		b.queue_free()
	bodies.clear()


func _suspend() -> void:
	if bodies.is_empty():
		return
	suspended.clear()
	for body in bodies:
		var state := {}
		body.record(state)
		suspended.append(state)
	_clear_bodies()


func replay(resume := false) -> void:
	if busy or not failure:
		return
	_clear_bodies()
	for i in failure.pieces.size():
		var body := Stone.new()
		body.setup("talus/regional/%d/%d" % [field.local_seed,i],failure.pieces[i],field.gravity,rock_mat)
		if resume and i<suspended.size():
			body.transform = suspended[i].pose
			body.linear_velocity = suspended[i].v
			body.angular_velocity = suspended[i].spin
		add_child(body)
		bodies.append(body)
	suspended.clear()


func select(next: int) -> void:
	if busy or not failure:
		return
	stage = next
	if stage<=8:
		suspended.clear()
	panel.show_stage(stage)
	material.set_shader_parameter("stage",stage)
	_update_lod(true)
	if stage<8 or lod>0:
		_clear_bodies()
	elif stage==8 or bodies.is_empty():
		replay()
	panel.footer.text = "%d глыб   ·   %.1f т   ·   %d камней осыпи\nB  обвал     V  склон     M  панель" % [
		failure.pieces.size(),failure.mass*.001,failure.gravel.size()]


func apply_settings() -> void:
	if busy or panel.apply.disabled:
		return
	panel.number.release_focus()
	_start(int(panel.number.text),panel.values())


func camera_view(i: int) -> void:
	flying = false
	var v: Array = views[i]
	_look(v[0],v[1],v[2])


func _look(eye: Vector3, target: Vector3, angle: float) -> void:
	camera.position = eye
	camera.look_at(target)
	camera.fov = angle
	var d := eye.distance_to(target)
	sun.directional_shadow_max_distance = maxf(d*1.9,70)
	camera.environment.fog_density = .125/(d+155)


func focus_fall() -> void:
	if busy or not failure:
		return
	if failure.pieces.is_empty():
		panel.footer.text = "Нет сколов при этих настройках"
		return
	flying = false
	var piece: Dictionary = failure.pieces[0]
	var pt: Vector3 = piece.pose.origin
	_look(pt+piece.v.normalized()*12+Vector3.UP*5,pt+Vector3.DOWN*1.5,47)


func _unhandled_input(e: InputEvent) -> void:
	if e is InputEventKey and e.pressed and not e.echo:
		if e.keycode>=KEY_1 and e.keycode<=KEY_9:
			select(e.keycode-KEY_0)
		match e.keycode:
			KEY_O: orbit()
			KEY_P: descend()
			KEY_C: camera_view(0)
			KEY_T: camera_view(1)
			KEY_V: camera_view(2)
			KEY_G: camera_view(3)
			KEY_M: panel.visible = not panel.visible
			KEY_B: select(8)
			KEY_F: focus_fall()
			KEY_ESCAPE: get_tree().quit()
	if e is InputEventMouseMotion and Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT):
		camera.rotation.y -= e.relative.x*.002
		camera.rotation.x = clampf(camera.rotation.x-e.relative.y*.002,-1.57,1.57)
	if e is InputEventMouseButton and e.pressed:
		if e.button_index in [MOUSE_BUTTON_WHEEL_DOWN,MOUSE_BUTTON_WHEEL_UP]:
			flying = false
			var stride := maxf(4.0,camera.position.length()*.12)
			camera.position += camera.basis.z*(stride if e.button_index==MOUSE_BUTTON_WHEEL_DOWN else -stride)


func _process(dt: float) -> void:
	if job.is_started() and not job.is_alive():
		_install(job.wait_to_finish())
	if flying:
		flight_time = minf(1,flight_time+dt/19)
		_flight(flight_time)
		flying = flight_time<1
	if not busy and failure:
		_update_lod(false)
	if flying or panel.number.has_focus():
		return
	var dir := Vector3(int(Input.is_key_pressed(KEY_D))-int(Input.is_key_pressed(KEY_A)),0,
		int(Input.is_key_pressed(KEY_S))-int(Input.is_key_pressed(KEY_W)))
	var vertical := int(Input.is_key_pressed(KEY_E))-int(Input.is_key_pressed(KEY_Q))
	camera.position += (camera.basis*dir+Vector3.UP*vertical)*dt*(56 if Input.is_key_pressed(KEY_SHIFT) else 12)


func orbit() -> void:
	if busy: return
	flying = false
	_flight(0)


func descend() -> void:
	if busy: return
	flight_time = 0
	flying = true
	_flight(0)


func _flight(t: float) -> void:
	var target: Vector3 = views[0][1]
	var delta: Vector3 = views[0][0]-target
	var distance := exp(lerpf(log(Lod.ORBIT),log(delta.length()),t))
	var tilt := smoothstep(.47,1,t)
	var direction := Vector3(-.002,1,.00011).normalized().slerp(delta.normalized(),tilt)
	_look(target+direction*distance,target,41)


func _update_lod(force: bool) -> void:
	var distance := camera.position.length()
	var next := Lod.level(distance,lod)
	var air := smoothstep(15000,270000,distance)
	camera.near = maxf(.18,(distance-500)*.035)
	camera.far = maxf(3000,distance*3.5)
	camera.environment.background_color = Color(.75,.85,.95).lerp(Color(.009,.018,.04),air)
	camera.environment.fog_density = .125/(distance+155)*(1-air)
	sun.shadow_enabled = distance<2600
	sun.directional_shadow_max_distance = clampf(distance*1.8,110,2300)
	if next!=lod or force:
		lod = next
		var key := clampi(stage,6,8) if stage>5 else 1
		cap.visible = lod==3
		background.visible = lod!=3
		surface.visible = lod!=3
		deposit.visible = lod==0 and stage==9
		collider.disabled = lod!=0 or stage<8
		if lod!=3:
			surface.mesh = meshes[key+(Lod.STEPS[lod]*10 if lod else 0)]
		if lod>0:
			if force:
				_clear_bodies()
			else:
				_suspend()
		elif not force and stage>=8:
			replay(true)
		triangles = 0
		for node in [globe,cap,background,surface]:
			if node.visible:
				triangles += node.mesh.surface_get_array_index_len(0)/3
	var scale_text := "%.1f км" % (distance*.001) if distance>=1000 else "%d м" % distance
	panel.lod_info.text = "%s    /    LOD %d    /    %s" % [scale_text,lod,Lod.LABELS[lod]]


func _exit_tree() -> void:
	if job.is_started():
		job.wait_to_finish()
