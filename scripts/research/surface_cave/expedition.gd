extends Node3D
const Terrain = preload("res://scripts/research/surface_cave/terrain.gd")
const Field = preload("res://scripts/research/surface_cave/lab_earth_field.gd")
const MINT := Color("9debd4")
const Materials = Field.Materials
const WORLD := "res://scenes/research/surface_cave/earth_cave.tscn"
const TRIAL := "res://scenes/research/surface_cave/roof_trial.tscn"
const SAVE_PATH := "user://earth_cave_fragments_v4.bin"
const SUPPORT_PATH := "user://earth_cave_support_v3.bin"
const GRAVITIES := [9.80665, 1.62, 0.001, 0.0]
const MODES := ["Земля", "Луна", "Астероид", "Невесомость"]
var gravity_label: Label
var scene_title: Label
var inventory_title: Label
const PREVIOUS_PATH := "user://earth_cave_materials_v2.bin"
const LEGACY_PATH := "user://earth_cave_quarter_v1.bin"
@export var gallery := false
var terrain := Terrain.new()
var player := preload("res://scripts/research/surface_cave/explorer.gd").new()
var eye := player.eye
var lamp := SpotLight3D.new()
var inventory: Label
var selection: Label
var selected := ""
var cargo: PanelContainer
var rows := {}
var displayed_revision := -1
var work_bar: ProgressBar
var hint: Label
var reticle: Label
var info: Label
var grid_info: Label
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
var last_fill := false
var storage_path := ""


func _build_terrain() -> bool:
	# Scripted fixtures opt into a private file. Only the playable scene
	# connects to the player's local save.
	if scene_file_path == WORLD and not gallery:
		storage_path = SAVE_PATH
	var legacy := PREVIOUS_PATH if FileAccess.file_exists(PREVIOUS_PATH) else LEGACY_PATH
	if FileAccess.file_exists(SUPPORT_PATH):
		legacy = SUPPORT_PATH
	return terrain.build(0, storage_path, legacy if storage_path == SAVE_PATH else "", gallery)


func _ready() -> void:
	add_child(terrain)
	terrain.name = "EditableEarth"
	if not _build_terrain():
		push_error("Cave terrain generation failed")
		return
	_lighting()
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
	terrain.cancel_tool()
	player.position = Terrain.Gallery.START if gallery else Field.SPAWN
	terrain.follow(player.position)
	player.rotation.y = 0
	eye.rotation.x = -0.12 if gallery else 0.075
	player.reset_motion()
	action = 0
	jumping = false


func _unhandled_input(event: InputEvent) -> void:
	if not active:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		var code: int = event.physical_keycode if event.physical_keycode else event.keycode
		match code:
			KEY_L:
				terrain.cancel_tool()
				get_tree().change_scene_to_file("res://scenes/research/surface_cave/earth_landscape.tscn")
			KEY_ESCAPE:
				captured = not captured
				Input.mouse_mode = Input.MOUSE_MODE_CAPTURED if captured else Input.MOUSE_MODE_VISIBLE
				action = 0
				jumping = false
			KEY_4, KEY_5, KEY_6, KEY_7:
				if not terrain.tool:
					terrain.set_gravity(GRAVITIES[code - KEY_4], player.position)
					notice_left = 0.0
			KEY_T: action = 3 if captured and not terrain.tool else 0
			KEY_1, KEY_2, KEY_3:
				if gallery and not terrain.tool:
					respawn()
					if code == KEY_2:
						player.rotation.y = 0.68
						eye.rotation.x = -0.29
					elif code == KEY_3:
						player.rotation.y = -0.22
						eye.rotation.x = 0.195
					notice_left = 0.0
			KEY_R:
				if gallery:
					terrain.cancel_tool()
					get_tree().change_scene_to_file(WORLD)
				else:
					respawn()
			KEY_G:
				terrain.cancel_tool()
				get_tree().change_scene_to_file(TRIAL)
			KEY_C: action = 2 if captured else 0
			KEY_F: lamp.visible = not lamp.visible
			KEY_I: cargo.visible = not cargo.visible
			KEY_TAB:
				var choices := [""]
				for id in terrain.field.palette:
					if terrain.field.inventory.has(id):
						choices.append(id)
				selected = choices[(choices.find(selected) + 1) % choices.size()]
				displayed_revision = -1
			KEY_F3: grid_info.visible = not grid_info.visible
			KEY_F5:
				terrain.cancel_tool()
				if event.shift_pressed and not terrain.save_path.is_empty():
					if not Field.Store.write(terrain.save_path, terrain.field.noise.seed, 0, 0, {}):
						terrain.save_error = true
						return
					terrain.save_path = ""
				get_tree().reload_current_scene()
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
	lamp.light_energy = 4.0 if gallery else lerpf(6.0, 0.25, smoothstep(2.0, 10.0, player.position.z))
	hit = aim()
	cooldown = maxf(0, cooldown - delta)
	if terrain.tool:
		var completed := terrain.finish_tool(player.position, true, delta)
		if not completed.is_empty():
			_report(completed)
	elif captured and cooldown <= 0.0:
		if action == 0 and Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
			action = 1
		if action == 0 and Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT):
			action = -1
		if action != 0:
			var immediate := use_tool(action < 0, true, action == 2, action == 3)
			if not immediate.is_empty():
				_report(immediate)
			cooldown = 0.25
			action = 0
	_update_hud(delta)


func _report(result: Dictionary) -> void:
	last_edit = result
	if result.has("error"):
		notice = result.error
		notice_left = 1.15
		return
	if result.has("reload"):
		notice = "Смена гравитации"
	elif result.has("impact"):
		notice = "Удар по своду"
	elif result.has("compaction"):
		var c: Dictionary = result.compaction
		notice = "Уплотнено   %.2f кг\nОбъём уменьшился на %.3f м³   •   %.1f кДж" % [
			c.mass_kg, c.volume_loss_m3, c.work_j / 1000.0]
	else:
		notice = "Засыпано" if last_fill else "Добыто"
	for id in terrain.field.palette:
		if result.materials.has(id):
			notice += "\n%s    %s" % [Materials.TYPES[id].label, _quantity(id, result.materials[id])]
	if not last_fill and not result.has("compaction") and not result.has("impact") and not result.has("reload"):
		notice += "\n%.1f МДж    %.2f с" % [result.mining.consumed_energy_j / 1e6, result.mining.duration_s]
	if result.support.get("mass_kg", 0.0) > 0:
		notice += "\nОтделилось   %.1f кг   •   глыб %d" % [
			result.support.mass_kg, result.support.get("pieces", 0)]
	elif result.support.get("deferred", false):
		notice += "\nСвод у границы области расчёта"
	elif result.support.get("compiled", 0) > 0:
		notice += "\nСвод держится   •   пик нагрузки %.0f %%" % (result.support.risk * 100.0)
	if result.support.get("deflection", 0.0) > 0 and result.support.mass_kg == 0:
		notice += "\nПрогиб %.1f мм   •   трещины %.0f %%" % [
			result.support.deflection * 1000.0, result.support.peak_damage * 100.0]
	if not result.motion.paths.is_empty():
		notice += "\nОсыпалось    %.3f м³" % (result.motion.paths.size() * Field.CELL_VOLUME)
	notice_left = 3.5
	print("CAVE_TRANSFER ", result.revision, " ", notice.replace("\n", " | "))


func _quantity(id: String, count: int) -> String:
	return "%.3f м³    %.2f кг" % [count * Field.CELL_VOLUME, Materials.mass_kg(id, count, Field.CELL_VOLUME)]


func walk(input: Vector2, delta: float) -> void:
	player.walk(input, delta, terrain.field.gravity, jumping, Input.is_physical_key_pressed(KEY_SHIFT), captured)
	jumping = false
	terrain.follow(player.position, is_physics_processing())
	if player.position.y < -10.0:
		respawn()
		notice = "Возврат ко входу"
		notice_left = 1.6


func aim() -> Dictionary:
	var a := eye.global_position
	var b := a - eye.global_basis.z * Field.REACH
	return get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(a, b, 1))


func use_tool(fill: bool, background := false, compact := false, strike := false) -> Dictionary:
	last_fill = fill
	return terrain.start_tool(aim(), player.position, fill, background, selected, compact, strike)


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
	gravity_label = _label(canvas, Vector2.ZERO, Vector2(36, 27), 830, 16, MINT)
	scene_title = _label(canvas, Vector2.ZERO, Vector2(36, 52), 550, 28, Color.WHITE)
	scene_title.text = "Испытание свода" if gallery else "Пещера в склоне    ·    L  ландшафт"
	inventory_title = _label(canvas, Vector2.RIGHT, Vector2(-500, 27), 465, 16, MINT)
	inventory_title.text = "I    /    ЗАПАС МАТЕРИАЛОВ"
	grid_info = _label(canvas, Vector2.ZERO, Vector2(36, 91), 610, 18, MINT)
	grid_info.visible = true
	inventory = _label(canvas, Vector2.RIGHT, Vector2(-600, 50), 565, 27, Color.WHITE)
	selection = _label(canvas, Vector2.RIGHT, Vector2(-500, 91), 465, 18, MINT)
	if gallery:
		_label(canvas, Vector2.ZERO, Vector2(36, 121), 920, 17, Color.WHITE).text = (
			"1  ЛКМ   подкоп     •     2  C   трамбовка     •     3  T   удар по своду     •     G   повторить")
	_cargo_panel(canvas)
	reticle = _label(canvas, Vector2(0.5, 0.5), Vector2(-20, -19), 40, 26, Color.WHITE)
	hint = _label(canvas, Vector2(0.5, 0.5), Vector2(-330, 27), 660, 20, Color.WHITE)
	work_bar = ProgressBar.new()
	canvas.add_child(work_bar)
	work_bar.set_anchors_preset(Control.PRESET_CENTER)
	work_bar.offset_left = -145
	work_bar.offset_right = 145
	work_bar.offset_top = 63
	work_bar.offset_bottom = 70
	work_bar.show_percentage = false
	work_bar.max_value = 1.0
	work_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var fill_style := StyleBoxFlat.new()
	fill_style.bg_color = MINT
	work_bar.add_theme_stylebox_override("fill", fill_style)
	work_bar.hide()
	info = _label(canvas, Vector2(0.5, 1.0), Vector2(-740, -54), 1480, 18, Color.WHITE)


func _cargo_panel(canvas: CanvasLayer) -> void:
	cargo = PanelContainer.new()
	canvas.add_child(cargo)
	cargo.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	cargo.offset_left = -480
	cargo.offset_right = -35
	cargo.offset_top = 135
	var background := StyleBoxFlat.new()
	background.bg_color = Color(0.018, 0.034, 0.045, 0.88)
	background.set_content_margin_all(20)
	background.set_corner_radius_all(8)
	cargo.add_theme_stylebox_override("panel", background)
	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", 14)
	grid.add_theme_constant_override("v_separation", 10)
	cargo.add_child(grid)
	for id in terrain.field.palette:
		var chip := ColorRect.new()
		var color: Color = Materials.TYPES[id].tint
		chip.color = Color(color.r, color.g, color.b).linear_to_srgb()
		chip.custom_minimum_size = Vector2(14, 14)
		chip.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		grid.add_child(chip)
		var title := Label.new()
		title.text = Materials.TYPES[id].label
		title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		grid.add_child(title)
		var number := Label.new()
		number.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		grid.add_child(number)
		rows[id] = [title, number]
	# With a captured cursor, HUD controls must never consume tool clicks.
	cargo.mouse_filter = Control.MOUSE_FILTER_IGNORE
	grid.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for child in grid.get_children():
		child.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cargo.hide()


func _update_inventory() -> void:
	var field := terrain.field
	if displayed_revision == field.revision:
		return
	displayed_revision = field.revision
	inventory.text = "%.3f м³   /   %.2f кг" % [
		field.stock * Field.CELL_VOLUME, Materials.total_kg(field.inventory, Field.CELL_VOLUME)]
	selection.text = "Tab   Засыпка   /   " + ("Авто" if selected == "" else Materials.TYPES[selected].label)
	for id in rows:
		var count: int = field.inventory.get(id, 0)
		rows[id][0].modulate = MINT if id == selected else Color.WHITE
		rows[id][1].text = _quantity(id, count) if count else "—"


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
	_update_inventory()
	if grid_info.visible:
		var target: Vector3 = hit.get("position", player.position)
		var grid := (target - Field.ORIGIN) / (Field.TILE * Field.STEP)
		var coarse := terrain.proxies.has(Vector2i(floori(grid.x), floori(grid.z)))
		var detail := terrain.field.cells.has(Vector3i(((target - Field.ORIGIN) / Field.STEP).floor()))
		var mode := "Поверхность 2 м" if coarse else ("Объём 0,25 м" if detail else "Объём 0,5 м")
		grid_info.text = "%s   X %.2f   Z %.2f   •   %s   •   Центр %.0f / %.0f" % [
			"Игрок" if hit.is_empty() else "Прицел", target.x, target.z,
			mode, terrain.field.center.x, terrain.field.center.z]
	var g := terrain.field.gravity
	var travel := "Shift  тормоз    Пробел  вверх" if g < 0.01 else "Shift  бег    Пробел  прыжок"
	info.text = "WASD    %s    ЛКМ  копать    ПКМ  засыпать    C  уплотнить    Tab  порода    I  запас    G  свод    R  вход    F  свет    F5  загрузить    Esc  курсор" % travel
	var idx := GRAVITIES.find(g)
	var title: String = MODES[idx] if idx >= 0 else "Местная"
	gravity_label.text = "%s   /   %.4f м/с²     •     4 Земля    5 Луна    6 Астероид    7 Невесомость" % [title, g]
	if g < 0.01:
		grid_info.text = "Пробел  вверх    Ctrl  вниз    Shift  тормоз    •    Глыб %d" % terrain.bodies.size()
	notice_left -= delta
	reticle.text = "·" if hit.is_empty() else "+"
	reticle.modulate = Color.WHITE if hit.is_empty() else MINT
	hint.text = notice if notice_left > 0 else ""
	work_bar.visible = terrain.tool != null and captured and not terrain.save_error
	if work_bar.visible:
		work_bar.value = terrain.progress
		hint.text = terrain.activity
	elif notice_left <= 0 and not hit.is_empty() and not terrain.tool:
		var sample: Vector3 = hit.position - hit.normal * (Field.FINE * 0.65)
		var q := Vector3i(((sample - Field.ORIGIN) / Field.FINE).round())
		if hit.collider is Terrain.Rock:
			hint.text = "Глыба   %.1f кг    •    ЛКМ разобрать" % hit.collider.mass
		elif terrain.field.fine_value(q) < 0:
			var id := terrain.field.material_at(q)
			var hardness: float = terrain.field.profiles[id].hardness_pa / 1e6
			var name_text: String = Materials.TYPES[id].label
			if terrain.field.packing.has(q):
				name_text += "   •   уплотнено"
				hardness = Materials.packed_hardness(id, terrain.field.profiles) / 1e6
			hint.text = "%s    %.2f МПа" % [name_text, hardness]
	if terrain.save_error:
		hint.text = "Сохранение недоступно. Изменения остаются в памяти"
	elif not captured:
		hint.text = "Щёлкните, чтобы вернуться в игру"
