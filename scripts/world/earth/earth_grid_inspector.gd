extends CanvasLayer

var registry := preload("earth_grid_registry.gd").new()
var text := Label.new()
var outline := MeshInstance3D.new()
var lines := ImmediateMesh.new()
var ink := StandardMaterial3D.new()
var next_sample := 0
var selected_id := ""


func start(world: Node3D) -> void:
	layer = 96
	world.add_child(self)
	world.add_child(outline)
	outline.mesh = lines
	outline.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	ink.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	ink.albedo_color = Color("73f4ce")
	var panel := PanelContainer.new()
	add_child(panel)
	panel.position = Vector2(16,228)
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var style := StyleBoxFlat.new()
	style.bg_color = Color("0c202cf2")
	style.set_content_margin_all(16)
	style.set_corner_radius_all(8)
	panel.add_theme_stylebox_override("panel",style)
	text.mouse_filter = Control.MOUSE_FILTER_IGNORE
	text.add_theme_font_size_override("font_size",16)
	text.add_theme_color_override("font_color",Color("dafaf4"))
	panel.add_child(text)
	close()


func close() -> void:
	hide()
	selected_id = ""
	outline.hide()
	next_sample = 0


func display(row: Dictionary) -> void:
	selected_id = row.get("id","")
	lines.clear_surfaces()
	outline.visible = not row.is_empty()
	if row.is_empty():
		text.text = "Осмотр грида     Alt+G  •  закрыть\nНаведите прицел на конструкцию до 8 м"
		return
	var rows := PackedStringArray([row.title+"     •     Alt+G  закрыть",row.id,""])
	var count := 0
	for kind in row.parts:
		count += row.parts[kind]
		rows.append("%s   × %d" % [kind,row.parts[kind]])
	if row.parts.size() > 1:
		rows.append("Всего элементов     %d" % count)
	rows.append("Масса     %.1f кг" % row.kg if row.kg >= 0 else "Масса     нет данных")
	if row.status:
		rows.append(row.status)
	text.text = "\n".join(rows)
	lines.surface_begin(Mesh.PRIMITIVE_LINES,ink)
	var box: AABB = row.bounds.grow(0.015)
	for corner in 8:
		for bit in [1,2,4]:
			if not (corner & bit):
				lines.surface_add_vertex(box.get_endpoint(corner))
				lines.surface_add_vertex(box.get_endpoint(corner | bit))
	lines.surface_end()


func sample(app, camera: Camera3D) -> void:
	if not visible or Time.get_ticks_msec() < next_sample:
		return
	next_sample = Time.get_ticks_msec()+125
	var pos: Dictionary = app.m3_multiplayer_client_runtime.get_local_player_record().get("position",{})
	if camera == null or pos.is_empty():
		close()
		return
	var map = app.m3_multiplayer_client_runtime.earth_soil.map
	display(registry.inspect(app,camera,map.point(pos.x,pos.y,pos.z)))
