extends "res://scripts/research/surface_cave/landscape.gd"
const Geo = preload("res://scripts/research/surface_cave/geology_field.gd")
const PanelScript = preload("res://scripts/research/surface_cave/geology_panel.gd")
const ORIGINAL := "res://scenes/research/surface_cave/earth_landscape_v1.tscn"
var panel: PanelScript
var show_panel := true
var baseline: MeshInstance3D
var comparing := false
var site := 2
var formation := Geo.GRANITE
var params := Geo.DEFAULTS.duplicate()
var busy := false


func _slot(number: int) -> String:
	if save_folder.is_empty():
		return ""
	var recipe := "%d_%d_%d_%s" % [number, site, formation, "_".join(params)]
	return save_folder.path_join("earth_geology_v1_%s.bin" % recipe)


func _build_terrain() -> bool:
	var source := Geo.new()
	source.configure(site, formation, params)
	terrain.field = source
	terrain.landscape = true
	return terrain.build(local_seed, _slot(local_seed))


func _ready() -> void:
	super._ready()
	if not active:
		return
	var canvas := CanvasLayer.new()
	add_child(canvas)
	canvas.layer = 5
	panel = PanelScript.new()
	canvas.add_child(panel)
	panel.setup(self)
	distance = 40.0
	azimuth = 0.22
	elevation = 0.39
	_sync()
	_view(true)
	_update_hud(0)
	for child in get_children():
		if child is DirectionalLight3D:
			child.rotation_degrees = Vector3(-38, 56, 0)
			child.shadow_bias = 0.07
			child.directional_shadow_max_distance = 85
			child.light_energy = 1.15


func _sync() -> void:
	var source: Geo = terrain.field
	site = Geo.SITES.find(source.location)
	formation = source.mode
	params = source.settings.duplicate()
	panel.sync(source)
	_make_comparison(source)
	print("GEOLOGY_READY seed=", local_seed, " site=", site, " mode=", formation,
		" relief=", source.relief_m, " bodies=", terrain.bodies.size())


func request_seed(number: int) -> void:
	_change(number, site, formation, params)


func change_site(index: int) -> void:
	_change(local_seed, index, formation, panel.values())


func change_mode(index: int) -> void:
	_change(local_seed, site, index, panel.values())


func apply_settings() -> void:
	_change(local_seed, site, formation, panel.values())


func _change(number: int, place: int, kind: int, values: Array) -> void:
	if busy or typing or terrain.tool or number < 0 or number > MAX_SEED:
		return
	if number == local_seed and site == place and formation == kind and params == values:
		return
	if comparing:
		toggle_base()
	var source := Geo.new()
	source.configure(place, kind, values)
	if site == place:
		source.base = terrain.field.get("base")
	site = place
	formation = kind
	params = values.duplicate()
	busy = true
	panel.set_loading(true)
	_rebuild(number, source)


func _swap(job) -> void:
	super._swap(job)
	busy = false
	panel.set_loading(false)
	_sync()


func _view(wide: bool) -> void:
	if comparing:
		toggle_base()
	super._view(wide)
	if not panel:
		return
	if wide:
		cargo.hide()
		terrain.follow(Vector3.ZERO)
	if DisplayServer.get_name() != "headless":
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if wide else Input.MOUSE_MODE_CAPTURED
	captured = true
	panel.visible = wide and show_panel
	_orbit()


func _orbit() -> void:
	super._orbit()
	# Keep the subject centred in the portion not occupied by the controls.
	if panel and panel.visible:
		var w := get_viewport().get_visible_rect().size.x
		overview.h_offset = distance * tan(deg_to_rad(overview.fov * 0.5)) * (w - panel.position.x) / get_viewport().get_visible_rect().size.y
	else:
		overview.h_offset = 0.0


func _unhandled_input(event: InputEvent) -> void:
	if not active or busy:
		return
	if not typing and event is InputEventKey and event.pressed and not event.echo:
		var key: int = event.physical_keycode if event.physical_keycode else event.keycode
		match key:
			KEY_1, KEY_2, KEY_3, KEY_4, KEY_5, KEY_6:
				change_mode(key - KEY_1)
				return
			KEY_Z:
				change_site((site + 1) % Geo.SITES.size())
				return
			KEY_H:
				toggle_base()
				return
			KEY_B:
				trigger_fall()
				return
			KEY_M:
				if not overview.current:
					_view(true)
				else:
					show_panel = not show_panel
				panel.visible = show_panel
				_orbit()
				return
			KEY_ESCAPE:
				if overview.current:
					show_panel = not show_panel
					panel.visible = show_panel
					_orbit()
					return
			KEY_F8:
				get_tree().change_scene_to_file(ORIGINAL)
				return
			KEY_7:
				return
	super._unhandled_input(event)


func trigger_fall() -> void:
	if busy or terrain.tool or comparing or typing or not overview.current:
		return
	var result := terrain.start_tool({"rockfall": true, "position": player.position,
		"normal": Vector3.UP}, player.position, false, true)
	if not result.is_empty():
		_report(result)


func _report(result: Dictionary) -> void:
	if not result.has("rockfall"):
		super._report(result)
		return
	last_edit = result
	notice = "Обвал   •   %d глыб   /   %.1f кг" % [result.support.pieces, result.support.mass_kg]
	notice_left = 4.0
	print("GEOLOGY_FALL ", notice, " contacts=", result.support.faces, " risk=", result.support.risk)


func _update_hud(delta: float) -> void:
	super._update_hud(delta)
	if not panel:
		return
	var source: Geo = terrain.field
	var wide := overview.current
	gravity_label.text = "EARTH    /    %d° с. ш.   %d° в. д.     •     %s    /    перепад %.1f м" % [
		source.location.x, source.location.y, Geo.ZONES[source.zone], source.relief_m]
	scene_title.text = "%s    ·    Сид %d" % ["Исходный рельеф" if comparing else Geo.NAMES[source.mode], local_seed]
	for widget in [inventory_title, inventory, selection]:
		widget.visible = not wide
	if wide:
		grid_info.show()
		grid_info.text = "N / P   сменить сид     Enter   ввести     Z   участок     M   панель"
		info.text = "ЛКМ   вращение      Колесо   масштаб      V   прогулка      H   сравнить      B   обвал      L   пещера"
		info.add_theme_font_size_override("font_size", 15)
		info.position.x = (panel.position.x if panel.visible else get_viewport().get_visible_rect().size.x) * 0.5 - info.size.x * 0.5
		hint.position.x = info.position.x + (info.size.x - hint.size.x) * 0.5
	else:
		info.position.x = (get_viewport().get_visible_rect().size.x - info.size.x) * 0.5
		hint.position.x = (get_viewport().get_visible_rect().size.x - hint.size.x) * 0.5
		info.text = "WASD   ходьба     Shift   бег     ЛКМ   копать     ПКМ   засыпать     T   удар     R   старт     V   обзор     M   параметры"
	panel.compare.text = "H   К породе" if comparing else "H   Исходный"
	panel.detach.disabled = busy or comparing or terrain.tool != null or source.zone == 0
	panel.footer.text = "Окно 64 × 64 м    /    Глыбы  %d" % terrain.bodies.size()
	if comparing:
		panel.footer.text = "Высоты Earth    /    горизонтали 1 м"
	if busy:
		hint.text = "Строится участок   ·   %s   /   %d" % [Geo.NAMES[formation], next_seed]
		panel.footer.text = "Расчёт геометрии…"


func toggle_base() -> void:
	if not overview.current or terrain.tool or busy or not baseline:
		return
	comparing = not comparing
	baseline.visible = comparing
	terrain.visible = not comparing


# A read-only view of the actual sampled surface. Never register a second
# collision or change the player's field, inventory, contacts or save slot.
func _make_comparison(source: Geo) -> void:
	if baseline:
		baseline.queue_free()
	var mesh := SurfaceTool.new()
	mesh.begin(Mesh.PRIMITIVE_TRIANGLES)
	for j in Geo.ROW:
		for i in Geo.ROW:
			var idx := j * Geo.ROW + i
			mesh.set_color(Geo.Materials.TYPES[Geo.Materials.SOIL].tint)
			mesh.add_vertex(Vector3(Geo.ORIGIN.x + i * Geo.STEP, source.base[idx], Geo.ORIGIN.z + j * Geo.STEP))
			if i > 0 and j > 0:
				for v in [idx - Geo.ROW - 1, idx - Geo.ROW, idx, idx - Geo.ROW - 1, idx, idx - 1]:
					mesh.add_index(v)
	mesh.generate_normals()
	baseline = MeshInstance3D.new()
	baseline.mesh = mesh.commit()
	var contour := terrain.stone.duplicate() as ShaderMaterial
	contour.set_shader_parameter("contours", true)
	baseline.material_override = contour
	var horizon := MeshInstance3D.new()
	horizon.mesh = terrain.horizon.mesh
	horizon.material_override = terrain.stone
	baseline.add_child(horizon)
	add_child(baseline)
	baseline.hide()
