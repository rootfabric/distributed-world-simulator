extends "res://scripts/runtime/networked_gameplay/planet_duo/view.gd"

# Client-only cutaway. The domain comes from the snapshot, never from the
# camera, visible meshes, or the interpolated avatar position.
const Space = preload("res://scripts/runtime/networked_gameplay/planet_duo/nested_space.gd")
const DOMAINS := {"planet": "Планета", "zone": "Участок", "room": "Комната"}
const RAMP_LENGTH := 2.6
const STEEL := "234151"
const TRIM := "344f5f"
const WALL := "6b898f"
const AMBER := "ffaf49"
const MINT := "56ebcc"

var _materials := {}
var _room := Node3D.new()
var _doors := []
var _opening := 1.0
var _level := 0.0
var _rise := 0.0
var _prepared := false
var _status := Label.new()
var _info := Label.new()
var _room_sign := Label3D.new()


func setup(player: String) -> bool:
	if not super.setup(player):
		return false
	get_window().title = "Земля   /   Участок и комната   /   " + me
	# The base sets up two suns, one planetary and one in the local frame.
	earth.earth_light.light_energy = 0.38
	for grass in earth.placement_system.grass_instances:
		grass.visible = false
	# Anchor the horizontal floor above the highest point under the room.
	for x in range(9):
		for z in range(-4, 5):
			_level = maxf(_level, super.ground(Vector2(x, z)).y)
	_level += 0.12
	_rise = _level - super.ground(Vector2(-RAMP_LENGTH, 0)).y + 0.04
	_prepared = true
	add_child(_room)
	_room.position.y = _level
	_interior()
	_entry()
	_overlay()
	for id in COLORS:
		tags[id].font_size = 30
		tags[id].pixel_size = 0.008
	return true


func ground(pos: Vector2) -> Vector3:
	var terrain := super.ground(pos)
	if _prepared:
		if pos.x >= 0 and pos.x <= 8 and absf(pos.y) <= 4:
			terrain.y = _level
		elif pos.x >= -RAMP_LENGTH and pos.x < 0 and absf(pos.y) <= 1.6:
			terrain.y = maxf(terrain.y, _level + _rise * pos.x / RAMP_LENGTH)
	return terrain


func _block(parent: Node3D, center: Vector3, dims: Vector3, tone: String) -> MeshInstance3D:
	if not _materials.has(tone):
		var m := StandardMaterial3D.new()
		m.albedo_color = Color(tone)
		m.roughness = 0.76
		if m.albedo_color.a < 1.0:
			m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		if tone in [MINT, AMBER, "fff3c8"]:
			m.emission_enabled = true
			m.emission = Color(tone)
			m.emission_energy_multiplier = 0.65
		_materials[tone] = m
	var mesh := BoxMesh.new()
	mesh.size = dims
	mesh.material = _materials[tone]
	var piece := MeshInstance3D.new()
	piece.mesh = mesh
	piece.position = center
	if tone.length() == 8:
		piece.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(piece)
	return piece


func _sign(parent: Node3D, caption: String, pos: Vector3, tone: String) -> Label3D:
	var label := Label3D.new()
	label.text = caption
	label.position = pos
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.font_size = 32
	label.pixel_size = 0.009
	label.outline_size = 9
	label.modulate = Color(tone)
	parent.add_child(label)
	return label


func _interior() -> void:
	# Front and roof are open in this projection, with low trim at the cut.
	_block(_room, Vector3(4, -0.38, 0), Vector3(8, 0.72, 8), STEEL)
	for i in range(8):
		for j in range(8):
			_block(_room, Vector3(i + 0.5, -0.023, j - 3.5), Vector3(0.985, 0.046, 0.985),
				"445865" if (i + j) % 2 == 0 else "475e6a")
	_block(_room, Vector3(4, 1.8, -4), Vector3(8, 3.6, 0.16), WALL)
	_block(_room, Vector3(8, 1.8, 0), Vector3(0.16, 3.6, 8), WALL)
	for y in [0.17, 3.43]:
		_block(_room, Vector3(4, y, -3.91), Vector3(8.16, 0.34, 0.18), STEEL)
		_block(_room, Vector3(7.91, y, 0), Vector3(0.18, 0.34, 8.16), STEEL)
	for x in [0, 2, 4, 6, 8]:
		_block(_room, Vector3(x, 1.8, -3.89), Vector3(0.13, 3.6, 0.16), TRIM)
	for z in [-2, 0, 2, 4]:
		_block(_room, Vector3(7.89, 1.8, z), Vector3(0.16, 3.6, 0.13), TRIM)
	_block(_room, Vector3(4, 0.06, 3.95), Vector3(8, 0.12, 0.14), STEEL)
	_block(_room, Vector3(4, 0.13, 3.95), Vector3(8, 0.025, 0.055), MINT)
	_block(_room, Vector3(2, 2.26, -3.77), Vector3(3.24, 1.02, 0.14), STEEL)
	_room_sign = _sign(_room, "КОМНАТА", Vector3(2, 2.28, -3.32), MINT)
	_room_sign.billboard = BaseMaterial3D.BILLBOARD_FIXED_Y
	_room_sign.no_depth_test = true
	_block(_room, Vector3(2, 1.9, -3.67), Vector3(2.72, 0.05, 0.04), MINT)
	# Workbench and colourful bins on a two-bay rack along the back wall.
	_block(_room, Vector3(2, 0.49, -3.42), Vector3(2.95, 0.98, 0.74), TRIM)
	_block(_room, Vector3(2, 1.02, -3.42), Vector3(3.12, 0.1, 0.84), "ce9460")
	for x in [0.99, 2.0, 3.01]:
		_block(_room, Vector3(x, 0.55, -3.04), Vector3(0.88, 0.65, 0.04), WALL)
		_block(_room, Vector3(x, 0.77, -3.0), Vector3(0.28, 0.04, 0.06), STEEL)
	for x in [4.3, 5.8, 7.3]:
		_block(_room, Vector3(x, 1.29, -3.13), Vector3(0.09, 2.58, 0.09), STEEL)
	for tier in range(3):
		var y := 0.2 + 0.83 * tier
		_block(_room, Vector3(5.8, y, -3.45), Vector3(3.2, 0.1, 0.82), STEEL)
		for i in range(4):
			var x := 4.68 + 0.74 * i
			var color: String = ["d47a44", "eabc67", "3d9195"][(i + tier) % 3]
			_block(_room, Vector3(x, y + 0.31, -3.49), Vector3(0.61, 0.52, 0.59), color)
			_block(_room, Vector3(x, y + 0.39, -3.185), Vector3(0.22, 0.08, 0.025), WALL)
	for x in [2, 6]:
		_block(_room, Vector3(x, 3.18, -3.73), Vector3(2.75, 0.07, 0.22), "fff3c8")
		var light := OmniLight3D.new()
		light.position = Vector3(x, 2.95, -2.85)
		light.light_color = Color("fff0d4")
		light.light_energy = 0.5
		light.omni_range = 5.0
		_room.add_child(light)


func _entry() -> void:
	# West elevation. Leave the glazing at z −3.6…−2.0 and the 3.2 m
	# doorway at z −1.6…+1.6 clear of solid wall panels.
	for z in [-3.8, -1.8]:
		_block(_room, Vector3(0, 1.8, z), Vector3(0.16, 3.6, 0.4), WALL)
	_block(_room, Vector3(0, 0.45, -2.8), Vector3(0.16, 0.9, 1.6), TRIM)
	_block(_room, Vector3(0, 3, -2.8), Vector3(0.16, 1.2, 1.6), WALL)
	_block(_room, Vector3(0, 1.65, -2.8), Vector3(0.04, 1.5, 1.6), "53d8f070")
	for y in [0.89, 2.41]:
		_block(_room, Vector3(0, y, -2.8), Vector3(0.27, 0.08, 1.76), STEEL)
	for z in [-3.6, -2.8, -2.0]:
		_block(_room, Vector3(0, 1.65, z), Vector3(0.21, 1.5, 0.06), STEEL)
	# Cut away the near wall and lintel so a moving player remains visible.
	_block(_room, Vector3(0, 1.8, 2.8), Vector3(0.1, 3.6, 2.4), "9adfdc1c")
	_block(_room, Vector3(0, 0.09, 2.8), Vector3(0.18, 0.18, 2.4), STEEL)
	_block(_room, Vector3(0, 3.1, 0), Vector3(0.13, 1, 3.2), "8fc8cc27")
	for side in [-1, 1]:
		if side < 0:
			_block(_room, Vector3(0, 1.37, -1.69), Vector3(0.22, 2.74, 0.18), STEEL)
			_block(_room, Vector3(0.12, 1.36, -1.69), Vector3(0.03, 2.36, 0.045), MINT)
		else:
			_block(_room, Vector3(0, 1.37, 1.69), Vector3(0.22, 2.74, 0.18), "2341513a")
		var leaf := Node3D.new()
		_room.add_child(leaf)
		_doors.append(leaf)
		_block(leaf, Vector3.ZERO, Vector3(0.1, 2.58, 1.59), TRIM)
		_block(leaf, Vector3(0, 0.5, 0), Vector3(0.13, 0.44, 1.23), "85d8e8")
		_block(leaf, Vector3(0, 0, -side * 0.73), Vector3(0.14, 2.4, 0.06), AMBER)
		leaf.visible = false
	_block(_room, Vector3(0, 2.67, 0), Vector3(0.24, 0.14, 3.58), "23415157")
	_block(_room, Vector3(-0.13, 2.67, 0), Vector3(0.02, 0.055, 3.16), "56ebcc65")
	_block(_room, Vector3(0, 0.01, 0), Vector3(0.26, 0.02, 3.2), MINT)
	# Both the render mesh and the avatars use the same inclined plane.
	var ramp := Node3D.new()
	_room.add_child(ramp)
	ramp.position = Vector3(-RAMP_LENGTH, -_rise, 0) * 0.5
	ramp.rotation.z = atan2(_rise, RAMP_LENGTH)
	var length := Vector2(RAMP_LENGTH, _rise).length()
	_block(ramp, Vector3(0, -0.06, 0), Vector3(length, 0.12, 3.2), TRIM)
	for z in [-1.55, 1.55]:
		_block(ramp, Vector3(0, 0, z), Vector3(length, 0.02, 0.055), MINT)


func _boundaries(version: int) -> void:
	layout = version
	if markers.get_child_count():
		return
	for i in range(18):
		for x in [-6, 14]:
			_box(markers, Vector2(x, -8.5 + i), Vector3(0.09, 0.1, 0.62), Color(AMBER))
	for i in range(20):
		for z in [-9, 9]:
			_box(markers, Vector2(-5.5 + i, z), Vector3(0.62, 0.1, 0.09), Color(AMBER))
	for z in [-4.0, 3.0]:
		var base := ground(Vector2(-6, z))
		_block(markers, base + Vector3.UP * 0.48, Vector3(0.12, 0.96, 0.12), STEEL)
		_block(markers, base + Vector3.UP, Vector3(0.15, 0.18, 0.15), AMBER)
	_sign(markers, "A    /    B", ground(Vector2(-6, -4)) + Vector3.UP * 1.76, AMBER)


func _panel(index: int) -> void:
	var part := Node3D.new()
	built.add_child(part)
	part.position = ground(Vector2(index - 7.5, -2.5))
	_block(part, Vector3(0, 0.71, 0), Vector3(0.98, 1.42, 0.2), STEEL)
	_block(part, Vector3(0, 0.76, 0), Vector3(0.82, 1.05, 0.24), "c88146")
	_block(part, Vector3(0, 1.36, 0), Vector3(0.81, 0.06, 0.25), AMBER)


func _overlay() -> void:
	var panel := hud.get_parent() as PanelContainer
	panel.position = Vector2(12, 10)
	panel.get_theme_stylebox("panel").set_content_margin_all(9)
	var lines := VBoxContainer.new()
	panel.remove_child(hud)
	panel.add_child(lines)
	lines.add_child(hud)
	lines.add_child(_info)
	hud.add_theme_font_size_override("font_size", 16)
	_info.add_theme_font_size_override("font_size", 14)
	_info.modulate = Color("e1eff4")
	var footer := PanelContainer.new()
	add_child(footer)
	footer.add_theme_stylebox_override("panel", panel.get_theme_stylebox("panel"))
	footer.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	footer.offset_bottom = -10
	footer.offset_left = 12
	footer.offset_right = -12
	footer.offset_top = -49
	footer.add_child(_status)
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status.add_theme_font_size_override("font_size", 14)
	_status.modulate = Color("d6ecf4")
	_status.text = "WASD  идти     Пробел  стоп     F  авто     T  дверь     G  передать     E  строить"
	if OS.get_environment("DWS_DUO_INDEPENDENT") == "1":
		_status.text += "     R  вернуть"


func present(states: Dictionary, delta: float, auto_run: bool) -> void:
	super.present(states, delta, auto_run)
	var mine: Dictionary = states[me]
	var other := "P2" if me == "P1" else "P1"
	avatars[other].visible = states[other].visible
	tags[other].visible = states[other].visible
	var a: Vector3 = avatars[me].position
	var b: Vector3 = avatars[other].position
	var focus := a + (b - a).limit_length(12) * 0.46 + Vector3.UP * 1.3
	var distance := maxf(11.5, a.distance_to(b) * 1.12)
	camera.position = focus + Vector3(0.16, 0.51, 0.84).normalized() * distance
	camera.look_at(focus)
	_opening = move_toward(_opening, 1.0 if mine.door_open else 0.0, delta * 3.5)
	for i in range(2):
		var leaf: Node3D = _doors[i]
		leaf.visible = _opening < 1.0
		leaf.position = Vector3(0, 1.3, (1 if i else -1) * (0.8 + 1.6 * _opening))
	while built.get_child_count() < mini(4, mine.parts):
		_panel(built.get_child_count())
	_room_sign.text = "КОМНАТА    /    " + ("C" if mine.layout & Space.ROOM_SERVER else "B")
	for id in COLORS:
		tags[id].text = "%s  ·  %s" % [id, states[id].owner]
	# Separate tags while the two characters pass in adjacent lanes.
	if a.distance_to(b) < 2.1:
		tags.P1.position.y += 0.38
	hud.text = "%s    /    %s    /    Сервер %s    •    %s" % [
		me, DOMAINS.get(mine.domain, mine.domain), mine.owner, "Авто" if auto_run else "Вручную"]
	_info.text = "Переходы %d    Рюкзак %d    Панели %d/4    Дверь %s" % [
		mine.epoch - 1, mine.bag_count, mine.parts, "открыта" if mine.door_open else "закрыта"]
