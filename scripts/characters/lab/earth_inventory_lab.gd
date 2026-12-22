extends "res://scripts/characters/lab/char1_realistic_avatar_viewer.gd"

# Standalone range. Same authoritative commands, world presenters and UI as Earth.
const Graph = preload("res://scripts/runtime/networked_gameplay/m4/canonical_multiplayer_item_graph_service.gd")
const World = preload("res://scripts/runtime/networked_gameplay/i2s/canonical_world_item_runtime.gd")
const Shell = preload("res://scripts/ui/inventory/networked/earth_pack_shell.gd")
const Profiles = preload("res://scripts/characters/grip_profiles.gd")
const Pick = preload("res://scripts/world/earth/earth_pickaxe.gd")
const START := Vector3(-5, 0, 0)

var _first := Pick.new()
var _third := Pick.new()
var graph := Graph.new()
var world := World.new()
var pack := Shell.new()
var _seq := 0
var _prompt := Label.new()
var _previous_mode := OS.get_environment("DWS_EARTH_MVP")
var _previous_station := OS.get_environment("DWS_EARTH_TEST_START")

func _ready() -> void:
	OS.set_environment("DWS_EARTH_MVP", "1")
	OS.unset_environment("DWS_EARTH_TEST_START")
	super._ready()
	_host.position = START
	facing_yaw = PI
	view_pitch = -.795
	_apply_semantic_motion()
	toggle_view_mode()
	_first_person_camera.add_child(_first)
	_first.setup(true, self)
	add_child(_third)
	_third.setup(false)
	_deck()
	graph.setup("authority/lab", 1, {"playable_sandbox": true, "grip_fixtures": true})
	graph.ensure_player("a")
	graph.execute("a", 1, "lab/start", "inventory.select_hotbar", {"selected_hotbar_index": 0}, {})
	add_child(world)
	world.setup(self, "a", _submit_i2s_command_async)
	add_child(pack)
	pack.setup(null, "a")
	pack.inventory_visibility_changed.connect(_visibility)
	_visibility(false)
	_refresh()

func _exit_tree() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	OS.set_environment("DWS_EARTH_MVP", _previous_mode)
	OS.set_environment("DWS_EARTH_TEST_START", _previous_station)

func _box(at: Vector3, dimensions: Vector3, tint: Color) -> void:
	var b := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = dimensions
	var material := StandardMaterial3D.new()
	material.albedo_color = tint
	mesh.material = material
	b.mesh = mesh
	b.position = START + at
	add_child(b)

func _deck() -> void:
	$DirectionalLight.shadow_enabled = true
	var stripe := Color("e6b967")
	for side in [-1,1]:
		_box(Vector3(0,.001,-1.8+side*.5),Vector3(3.9,.002,.028),stripe)
		_box(Vector3(side*1.95,.001,-1.8),Vector3(.028,.002,1.0),stripe)
		for row in range(-7,8):
			_box(Vector3(side*3,.002,row),Vector3(.09,.002,.52),Color("8ccfc6"))
	for i in range(-6,7):
		_box(Vector3(i*2.2,1.7,-9),Vector3(2.16,3.4,.22),Color("293c47"))
		_box(Vector3(i*2.2,2.9,-8.85),Vector3(1.6,.08,.1),Color("b9f0ea"))
		if i % 3 == 1:
			_box(Vector3(i*2.2,.66,-7.6),Vector3(2,1.32,1.32),Color("a05936"))
			for rib in range(-4,5):
				_box(Vector3(i*2.2+rib*.21,.66,-6.93),Vector3(.07,1.2,.06),Color("834227"))
	_hud_label.text = "ПОЛИГОН    /    01        WASD   Ходьба       V   Камера       Tab   Рюкзак       1 – 0   В руки\nG   Выложить       T   Бросить       F   Свет       Esc   Курсор"
	for label in [_hud_label, _prompt]:
		label.add_theme_constant_override("outline_size", 6)
		label.add_theme_color_override("font_outline_color", Color("0a1b24"))
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hud_label.position = Vector2(38,31)
	_hud_label.add_theme_font_size_override("font_size",20)
	_prompt.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_prompt.add_theme_font_size_override("font_size",23)
	_prompt.position = Vector2(0,433)
	_prompt.size.x = 1600
	$HUD.add_child(_prompt)

func _visibility(open: bool) -> void:
	$HUD.visible = not open
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if open else Input.MOUSE_MODE_CAPTURED

func _refresh() -> void:
	var snapshot := graph.create_snapshot()
	world.accept_snapshot(snapshot)
	pack.accept_snapshot(snapshot)
	var item: Dictionary = graph._items.get(graph._selected_id("a"), {})
	preview_grip = Profiles.kind(item)
	lamp_held = not preview_grip.is_empty()
	flashlight = item.get("lit", false)
	_update_hud(true)

func _v(p: Vector3) -> Dictionary:
	return {"x": p.x, "y": p.y, "z": p.z}

func _forward() -> Vector3:
	return Vector3(sin(facing_yaw), 0, cos(facing_yaw))

func _submit_i2s_command_async(kind: String, payload: Dictionary, _id := "") -> Dictionary:
	_seq += 1
	var pos: Vector3 = _host.position
	var result := graph.execute("a", 1, "lab/%d" % _seq, kind, payload, {
		"player_position": _v(pos), "interaction_origin": _v(pos + .9 * Vector3.UP),
		"view_direction": _v(_forward()), "orientation_yaw": wrapf(facing_yaw + PI, -PI, PI)})
	if result.success:
		_refresh()
	return result

func _focus() -> String:
	var best := .945
	var focus := ""
	var camera := get_viewport().get_camera_3d()
	for id in world.get_presentation_item_ids():
		var target: Vector3 = world.get_presentation(id).global_position
		if target.distance_to(_host.position + Vector3.UP*.9) > 3.65:
			continue
		var score := -camera.global_basis.z.dot(camera.global_position.direction_to(target))
		if score > best:
			focus = id
			best = score
	return focus

func _update_hud(_force: bool) -> void:
	if not pack.is_inside_tree():
		return
	var id := _focus()
	_prompt.text = "•"
	if not id.is_empty():
		var kind := Profiles.kind(graph._items[id])
		var title: String = Profiles.PROFILES[kind].title if kind else graph._items[id].definition_id
		_prompt.text += "\n\n\n\nE    Взять    ·    " + title

func _update_third_person_camera() -> void:
	var center: Vector3 = _host.position + Vector3.UP * 1.13 + _forward().cross(Vector3.UP) * .45
	var direction := _forward() * cos(view_pitch) + Vector3.UP * sin(view_pitch)
	_third_person_camera.position = center - direction * 2.45
	_third_person_camera.look_at(center)

func _process(delta: float) -> void:
	var move := Vector3.ZERO
	if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var forward := _forward()
		move = forward * (int(Input.is_physical_key_pressed(KEY_W)) - int(Input.is_physical_key_pressed(KEY_S)))
		move += forward.cross(Vector3.UP) * (int(Input.is_physical_key_pressed(KEY_D)) - int(Input.is_physical_key_pressed(KEY_A)))
		_host.position = START + (_host.position - START + move.normalized() * delta * 2.0).limit_length(5)
	var motion := "idle" if move.is_zero_approx() else "walk"
	if motion != semantic:
		set_semantic(motion)
	super._process(delta)
	var pick := graph.earth_pick_selected("a")
	_first.visible = pick and view_mode == "FIRST_PERSON"
	_third.visible = pick and view_mode == "THIRD_PERSON"

func _unhandled_input(event: InputEvent) -> void:
	if pack.is_inventory_visible():
		return
	if event is InputEventMouseButton and event.pressed:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		facing_yaw -= event.relative.x * .003
		view_pitch = clampf(view_pitch - event.relative.y * .003, -1.42, .30)
		_apply_semantic_motion()
	if not event is InputEventKey or not event.pressed or event.echo:
		return
	var key: int = event.physical_keycode if event.physical_keycode else event.keycode
	var id := graph._selected_id("a")
	match key:
		KEY_TAB: pack.set_inventory_visible(true)
		KEY_ESCAPE: Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		KEY_V: toggle_view_mode()
		KEY_E:
			var focus := _focus()
			if not focus.is_empty():
				_submit_i2s_command_async("item.pickup", {"item_id": focus})
		KEY_G, KEY_T, KEY_F:
			if not id.is_empty():
				var action: String = {KEY_G: "item.drop", KEY_T: "grip.throw", KEY_F: "grip.toggle"}[key]
				_submit_i2s_command_async(action, {"item_id": id})
		_:
			if key >= KEY_0 and key <= KEY_9:
				pack.select_hotbar((key - KEY_1 + 10) % 10)
