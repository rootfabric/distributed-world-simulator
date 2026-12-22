extends "res://scripts/runtime/networked_gameplay/planet_duo/view.gd"

# Rendering only. Gameplay positions use the ground plane, even during flight.
const INK := "142838"
const HULL := "35516a"
const PLATE := "89a5b3"
const DECK := "496479"
const COPPER := "c97536"
const CYAN := "47efff"
const AMBER := "ffb541"
const LANE := {"P1": -1.0, "P2": 1.0}
const TINT := {"P1": CYAN, "P2": AMBER}
const CARGO := {"HELD": "несёт", "SOURCE": "без груза", "SECURED": "на борту", "DELIVERED": "доставил"}

var _ship := Node3D.new()
var _target := Node3D.new()
var _trail := []
var _pickup := Node3D.new()
var _site := Node3D.new()
var _hotkeys := Label.new()
var _cells := {}
var _containers := {}
var _items := {}
var _mats := {}
var _time := 0.0
var _started := false
var _status := Label.new()
var _stock := Label.new()
var _task := Label.new()
var _task_tab: PanelContainer
var _notice := Label.new()


func setup(player: String) -> bool:
	if not super.setup(player):
		return false
	get_window().title = "Сигнал   /   Мастерская   /   " + me
	# Reserve headroom between the procedural ground and the river surface.
	earth.position.y -= 15.0
	earth.earth_light.light_energy = 0.26
	camera.environment.fog_density = 0.009
	camera.environment.fog_light_color = Color("81bfcc")
	camera.environment.ambient_light_energy = 0.77
	camera.fov = 48
	_river()
	_harbour(-9, 1)
	_harbour(27, -1)
	_ferry()
	_ship.visible = false
	for id in COLORS:
		_cells[id] = _cell(TINT[id])
		_cells[id].visible = false
		tags[id].font_size = 36
		tags[id].pixel_size = 0.008
	add_child(_target)
	_ring(_target, Vector3.ZERO, 0.71, TINT[me])
	_ring(_target, Vector3.ZERO, 0.82, TINT[me])
	for i in range(4):
		var tick := _node(_target)
		tick.rotation.y = PI * i / 2
		_part(tick, Vector3(0.83, 0, 0), Vector3(0.24, 0.045, 0.095), TINT[me])
	add_child(_pickup)
	_ring(_pickup, Vector3.UP * 0.04, 0.53, CYAN)
	add_child(_site)
	for x in [-0.48, 0.48]:
		_part(_site, Vector3(x, 0.61, 0), Vector3(0.04, 1.2, 0.04), "abfffcca")
	for y in [0.05, 1.21]:
		for i in range(5):
			_part(_site, Vector3(0.21 * (i - 2), y, 0), Vector3(0.13, 0.04, 0.04), CYAN)
	_overlay()
	return true


func ground(pos: Vector2) -> Vector3:
	return Vector3(pos.x, 0, pos.y)


func _boundaries(version: int) -> void:
	layout = version


func _node(parent: Node3D, at := Vector3.ZERO) -> Node3D:
	var n := Node3D.new()
	parent.add_child(n)
	n.position = at
	return n


func _mesh(parent: Node3D, at: Vector3, shape: PrimitiveMesh, tone: String) -> MeshInstance3D:
	if not _mats.has(tone):
		var m := StandardMaterial3D.new()
		m.albedo_color = Color(tone)
		m.roughness = 0.72
		if tone == CYAN or tone == AMBER:
			m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			m.emission_enabled = true
			m.emission = Color(tone)
			m.emission_energy_multiplier = 0.34
		if tone.length() == 8:
			m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_mats[tone] = m
	shape.material = _mats[tone]
	var obj := MeshInstance3D.new()
	obj.mesh = shape
	if tone.length() == 8:
		obj.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(obj)
	obj.position = at
	return obj


func _part(parent: Node3D, at: Vector3, dims: Vector3, tone: String) -> MeshInstance3D:
	var shape := BoxMesh.new()
	shape.size = dims
	return _mesh(parent, at, shape, tone)


func _drum(parent: Node3D, at: Vector3, r: float, h: float, tone: String, taper := 1.0) -> MeshInstance3D:
	var shape := CylinderMesh.new()
	shape.radial_segments = 8
	shape.bottom_radius = r
	shape.top_radius = r * taper
	shape.height = h
	return _mesh(parent, at, shape, tone)


func _ring(parent: Node3D, at: Vector3, rad: float, tone: String) -> void:
	var shape := TorusMesh.new()
	shape.inner_radius = rad - 0.035
	shape.outer_radius = rad + 0.035
	shape.rings = 32
	shape.ring_segments = 6
	_mesh(parent, at, shape, tone)


func _cliff_height(_x: float, _z: float, h: float) -> float:
	return h


func _river() -> void:
	var water := PlaneMesh.new()
	water.size = Vector2(200, 210)
	var surface := _mesh(self, Vector3(9, -4.5, 0), water, "13546a")
	var shader := Shader.new()
	shader.code = """
shader_type spatial;
void fragment() {
	vec2 p = UV * 175.0;
	float t = TIME * 1.7;
	float flow = p.y - 0.25 * t;
	float sway = sin(p.x * 1.6 + flow) * 0.63 + sin(p.x * 5.3 - flow * 2.3) * 0.36;
	float swell = 0.5 + 0.5 * sin(p.x * 0.58 + flow * 0.42 + 0.6 * sway);
	float ribbons = sin(flow * 8.9 + sway + cos(p.x - t));
	float glints = smoothstep(-0.2, 0.68, sin(p.x * 2.0 + flow * 1.24) + sway);
	float crest = smoothstep(0.94, 0.999, ribbons) * glints;
	ALBEDO = mix(vec3(0.005, 0.075, 0.135), vec3(0.014, 0.2, 0.24), swell);
	ALBEDO += vec3(0.03, 0.13, 0.16) * (crest + 0.08 * ribbons);
	ROUGHNESS = 0.48;
}
"""
	var mat := ShaderMaterial.new()
	mat.shader = shader
	surface.material_override = mat
	var rng := RandomNumberGenerator.new()
	rng.seed = 418
	for side in [-1, 1]:
		for i in range(-6, 11):
			var z := -4.4 * i
			var x: float = 9.0 + side * rng.randf_range(12, 16)
			var h := 4.2 if absf(z) < 7 else rng.randf_range(5.0, 11.0)
			h = _cliff_height(x, z, h)
			var rock := _node(self, Vector3(x, h - 5, z))
			_drum(rock, Vector3.DOWN * h * 0.5, 5.8, h, "334958", 0.76)
			_drum(rock, Vector3.DOWN * 0.95, 4.97, 0.32, "587080", 0.98)
			_drum(rock, Vector3.ZERO, 4.5, 0.35, "34786e", 0.96)
			if z < -7:
				for j in range(3):
					var tree := _node(rock, Vector3(rng.randf_range(-2, 2), 0, j - 1))
					tree.scale *= rng.randf_range(0.6, 1.4)
					_drum(tree, Vector3.UP * 1.3, 0.95, 2.5, "155062", 0.04)
					_drum(tree, Vector3.UP * 2.15, 0.74, 2.3, "207069", 0.04)


func _harbour(x: float, direction: int) -> void:
	var pier := _node(self, Vector3(x, 0, 0))
	pier.scale.x = direction
	_part(pier, Vector3(0, -0.5, 0), Vector3(6, 0.96, 7), INK)
	for i in range(6):
		_part(pier, Vector3(i - 2.5, -0.05, 0), Vector3(0.98, 0.1, 6.9), DECK)
	_part(pier, Vector3(4.75, -0.32, 0), Vector3(3.5, 0.62, 5.2), HULL)
	for z in [-2.5, 2.5]:
		_part(pier, Vector3(4.75, 0, z), Vector3(3.5, 0.06, 0.17), AMBER)
		_drum(pier, Vector3(5.6, -2.8, z), 0.37, 5.3, INK)
		_drum(pier, Vector3(5.6, -1.0, z), 0.4, 0.18, CYAN)
	for id in COLORS:
		var z: float = LANE[id]
		var tone: String = TINT[id]
		_drum(pier, Vector3(0, 0.015, z), 0.91, 0.06, INK)
		_ring(pier, Vector3(0, 0.055, z), 0.58, tone)
		for i in range(7):
			_part(pier, Vector3(1.25 + 0.8 * i, 0.006, z), Vector3(0.49, 0.022, 0.075), tone)
		var beacon := _node(pier, Vector3(-2.57, 0, z))
		_drum(beacon, Vector3.UP * 0.6, 0.5, 1.2, HULL, 0.81)
		_drum(beacon, Vector3.UP * 2.2, 0.21, 2.0, tone)
		_drum(beacon, Vector3.UP * 3.32, 0.47, 0.32, INK, 0.6)
		_drum(beacon, Vector3.UP * 3.6, 0.17, 0.27, tone, 0.68)
		for dx in [-0.34, 0.34]:
			_part(beacon, Vector3(dx, 2.19, 0), Vector3(0.08, 2.1, 0.18), INK)


func _ferry() -> void:
	add_child(_ship)
	_part(_ship, Vector3(0, -0.62, 0), Vector3(4.48, 0.86, 4.69), INK)
	_part(_ship, Vector3(0, -0.23, 0), Vector3(5, 0.39, 5.18), PLATE)
	for i in range(5):
		_part(_ship, Vector3(i - 2, -0.05, 0), Vector3(0.98, 0.1, 5.16), DECK)
	for side in [-1, 1]:
		var z: float = side * 2.57
		_part(_ship, Vector3(0, -0.3, z), Vector3(5, 0.55, 0.22), INK)
		_part(_ship, Vector3(0, -0.32, z * 1.05), Vector3(4.65, 0.07, 0.05), CYAN)
		_part(_ship, Vector3(0, 0.55, z), Vector3(4.72, 0.07, 0.08), COPPER)
		for x in [-2.28, -0.85, 0.85, 2.28]:
			_part(_ship, Vector3(x, 0.29, z), Vector3(0.12, 0.58, 0.13), HULL)
		for x in [-1.62, 1.62]:
			var hub := _node(_ship, Vector3(x, -0.51, z))
			_drum(hub, Vector3.DOWN * 0.49, 0.44, 0.45, INK, 1.28)
			_drum(hub, Vector3.DOWN * 0.75, 0.41, 0.11, CYAN)
			_drum(hub, Vector3.DOWN * 1.3, 0.23, 1.03, "48e8ff54", 1.72)
			_drum(hub, Vector3.ZERO, 0.59, 0.69, COPPER, 0.85)
			_drum(hub, Vector3.UP * 0.37, 0.4, 0.1, INK)
			_ring(hub, Vector3.UP * 0.43, 0.29, CYAN)
		for i in range(7):
			var wake := _node(_ship)
			_part(wake, Vector3.ZERO, Vector3(1.62, 0.045, 0.16), "69efffb8")
			_trail.append(wake)
	for id in COLORS:
		var pad := Vector3(0, 0.03, LANE[id])
		_drum(_ship, pad, 0.82, 0.045, INK)
		_ring(_ship, pad + Vector3.UP * 0.034, 0.63, TINT[id])
	var nameplate := Label3D.new()
	_ship.add_child(nameplate)
	nameplate.text = "С И Г Н А Л"
	nameplate.pixel_size = 0.006
	nameplate.position = Vector3(0, -0.15, 2.71)


func _cell(tone: String) -> Node3D:
	var crate := _node(self)
	_part(crate, Vector3.ZERO, Vector3(0.53, 0.39, 0.53), tone)
	for sign_y in [-1, 1]:
		_part(crate, Vector3(0, 0.22 * sign_y, 0), Vector3(0.64, 0.14, 0.64), INK)
	for dx in [-0.24, 0.24]:
		_part(crate, Vector3(dx, 0, 0), Vector3(0.085, 0.62, 0.6), PLATE)
	_part(crate, Vector3(0, 0.30, 0), Vector3(0.24, 0.045, 0.24), tone)
	return crate


func _make_item(kind: String) -> Node3D:
	var obj := _node(self)
	if kind == "wall":
		# Low sill and high crossbar leave a sightline over the central panel.
		_part(obj, Vector3(0, 0.46, 0), Vector3(0.97, 0.81, 0.15), COPPER)
		for dx in [-0.47, 0.47]:
			_part(obj, Vector3(dx, 0.64, 0), Vector3(0.08, 1.28, 0.23), INK)
		_part(obj, Vector3(0, 1.24, 0), Vector3(1.02, 0.1, 0.2), HULL)
		_part(obj, Vector3(0, 0.81, 0), Vector3(0.88, 0.06, 0.18), AMBER)
	else:
		var kit := kind == "kit"
		_part(obj, Vector3(0, 0.24, 0), Vector3(0.57, 0.45, 0.41), HULL if kit else COPPER)
		for dx in [-0.18, 0.18]:
			_part(obj, Vector3(dx, 0.24, 0), Vector3(0.065, 0.47, 0.44), INK)
		_part(obj, Vector3(0, 0.47, 0), Vector3(0.5, 0.04, 0.33), CYAN if kit else AMBER)
		_part(obj, Vector3(0, 0.49, 0), Vector3(0.28, 0.055, 0.085), INK)
	return obj


func _sync_items(mine: Dictionary, shift: float) -> void:
	var active := {}
	for group in [mine.placed, mine.loose]:
		for item in group:
			var key := "%s/%s" % [item.kind, item.id]
			active[key] = true
			if not _items.has(key):
				_items[key] = _make_item(item.kind)
			_items[key].position = ground(item.pos) + Vector3.RIGHT * (shift if item.deck else 0.0)
	for key in _items.keys():
		if not active.has(key):
			_items[key].queue_free()
			_items.erase(key)


# Predict only the hints. The server resolves proximity, costs and conflicts.
func _workshop_hints(mine: Dictionary, shift: float) -> void:
	var site := Vector2(mine.pos.x, clampf(mine.pos.y - 0.85, -2.2, 2.2))
	_site.visible = mine.kits > 0
	_site.position = Vector3(avatars[me].position.x, 0.04, site.y)
	for wall in mine.placed:
		if site.distance_to(wall.pos) <= 1.0:
			_site.visible = false
			break
	var nearest := 1.55
	_pickup.visible = false
	var handle := "взять / бросить"
	if mine.kits > 0:
		handle = "положить комплект"
	elif mine.scrap > 0:
		handle = "положить материал"
	for item in mine.loose:
		var distance: float = mine.pos.distance_to(item.pos)
		if distance <= nearest:
			nearest = distance
			_pickup.visible = true
			_pickup.position = ground(item.pos) + Vector3.RIGHT * (shift if item.deck else 0.0)
			handle = "взять комплект" if item.kind == "kit" else "взять материал"
	_hotkeys.text = "WASD  ход    Q  %s    G  передать    C  крафт 2→1    B  строить    X  разобрать" % handle


func _overlay() -> void:
	var bar := hud.get_parent() as PanelContainer
	bar.remove_child(hud)
	bar.queue_free()
	var top := _bar(true, 10, 40)
	hud.modulate = COLORS[me]
	top.add_child(hud)
	_stock.modulate = Color("fff1bf")
	top.add_child(_stock)
	top.add_child(_status)
	var bottom := _bar(false, 10, 37)
	_hotkeys.add_theme_font_size_override("font_size", 14)
	bottom.add_child(_hotkeys)
	var line := _bar(false, 50, 34)
	_notice.modulate = Color("ffe494")
	_notice.add_theme_font_size_override("font_size", 14)
	line.add_child(_notice)
	var shortcuts := Label.new()
	shortcuts.add_theme_font_size_override("font_size", 13)
	shortcuts.text = "T  рейс    E  груз    F  авто    Пробел  стоп    R  вернуть игрока"
	line.add_child(shortcuts)
	var mission := _bar(true, 53, 32)
	_task_tab = mission.get_parent() as PanelContainer
	_task_tab.anchor_right = 0
	_task_tab.offset_right = 12
	_task_tab.custom_minimum_size.y = 27
	_task.add_theme_font_size_override("font_size", 13)
	mission.add_child(_task)


func _bar(top: bool, margin: int, height: int) -> HBoxContainer:
	var panel := PanelContainer.new()
	add_child(panel)
	panel.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE if top else Control.PRESET_BOTTOM_WIDE)
	panel.offset_left = 10
	panel.offset_right = -10
	panel.offset_top = margin if top else -height - margin
	panel.offset_bottom = margin + height if top else -margin
	var style := StyleBoxFlat.new()
	style.bg_color = Color("081a2bed")
	style.set_corner_radius_all(5)
	style.content_margin_left = 14
	style.content_margin_right = 14
	panel.add_theme_stylebox_override("panel", style)
	var row := HBoxContainer.new()
	panel.add_child(row)
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 26)
	return row


func _objective(s: Dictionary) -> String:
	if s.phase == "WON":
		return "Доставлено за %.1f с     Рекорд %.1f с     Enter   следующий рейс" % [
			s.elapsed_ms * 0.001, s.best_ms * 0.001]
	if s.phase == "FLIGHT":
		return "Паром в пути    %s" % ("→" if s.direction == 1 else "←")
	if s.free_away:
		return "Для возврата встаньте вдвоём на паром и нажмите T"
	if s.cargo == "DELIVERED" or (s.cargo == "SECURED" and s.phase == "LOAD"):
		return "Ждём напарника"
	var action := "Взять ячейку"
	if s.cargo == "HELD":
		action = "Закрепить на пароме" if s.phase == "LOAD" else "Зарядить маяк"
	elif s.cargo == "SECURED":
		action = "Снять ячейку"
	if s.interact:
		return "E   " + action
	var to_goal: Vector2 = s.target - s.pos
	var direction := "→" if to_goal.x >= 0 else "←"
	if absf(to_goal.y) > absf(to_goal.x):
		direction = "↓" if to_goal.y > 0 else "↑"
	return "%s   %s   %.1f м" % [action, direction, to_goal.length()]


func _update_hud(mine: Dictionary, partner: Dictionary, auto_run: bool) -> void:
	hud.text = "СИГНАЛ    /    %s  ·  %s    %s" % [me, mine.owner, "АВТО" if auto_run else ""]
	_stock.text = "Материалы  %d     Комплекты  %d" % [mine.scrap, mine.kits]
	if partner.is_empty():
		_status.text = "Напарник вне видимости" if mine.get("partner_online", false) else "Нет связи"
	else:
		_status.text = "%s   %s" % [partner.id, CARGO.get(partner.cargo, "") if partner.online else "нет связи"]
	_task.text = "Груз %02d    /    %s" % [mine.round_id, _objective(mine)]
	_task_tab.reset_size()
	_task.modulate = COLORS[me] if mine.interact or mine.phase == "WON" else Color("d7e5ef")
	if not mine.notice.is_empty():
		_notice.text = mine.notice
	elif mine.kits > 0:
		_notice.text = "B   поставить панель по контуру" if _site.visible else "Подойдите к свободному месту"
	elif mine.scrap >= 2:
		_notice.text = "C   собрать комплект, затем B"
	else:
		_notice.text = "Q   подберите ящик"


func present(states: Dictionary, delta: float, auto_run: bool) -> void:
	var mine: Dictionary = states[me]
	var moving: bool = mine.phase == "FLIGHT"
	_time += delta
	_ship.visible = mine.get("ship_visible", true)
	if _ship.visible:
		if not _started:
			_ship.position.x = mine.ship_x
		_ship.position.x = lerpf(_ship.position.x, mine.ship_x, 1.0 - exp(-18.0 * delta))
	else:
		_ship.position.x = 0.0
	_started = _ship.visible
	var shift: float = _ship.position.x - mine.ship_x if _ship.visible else 0.0
	# The ship moves the passengers. Do not play a run cycle for its velocity.
	if moving:
		for id in states:
			shown[id] = states[id].pos
	super.present(states, delta, auto_run)
	for id in _cells:
		_cells[id].visible = false
	for id in states:
		var s: Dictionary = states[id]
		avatars[id].visible = s.online
		tags[id].visible = s.online
		if moving and s.owner == "C":
			avatars[id].position.x += shift
			tags[id].position.x += shift
		if s.online and s.cargo == "HELD":
			if not _cells.has(id):
				_cells[id] = _cell(TINT.get(id, CYAN))
			_cells[id].visible = true
			_cells[id].position = avatars[id].position + Vector3(0.48 * mine.direction, 0.89, 0.08)
	for id in _cells.keys():
		if not states.has(id) and not COLORS.has(id):
			_cells[id].queue_free()
			_cells.erase(id)
	_sync_containers(mine.get("containers", {}), shift)
	_target.visible = not moving and not mine.free_away and mine.cargo != "DELIVERED" and not (
		mine.phase == "LOAD" and mine.cargo == "SECURED")
	_target.position = ground(mine.target) + Vector3.UP * 0.092
	_target.rotation.y = _time * 0.85
	_target.scale = Vector3.ONE * (1.07 + 0.07 * sin(_time * 4))
	for i in range(_trail.size()):
		var streak: Node3D = _trail[i]
		streak.visible = moving
		var t := fmod(_time * 0.92 + (i % 7) / 7.0, 1.0)
		streak.position = Vector3(-mine.direction * (1.9 + 5.4 * t), -1.35 - 1.5 * t,
			(-1 if i < 7 else 1) * (2.57 + 0.39 * t))
		streak.scale = Vector3.ONE * (1.0 - t)
	_sync_items(mine, shift)
	_workshop_hints(mine, shift)
	var here: Vector3 = avatars[me].position
	var partner: Dictionary = states.get(companion, {})
	var pair: Vector3 = avatars[companion].position - here if companion != "" else Vector3.ZERO
	var focus := here + pair.limit_length(8.5) * 0.38
	focus.y = 0.63
	var distance := maxf(11.0, minf(15.5, 1.3 * pair.length()))
	camera.position = focus + Vector3(0.23, 0.64, 0.77).normalized() * distance
	camera.look_at(focus)
	if companion != "":
		_separate_tag(me, companion)
		_separate_tag(companion, me)
	_update_hud(mine, partner, auto_run)


func _sync_containers(current: Dictionary, shift: float) -> void:
	for id in current:
		var item: Dictionary = current[id]
		if not _containers.has(id):
			_containers[id] = _cell(CYAN if item.pos.y < 0 else AMBER)
		var height := 0.36 if item.deck else 0.52 + 0.07 * sin(3 * _time)
		_containers[id].position = Vector3(item.pos.x + (shift if item.deck else 0.0), height, item.pos.y)
	for id in _containers.keys():
		if not current.has(id):
			_containers[id].queue_free()
			_containers.erase(id)


func _separate_tag(id: String, partner: String) -> void:
	var label: Label3D = tags[id]
	var feet := camera.unproject_position(avatars[partner].position)
	var head := camera.unproject_position(avatars[partner].position + Vector3.UP * 2.25)
	var screen := camera.unproject_position(label.position)
	if screen.y < head.y - 18 or screen.y > feet.y + 15 or absf(screen.x - head.x) >= 64:
		return
	var side := -1.0 if screen.x < head.x else 1.0
	if is_equal_approx(screen.x, head.x):
		side = -1.0 if id == "P1" else 1.0
	screen.x = head.x + 64 * side
	var depth := -camera.to_local(label.position).z
	label.position = camera.project_position(screen, depth)
