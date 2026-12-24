extends "res://scripts/research/surface_cave/expedition.gd"
const Land = preload("res://scripts/research/surface_cave/landscape_field.gd")
const MAX_SEED := 999999999
@export var local_seed := 20260726
var overview := Camera3D.new()
var azimuth := 0.42
var elevation := 0.56
var distance := 43.0
var typing := false
var digits := ""
var next_seed := 0
var loader := Thread.new()
var replacement: Terrain
var save_folder := "user://"


func _slot(number: int) -> String:
	return save_folder.path_join("earth_landscape_v1_%d.bin" % number) if save_folder != "" else ""


func _build_terrain() -> bool:
	terrain.field = Land.new()
	terrain.landscape = true
	return terrain.build(local_seed, _slot(local_seed))


func _ready() -> void:
	super._ready()
	if not active:
		return
	add_child(overview)
	overview.fov = 53
	overview.near = 0.2
	_orbit()
	_view(true)
	_update_hud(0.0)
	print("EARTH_LANDSCAPE_READY seed=", local_seed, " rocks=", terrain.bodies.size())


func respawn() -> void:
	super.respawn()
	var p := Field.SPAWN
	var i := roundi((p.x - Field.ORIGIN.x) / Field.STEP)
	var j := roundi((p.z - Field.ORIGIN.z) / Field.STEP)
	player.position.y = terrain.field.tops[i + j * Field.ROW] + 0.85


func _orbit() -> void:
	var target := Vector3(0, 2.0, 0)
	overview.position = target + Vector3(sin(azimuth) * cos(elevation), sin(elevation),
		cos(azimuth) * cos(elevation)) * distance
	overview.look_at(target)


func _view(wide: bool) -> void:
	displayed_revision = -1
	action = 0
	jumping = false
	if wide:
		overview.make_current()
	else:
		eye.make_current()
	lamp.visible = false
	hit = {}
	reticle.visible = not wide
	notice_left = 0


func request_seed(number: int) -> void:
	if number == local_seed or loader.is_started() or number < 0 or number > MAX_SEED:
		return
	_rebuild(number, Land.new())


func _rebuild(number: int, source: Field) -> void:
	terrain.cancel_tool()
	action = 0
	jumping = false
	next_seed = number
	replacement = Terrain.new()
	replacement.landscape = true
	replacement.field = source
	# Only the detached field and CPU mesh buffers are built off-tree.
	var prepare := replacement.prepare_build.bind(number, _slot(number))
	if loader.start(prepare) != OK:
		_swap(prepare.call())


func _swap(job) -> void:
	if not job:
		replacement.free()
		replacement = null
		notice = "Не удалось построить участок"
		notice_left = 3
		return
	var wide := overview.current
	remove_child(terrain)
	terrain.queue_free()
	terrain = replacement
	replacement = null
	terrain.name = "EditableEarth"
	add_child(terrain)
	terrain.install_build(job)
	local_seed = next_seed
	displayed_revision = -1
	selected = ""
	cargo.hide()
	last_edit = {}
	respawn()
	_view(wide)
	print("EARTH_LANDSCAPE_READY seed=", local_seed, " rocks=", terrain.bodies.size())


func _exit_tree() -> void:
	if loader.is_started():
		loader.wait_to_finish()
	if replacement:
		replacement.free()


func _unhandled_input(event: InputEvent) -> void:
	if not active or loader.is_started():
		return
	if event is InputEventKey and event.pressed and not event.echo:
		var key: int = event.physical_keycode if event.physical_keycode else event.keycode
		if typing:
			if key == KEY_ESCAPE:
				typing = false
			elif key == KEY_ENTER or key == KEY_KP_ENTER:
				typing = false
				if not digits.is_empty():
					request_seed(digits.to_int())
			elif key == KEY_BACKSPACE:
				digits = digits.left(-1)
			elif digits.length() < 9:
				if key >= KEY_0 and key <= KEY_9:
					digits += str(key - KEY_0)
				elif key >= KEY_KP_0 and key <= KEY_KP_9:
					digits += str(key - KEY_KP_0)
			return
		match key:
			KEY_ENTER, KEY_KP_ENTER:
				typing = true
				digits = ""
				action = 0
				return
			KEY_N, KEY_P:
				request_seed(posmod(local_seed + (1 if key == KEY_N else -1), MAX_SEED + 1))
				return
			KEY_V:
				_view(not overview.current)
				return
			KEY_L:
				terrain.cancel_tool()
				get_tree().change_scene_to_file(WORLD)
				return
			KEY_F5, KEY_G:
				return
			KEY_R:
				respawn()
				_view(false)
				return
	if typing:
		return
	if overview.current:
		if event is InputEventMouseMotion and captured and event.button_mask & MOUSE_BUTTON_MASK_LEFT:
			azimuth -= event.relative.x * 0.003
			elevation = clampf(elevation + event.relative.y * 0.003, 0.32, 1.49)
			_orbit()
		elif event is InputEventMouseButton and event.pressed and captured:
			if event.button_index == MOUSE_BUTTON_WHEEL_UP:
				distance = maxf(23.0, distance - 2.0)
			elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
				distance = minf(52.0, distance + 2.0)
			_orbit()
		elif (event is InputEventKey and event.keycode == KEY_ESCAPE) or (event is InputEventMouseButton and not captured):
			super._unhandled_input(event)
		return
	super._unhandled_input(event)


func _physics_process(delta: float) -> void:
	if not active:
		return
	if loader.is_started() and not loader.is_alive():
		_swap(loader.wait_to_finish())
	if loader.is_started() or typing or overview.current:
		if terrain.tool:
			var completed := terrain.finish_tool(player.position, true, delta)
			if not completed.is_empty():
				_report(completed)
		_update_hud(delta)
		return
	super._physics_process(delta)


func _update_hud(delta: float) -> void:
	super._update_hud(delta)
	var wide := overview.current
	scene_title.text = "Скалы Земли    /    Сид %d" % local_seed
	gravity_label.text = "EARTH    /    45° С. Ш.    35° В. Д.     •     %d глыб    •    %.2f м/с²" % [terrain.bodies.size(), terrain.field.gravity]
	grid_info.visible = not wide
	if wide:
		inventory.text = "N  следующий    P  предыдущий"
		selection.text = "Enter   Ввести сид"
		info.text = "ЛКМ   вращение       Колесо   масштаб       V   прогулка       L   пещера       Esc   курсор"
	else:
		info.text = "WASD   ходьба     Shift   бег     ЛКМ   копать     ПКМ   засыпать     R   старт     V   обзор     N / P   сид     Enter   ввод     L   пещера"
	if typing:
		hint.text = "Сид   %s▏    Enter   применить     Esc   отмена" % digits
	if loader.is_started():
		hint.text = "Формируется участок   ·   %d" % next_seed
