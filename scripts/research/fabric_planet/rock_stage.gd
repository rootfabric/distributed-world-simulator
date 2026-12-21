extends Node3D
const Land = preload("rock_land.gd")
const GOLD := Color("ffbf62")
const MINT := Color("89dfcc")
const DIM := Color("c6d1d4")
var camera := Camera3D.new()
var yaw := 0.47
var pitch := 0.30
var distance := 4.48
var look := Vector3(0,0.49,0)
var ui := CanvasLayer.new()
var player := AudioStreamPlayer.new()
var sounds := []


func _prepare_stage() -> void:
	add_child(camera)
	camera.fov = 34
	camera.near = 0.035
	camera.far = 100
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_horizon_color = Color("ffe8c8")
	sky_mat.sky_top_color = Color("648fb1")
	sky_mat.sky_curve = 0.27
	sky.sky_material = sky_mat
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("d0def9")
	env.ambient_light_energy = 0.56
	env.fog_enabled = true
	env.fog_density = 0.041
	env.fog_light_color = Color("9bb6c6")
	env.fog_sky_affect = 0.18
	camera.environment = env
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-43,-51,0)
	sun.light_color = Color("ffe3bf")
	sun.light_energy = 1.07
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 16
	add_child(sun)
	add_child(Land.new())
	add_child(player)
	for i in 3:
		sounds.append(_sound(i))
	add_child(ui)


func _sound(i: int) -> AudioStreamWAV:
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = 22050
	var bytes := PackedByteArray()
	bytes.resize(16000)
	var rng := RandomNumberGenerator.new()
	rng.seed = 170+i
	for j in 8000:
		var t := j/22050.0
		var tone := sin(TAU*(340-i*95)*t)*exp(-33*t)
		var ring := sin(TAU*(2200-i*340)*t)*exp(-23*t)
		var grit := rng.randf_range(-1,1)*exp(-17*t)
		bytes.encode_s16(j*2,roundi(6700*(tone+0.38*ring+grit)))
	stream.data = bytes
	return stream


func _box(x: float,y: float,w: float,h: float) -> void:
	var panel := Panel.new()
	panel.position = Vector2(x,y)
	panel.size = Vector2(w,h)
	var style := StyleBoxFlat.new()
	style.bg_color = Color("121c24ed")
	style.set_corner_radius_all(12)
	panel.add_theme_stylebox_override("panel",style)
	ui.add_child(panel)


func _label(x: float,y: float,text: String,size: int,color: Color) -> Label:
	var item := Label.new()
	item.position = Vector2(x,y)
	item.text = text
	item.add_theme_font_size_override("font_size",size)
	item.add_theme_color_override("font_color",color)
	ui.add_child(item)
	return item


func _button(x: float,y: float,w: float,title: String,action: Callable) -> Button:
	var b := Button.new()
	b.position = Vector2(x,y)
	b.size = Vector2(w,51)
	b.text = title
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_size_override("font_size",19)
	for key in ["normal","hover","pressed"]:
		var style := StyleBoxFlat.new()
		style.bg_color = Color("293641") if key=="normal" else Color("45545c")
		style.set_corner_radius_all(7)
		b.add_theme_stylebox_override(key,style)
	b.pressed.connect(action)
	ui.add_child(b)
	return b


func _orbit() -> void:
	camera.position = look+distance*Vector3(sin(yaw)*cos(pitch),sin(pitch),cos(yaw)*cos(pitch))
	camera.look_at(look)


func _dust(hit: Dictionary,heavy: bool) -> void:
	var dust := CPUParticles3D.new()
	dust.amount = 36 if heavy else 12
	dust.lifetime = 0.43
	dust.explosiveness = 1.0
	dust.one_shot = true
	dust.position = hit.point
	dust.direction = hit.normal+Vector3.UP*0.48
	dust.spread = 54
	dust.gravity = Vector3.DOWN*6.0
	dust.initial_velocity_min = 0.48
	dust.initial_velocity_max = 1.7
	dust.scale_amount_min = 0.003
	dust.scale_amount_max = 0.024
	dust.mesh = BoxMesh.new()
	dust.mesh.size = Vector3.ONE
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color("c5ab90")
	dust.material_override = mat
	dust.finished.connect(dust.queue_free)
	add_child(dust)
	dust.emitting = true
