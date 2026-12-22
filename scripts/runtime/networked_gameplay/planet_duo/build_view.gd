extends "res://scripts/runtime/networked_gameplay/planet_duo/relay_view.gd"

signal pilot_requested(enabled: bool)

const Rules = preload("res://scripts/runtime/networked_gameplay/planet_duo/build_rules.gd")
const TEAL := "59f5d2"
const WOOD := "c88148"
const TRIM := "453425"
const TILE := "336783"
var touring := false
var first_person := false
var building := true
var selected := 0
var turn := 0
var heading := 0.0
var pitch := -0.38
var _manual := false
var _pending := {}
var _plan := {}
var _reason := ""
var _picked := 0
var _ghost: Node3D
var _preview_key := ""
var _target_tile := Node3D.new()
var _options := []
var _shown_selection := -1
var _latest := {}
var _toolbar: PanelContainer
var _cross := Control.new()
var _mouse := Vector2(-1, -1)
var _hint := Label.new()
var _built := {}


func setup(player: String) -> bool:
	if not super.setup(player):
		return false
	get_window().title = "Сигнал   /   Стройка   /   " + me
	get_window().focus_exited.connect(_unlock)
	# present() follows the already smoothed network pose every render frame.
	# A second physics interpolation would offset the reticle from the aim ray.
	camera.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	camera.near = 0.045
	for x in [-8, 26]:
		_yard(x)
	add_child(_target_tile)
	for i in range(4):
		var side := _node(_target_tile)
		side.rotation.y = i * PI / 2
		_part(side, Vector3(0, 0.125, -0.99), Vector3(1.98, 0.014, 0.025), "f1faffac")
	return true


func _cliff_height(_x: float, z: float, h: float) -> float:
	return 0.7 if z >= -14 and z <= -7 else (minf(h, 4.1) if z > -7 and z <= 8 else h)


func _yard(x: float) -> void:
	var pad := _node(self, Vector3(x, 0, -6))
	_part(pad, Vector3(0, -0.42, 0), Vector3(8.2, 0.77, 8.2), INK)
	for i in range(-3, 4, 2):
		for j in range(-3, 4, 2):
			_part(pad, Vector3(i, -0.025, j), Vector3(1.98, 0.085, 1.98), "658395")
			for dx in [-0.92, 0.92]:
				for dz in [-0.92, 0.92]:
					_part(pad, Vector3(i+dx, 0.02, j+dz), Vector3(0.08, 0.01, 0.08), "b9d1db")
	for side in [-4.03, 4.03]:
		_part(pad, Vector3(side, 0.01, 0), Vector3(0.09, 0.12, 8.1), AMBER)
		_drum(pad, Vector3(side, -2.12, -4), 0.33, 4.2, HULL)
		_drum(pad, Vector3(side, 0.5, -4), 0.09, 1.0, INK)
		_drum(pad, Vector3(side, 1.03, -4), 0.12, 0.18, CYAN)
	_part(pad, Vector3(0, 0.01, -4.03), Vector3(8, 0.12, 0.09), AMBER)


func _structure(plan: Dictionary, tint := "") -> Node3D:
	var obj := _node(self)
	var base := {"piece":plan.piece,"turn":0,"cell":Vector2i(0,1),"deck":false}
	if not Rules.upright(base):
		base.cell = Vector2i.ZERO
	var roof: bool = base.piece == "roof"
	for box in Rules.boxes(base, 0):
		if tint != "":
			_part(obj, box.get_center(), box.size, tint)
		elif Rules.upright(base):
			var boards := maxi(1, roundi(box.size.y / 0.25))
			for i in boards:
				var h := box.size.y / boards
				var c := box.get_center()
				c.y = box.position.y + h * (i + 0.5)
				_part(obj, c, Vector3(box.size.x-0.006, h-0.009, 0.15), WOOD if i % 2 else "d6995f")
		else:
			for i in range(8):
				_part(obj, box.get_center() + Vector3(i * 0.25 - 0.875, 0, 0),
					Vector3(0.244, 0.097, 1.995), TILE if roof else ("a2653b" if i%2 else "b87d4e"))
	if tint != "":
		return obj
	if not Rules.upright(base):
		for s in [-0.92, 0.92]:
			_part(obj, Vector3(0, 2.57 if roof else 0.075, s), Vector3(2, 0.074, 0.09), HULL if roof else TRIM)
		return obj
	for x in [-0.94, 0.94]:
		_part(obj, Vector3(x, 1.25, 0), Vector3(0.115, 2.5, 0.21), TRIM)
		for y in [0.15, 2.32]:
			_part(obj, Vector3(x, y, 0), Vector3(0.13, 0.12, 0.23), HULL)
	_part(obj, Vector3(0, 2.44, 0), Vector3(1.99, 0.12, 0.20), TRIM)
	if base.piece == "window":
		for y in [1.04, 2.07]:
			_part(obj, Vector3(0, y, 0), Vector3(1.53, 0.09, 0.24), "f6ca85")
		for x in [-0.69, 0.69]:
			_part(obj, Vector3(x, 1.55, 0), Vector3(0.076, 1.02, 0.19), TRIM)
	elif base.piece == "door":
		for x in [-0.63, 0.63]:
			_part(obj, Vector3(x, 1.07, 0), Vector3(0.07, 2.14, 0.20), TRIM)
		_part(obj, Vector3(0, 2.17, 0), Vector3(1.35, 0.09, 0.22), TRIM)
		_part(obj, Vector3(0, 2.23, 0), Vector3(0.60, 0.04, 0.19), AMBER)
	return obj


func _sync_items(mine: Dictionary, shift: float) -> void:
	var goods := mine.duplicate()
	goods.placed = []
	super._sync_items(goods, shift)
	var active := {}
	for row in mine.placed:
		var key := "%d/%s/%d" % [row.id, row.kind, row.plan.turn]
		active[key] = true
		if not _built.has(key):
			_built[key] = _structure(row.plan)
		var obj: Node3D = _built[key]
		obj.position = ground(row.pos) + Vector3.RIGHT * (shift if row.deck else 0.0)
		obj.rotation.y = -row.plan.turn * PI / 2.0
	for key in _built.keys():
		if not active.has(key):
			_built[key].queue_free()
			_built.erase(key)


func _workshop_hints(mine: Dictionary, shift: float) -> void:
	super._workshop_hints(mine, shift)
	_site.visible = false


func _unlock() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func set_camera_mode(enabled: bool, capture_mouse := true) -> void:
	first_person = enabled
	avatars[me].set_first_person_mode(enabled)
	if enabled and capture_mouse:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	elif not enabled:
		_unlock()
	_mouse = Vector2(-1,-1)


func _tour_key(key: int) -> void:
	if key == KEY_F:
		_manual = false
		building = false
		pilot_requested.emit(true)
	elif key in [KEY_SPACE, KEY_W, KEY_A, KEY_S, KEY_D, KEY_V, KEY_B, KEY_Q, KEY_E,
			KEY_C, KEY_G, KEY_T, KEY_ENTER, KEY_X, KEY_Z] or (key >= KEY_1 and key <= KEY_5):
		pilot_requested.emit(false)


func _input(event: InputEvent) -> void:
	super._input(event)
	if event is InputEventKey and event.pressed and not event.echo:
		var key: int = event.physical_keycode
		if touring:
			_tour_key(key)
		if key == KEY_V:
			set_camera_mode(not first_person)
			_manual = true
		elif key == KEY_ESCAPE:
			_unlock()
		elif key == KEY_B:
			building = not building
			_manual = true
		elif key >= KEY_1 and key <= KEY_5:
			selected = key - KEY_1
			building = true
			_manual = true
		elif key == KEY_Z:
			turn = (turn + 1) % 4
		elif key == KEY_X and building:
			_queue(true)
	elif event is InputEventMouseMotion:
		if not first_person:
			_mouse = event.position
		elif Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
			heading -= event.relative.x * 0.0026
			pitch = clampf(pitch - event.relative.y * 0.0026, -1.49, 1.39)
	elif event is InputEventMouseButton and event.pressed:
		if first_person and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
			if event.button_index == MOUSE_BUTTON_LEFT:
				Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
			return
		if not building:
			return
		if event.button_index in [MOUSE_BUTTON_WHEEL_DOWN, MOUSE_BUTTON_WHEEL_UP]:
			turn = posmod(turn + (1 if event.button_index == MOUSE_BUTTON_WHEEL_UP else -1), 4)
		elif event.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]:
			if not first_person:
				for i in _options.size():
					if _options[i].get_global_rect().has_point(event.position):
						selected = i
						_manual = true
						return
				var height := get_viewport().get_visible_rect().size.y
				if event.position.y < 50 or event.position.y > height - 99:
					return
				_mouse = event.position
			_queue(event.button_index == MOUSE_BUTTON_RIGHT)


func _queue(removing: bool) -> void:
	if _latest.is_empty():
		return
	_aim(_latest)
	if removing and _picked != 0:
		_pending = {"action":"remove","spec":{"id":_picked}}
	elif not removing and _reason == "" and not _plan.is_empty():
		_pending = {"action":"build","spec":_plan.duplicate()}


func consume_placement() -> Dictionary:
	var msg := _pending
	_pending = {}
	return msg


func take_manual() -> bool:
	var value := _manual
	_manual = false
	return value


func read_axis() -> Vector2:
	var axis := super.read_axis()
	return axis.rotated(-heading) if first_person else axis


func _overlay() -> void:
	var previous := hud.get_parent()
	previous.remove_child(hud)
	previous.queue_free()
	var top := _bar(true, 10, 36)
	top.add_child(hud)
	hud.modulate = COLORS[me]
	top.add_child(_stock)
	_stock.modulate = Color("ffe5a7")
	top.add_child(_status)
	var line := _bar(false, 9, 32)
	_hotkeys.add_theme_font_size_override("font_size", 14)
	line.add_child(_hotkeys)
	var tray := _bar(false, 46, 40)
	_toolbar = tray.get_parent()
	tray.add_theme_constant_override("separation", 9)
	for i in Rules.PARTS.size():
		var option := Label.new()
		option.custom_minimum_size = Vector2(111, 31)
		option.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		option.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		option.text = "%d   %s" % [i + 1, Rules.LABELS[i]]
		option.add_theme_font_size_override("font_size", 15)
		option.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		option.mouse_filter = Control.MOUSE_FILTER_STOP
		_options.append(option)
		tray.add_child(option)
	_hint.add_theme_font_size_override("font_size", 14)
	tray.add_child(_hint)
	var box := _bar(true, 50, 27)
	_task_tab = box.get_parent()
	_task_tab.anchor_right = 0
	_task_tab.offset_right = 10
	_notice.add_theme_font_size_override("font_size", 14)
	box.add_child(_notice)
	_task.add_theme_font_size_override("font_size", 14)
	_task.modulate = Color("ffca89")
	box.add_child(_task)
	add_child(_cross)
	_cross.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	_cross.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for pos in [Vector2.LEFT,Vector2.RIGHT,Vector2.UP,Vector2.DOWN]:
		for stroke in [true, false]:
			var tick := ColorRect.new()
			_cross.add_child(tick)
			tick.size = Vector2.ONE * (4 if stroke else 2) + pos.abs() * 5
			tick.position = pos * 7 - tick.size / 2
			tick.color = Color(INK) if stroke else Color.WHITE


func _update_hud(_mine: Dictionary, _partner: Dictionary, _auto_run: bool) -> void:
	# Draw the toolbar once the camera and the projected build site agree.
	pass


func _refresh_hud(mine: Dictionary, partner: Dictionary, auto_run: bool) -> void:
	hud.text = "СИГНАЛ    /    %s · %s    %s" % [me, mine.owner, "АВТО" if auto_run else ""]
	if touring:
		hud.text = "%s  ·  %s     %s" % [me, mine.owner, "АВТО" if auto_run else "ВРУЧНУЮ"]
	_stock.text = "Материалы  %d      Комплекты  %d" % [mine.scrap, mine.kits]
	_status.text = "V   " + ("От третьего лица" if first_person else "От первого лица")
	_toolbar.visible = building
	_cross.visible = first_person
	if _shown_selection != selected:
		_shown_selection = selected
		for i in _options.size():
			var option: Label = _options[i]
			var style := StyleBoxFlat.new()
			style.bg_color = Color(TEAL if i == selected else "213b50")
			style.set_corner_radius_all(4)
			option.add_theme_stylebox_override("normal", style)
			option.add_theme_color_override("font_color", Color(INK) if i == selected else Color.WHITE)
	_hint.text = "Z   %d°" % (turn * 90)
	_hotkeys.text = "WASD  ход    ЛКМ  собрать    ПКМ  снять    Z  поворот    B  выйти    Esc  курсор" if building else (
		"WASD  ход    B  стройка    Q  взять / бросить    C  крафт    G  отдать    T  паром    E  груз    F  авто")
	if touring and auto_run:
		_hotkeys.text = "Пробел или WASD   взять управление        V   камера        B   стройка"
	elif touring and building:
		_hotkeys.text = "WASD  ход    ЛКМ  поставить    ПКМ  снять    Z  поворот    B  выйти    F  авто"
	_notice.modulate = Color("fff0c1")
	if not mine.get("partner_online", partner.get("online", false)):
		_notice.text = "Напарник вышел    R  вернуть"
	elif partner.is_empty() and touring and auto_run and mine.owner == "C" and mine.phase == "LOAD" and not mine.get("sail_ready", false):
		_notice.text = "Ждём посадки напарника"
	elif partner.is_empty() and not building and mine.notice.is_empty():
		_notice.text = "Напарник вне видимости"
	elif first_person and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED and not OS.has_environment("DWS_CLUSTER_DIR"):
		_notice.text = "ЛКМ  вернуть управление мышью"
	elif building and _reason != "" and _reason != "Место занято":
		_notice.text = _reason
	elif not mine.notice.is_empty():
		_notice.text = mine.notice
	elif not building:
		_notice.text = _objective(mine)
	elif _reason != "":
		_notice.text = _reason
	else:
		_notice.text = "%s    /    %s" % [Rules.LABELS[selected], "1 комплект" if mine.kits else "2 материала"]
		_notice.modulate = Color(TEAL)
	_task_tab.reset_size()


func _aim(states: Dictionary) -> void:
	var mine: Dictionary = states[me]
	var deck: bool = mine.owner == "C"
	var ship_x := _ship.position.x
	var size := get_viewport().get_visible_rect().size
	var pixel := size / 2 if first_person else _mouse
	if pixel.x < 0 or pixel.x > size.x or pixel.y < 50 or pixel.y > size.y - 99:
		pixel = Vector2(size.x * 0.5, size.y * 0.45)
	var start := camera.project_ray_origin(pixel)
	var ray := camera.project_ray_normal(pixel)
	# Only the current frame is editable. A distant deck piece may be
	# visible even when the ferry itself is outside the observer's range.
	var editable: Array = mine.placed.filter(func(row): return row.deck == deck)
	_picked = Rules.pick(editable, ship_x, start, ray)
	_task.text = ""
	if _picked != 0 and building:
		for row in mine.placed:
			if row.id == _picked:
				_task.text = "ПКМ  снять · " + Rules.LABELS[Rules.PARTS.find(row.kind)]
				break
	var target := start + ray * (start.y / maxf(-ray.y, 0.001))
	var point := Vector2(target.x, target.z)
	if deck:
		point.x -= ship_x
	var cell := Rules.tile(point)
	_plan = {"cell":cell, "turn":turn, "deck":deck, "piece":Rules.PARTS[selected]}
	var bodies := states.values().map(func(actor): return actor.pos)
	_reason = Rules.check(_plan, mine.placed, mine.pos, deck, mine.ship_x, bodies)
	# A support on the opposite edge can be one metre beyond the roof's
	# centre. Let the workshop check it without revealing a hidden wall.
	if _reason == Rules.NEEDS_SUPPORT and mine.pos.distance_to(Rules.centre(_plan, mine.ship_x)) + 1.0 > Rules.REACH:
		_reason = ""
		_task.text = "Опору проверит сервер"
	if _reason == "" and mine.kits == 0 and mine.scrap < 2:
		_reason = "Нужно 2 материала"
	if ray.y > -0.02 or start.distance_to(target) > 30:
		_reason = "Наведите на площадку"
		_target_tile.visible = false
		if _ghost != null:
			_ghost.visible = false
		return
	var tone := "44ffd077" if _reason == "" else "ff695c66"
	var key := str(selected) + tone
	if key != _preview_key:
		if _ghost != null:
			_ghost.queue_free()
		_ghost = _structure(_plan, tone)
		_preview_key = key
	_ghost.visible = building
	_ghost.position = ground(Rules.centre(_plan, ship_x)) + Vector3.UP * 0.022
	_ghost.rotation.y = -turn * PI / 2
	_target_tile.visible = building
	_target_tile.position = ground(Vector2(cell) + Vector2(ship_x if deck else 0.0, 0))


func present(states: Dictionary, delta: float, auto_run: bool) -> void:
	_latest = states
	super.present(states, delta, auto_run)
	var here: Vector3 = avatars[me].position
	avatars[me].visible = not first_person
	tags[me].visible = not first_person
	if first_person:
		camera.fov = 75
		camera.position = here + Vector3.UP * 1.64
		camera.rotation = Vector3(pitch, heading, 0)
	else:
		camera.fov = 50
		var aim := here + Vector3(0, 0.42, -1.7)
		camera.position = aim + Vector3(-3.6, 7.5, 7.0)
		camera.look_at(aim)
	for id in states:
		if id != me:
			tags[id].position = avatars[id].position + Vector3.UP * 2.25
			tags[id].no_depth_test = not first_person
	if not first_person and companion != "":
		_separate_tag(me, companion)
		_separate_tag(companion, me)
	_aim(states)
	_refresh_hud(states[me], states.get(companion, {}), auto_run)
