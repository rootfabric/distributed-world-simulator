extends Node3D
const Terrain = preload("res://scripts/research/surface_cave/terrain.gd")
const Field = preload("res://scripts/research/surface_cave/earth_field.gd")
const MINT := Color("9debd4")
var terrain := Terrain.new()
var player := CharacterBody3D.new()
var eye := Camera3D.new()
var lamp := SpotLight3D.new()
var inventory: Label
var hint: Label
var reticle: Label
var info: Label
var notice := ""
var notice_left := 0.0
var action := 0
var cooldown := 0.0
var active := false
var jumping := false
var movement := Vector2.ZERO
var captured := true
var hit := {}
var last_edit := {}


func _ready() -> void:
	add_child(terrain)
	terrain.name = "EditableEarth"
	if not terrain.build():
		push_error("Cave terrain generation failed")
		return
	_lighting()
	player.name = "Explorer"
	var collider := CollisionShape3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.34
	capsule.height = 1.8
	collider.shape = capsule
	collider.position.y = 0.9
	player.add_child(collider)
	player.floor_snap_length = 0.32
	player.floor_max_angle = deg_to_rad(51)
	player.collision_layer = 2
	player.collision_mask = 1
	eye.position.y = 1.55
	eye.near = 0.055
	eye.fov = 70.0
	player.add_child(eye)
	eye.add_child(lamp)
	lamp.position = Vector3(0.08, -0.10, 0)
	lamp.light_color = Color("ffe1b3")
	lamp.light_energy = 2.8
	lamp.spot_range = 19.0
	lamp.spot_angle = 41
	lamp.spot_attenuation = 1.3
	lamp.shadow_enabled = false
	add_child(player)
	eye.current = true
	_hud()
	respawn()
	active = true
	if DisplayServer.get_name() != "headless":
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	print("SURFACE_CAVE_READY samples=", terrain.field.cave_samples, " tiles=", terrain.tiles.size())


func _lighting() -> void:
	var env := Environment.new()
	var sky := Sky.new()
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color("224972")
	sky_mat.sky_horizon_color = Color("f2d7b8")
	sky_mat.sky_curve = 0.25
	sky_mat.ground_horizon_color = Color("eed1ae")
	sky.sky_material = sky_mat
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("c4d5e6")
	env.ambient_light_energy = 0.53
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.fog_enabled = true
	env.fog_light_color = Color("c8d5db")
	env.fog_density = 0.001
	var world := WorldEnvironment.new()
	world.environment = env
	add_child(world)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-42, 34, 0)
	sun.light_color = Color("ffe2b9")
	sun.light_energy = 1.4
	sun.shadow_enabled = true
	sun.shadow_bias = 0.18
	sun.shadow_normal_bias = 2.0
	sun.directional_shadow_max_distance = 54
	add_child(sun)


func respawn() -> void:
	player.position = Field.SPAWN
	player.rotation.y = 0
	eye.rotation.x = 0.075
	player.velocity = Vector3.ZERO
	player.reset_physics_interpolation()
	action = 0
	jumping = false


func _unhandled_input(event: InputEvent) -> void:
	if not active:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		var code: int = event.physical_keycode if event.physical_keycode else event.keycode
		match code:
			KEY_ESCAPE:
				captured = not captured
				Input.mouse_mode = Input.MOUSE_MODE_CAPTURED if captured else Input.MOUSE_MODE_VISIBLE
				action = 0
				jumping = false
			KEY_R: respawn()
			KEY_F: lamp.visible = not lamp.visible
			KEY_F5: get_tree().reload_current_scene()
			KEY_SPACE: jumping = captured
			KEY_E: action = 1 if captured else 0
			KEY_Q: action = -1 if captured else 0
	if event is InputEventMouseMotion and captured:
		player.rotate_y(-event.relative.x * 0.0024)
		eye.rotation.x = clampf(eye.rotation.x - event.relative.y * 0.0024, -1.53, 1.53)
	if event is InputEventMouseButton and event.pressed:
		if not captured:
			captured = true
			cooldown = 0.3
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		elif event.button_index == MOUSE_BUTTON_LEFT:
			action = 1
		elif event.button_index == MOUSE_BUTTON_RIGHT:
			action = -1


func _physics_process(delta: float) -> void:
	if not active:
		return
	var dx := int(Input.is_physical_key_pressed(KEY_D)) - int(Input.is_physical_key_pressed(KEY_A))
	var dz := int(Input.is_physical_key_pressed(KEY_S)) - int(Input.is_physical_key_pressed(KEY_W))
	movement = Vector2(dx, dz).normalized() if captured else Vector2.ZERO
	walk(movement, delta)
	lamp.light_energy = lerpf(6.0, 0.25, smoothstep(2.0, 10.0, player.position.z))
	hit = aim()
	cooldown = maxf(0, cooldown - delta)
	if captured and cooldown <= 0.0:
		if action == 0 and Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
			action = 1
		if action == 0 and Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT):
			action = -1
		if action != 0:
			last_edit = use_tool(action < 0)
			if last_edit.has("error"):
				notice = last_edit.error
			else:
				notice = ("Засыпано" if action < 0 else "Добыто") + "   %.3f м³" % (last_edit.changed * Field.CELL_VOLUME)
			notice_left = 1.15
			cooldown = 0.25
			action = 0
	_update_hud(delta)


func walk(input: Vector2, delta: float) -> void:
	var direction := player.basis * Vector3(input.x, 0.0, input.y)
	player.velocity.x = direction.x * 4.1
	player.velocity.z = direction.z * 4.1
	player.velocity.y -= terrain.field.gravity * delta
	if jumping and player.is_on_floor():
		player.velocity.y = 5.1
	jumping = false
	player.move_and_slide()
	if player.position.y < -10.0 or maxf(absf(player.position.x), absf(player.position.z)) > 15.4:
		respawn()
		notice = "Граница участка  •  Возврат ко входу"
		notice_left = 1.6


func aim() -> Dictionary:
	var a := eye.global_position
	var b := a - eye.global_basis.z * Field.REACH
	return get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(a, b, 1))


func use_tool(fill: bool) -> Dictionary:
	var target := aim()
	if target.is_empty():
		return {"error": "Подойдите ближе к поверхности"}
	var result := terrain.field.edit(target.position, target.normal, player.position, fill)
	for tile in result.get("tiles", []):
		terrain.rebuild(tile)
	return result


func _label(canvas: CanvasLayer, anchor: Vector2, offset: Vector2, width: int, size_px: int, color: Color) -> Label:
	var label := Label.new()
	canvas.add_child(label)
	label.anchor_left = anchor.x
	label.anchor_top = anchor.y
	label.anchor_right = anchor.x
	label.anchor_bottom = anchor.y
	label.position = offset + get_viewport().get_visible_rect().size * anchor
	label.size = Vector2(width, 36)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER if anchor.x == 0.5 else (
		HORIZONTAL_ALIGNMENT_RIGHT if anchor.x == 1.0 else HORIZONTAL_ALIGNMENT_LEFT)
	label.add_theme_font_size_override("font_size", size_px)
	label.add_theme_color_override("font_color", color)
	label.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.94))
	label.add_theme_constant_override("shadow_offset_y", 2)
	label.add_theme_constant_override("shadow_outline_size", 4)
	return label


func _hud() -> void:
	var canvas := CanvasLayer.new()
	add_child(canvas)
	_shade(canvas, false)
	_shade(canvas, true)
	_label(canvas, Vector2.ZERO, Vector2(36, 27), 420, 16, MINT).text = "EARTH     /     45° N    35° E"
	_label(canvas, Vector2.ZERO, Vector2(36, 52), 460, 28, Color.WHITE).text = "Пещера в склоне"
	_label(canvas, Vector2.RIGHT, Vector2(-385, 27), 350, 16, MINT).text = "ГРУНТ С СОБОЙ"
	inventory = _label(canvas, Vector2.RIGHT, Vector2(-385, 50), 350, 30, Color.WHITE)
	reticle = _label(canvas, Vector2(0.5, 0.5), Vector2(-20, -19), 40, 26, Color.WHITE)
	hint = _label(canvas, Vector2(0.5, 0.5), Vector2(-330, 27), 660, 17, Color.WHITE)
	info = _label(canvas, Vector2(0.5, 1.0), Vector2(-740, -54), 1480, 18, Color.WHITE)
	info.text = "WASD   движение      Пробел   прыжок      ЛКМ   копать      ПКМ   засыпать      F   фонарь      R   ко входу      F5   заново      Esc   курсор"


func _shade(canvas: CanvasLayer, bottom: bool) -> void:
	var strip := TextureRect.new()
	var fade := GradientTexture2D.new()
	fade.gradient = Gradient.new()
	var ink := Color(0.012, 0.033, 0.042, 0.72)
	var clear := Color(0.012, 0.033, 0.042, 0.0)
	fade.gradient.colors = PackedColorArray([clear, ink] if bottom else [ink, clear])
	fade.fill_to = Vector2.DOWN
	strip.texture = fade
	strip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	canvas.add_child(strip)
	strip.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE if bottom else Control.PRESET_TOP_WIDE)
	if bottom:
		strip.offset_top = -105
	else:
		strip.offset_bottom = 155


func _update_hud(delta: float) -> void:
	inventory.text = "%.3f м³" % (terrain.field.stock * Field.CELL_VOLUME)
	notice_left -= delta
	reticle.text = "·" if hit.is_empty() else "+"
	reticle.modulate = Color.WHITE if hit.is_empty() else MINT
	hint.text = notice if notice_left > 0 else ""
	if not captured:
		hint.text = "Щёлкните, чтобы вернуться в игру"
