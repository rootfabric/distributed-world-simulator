extends CanvasLayer

const Registry = preload("earth_grid_registry.gd")
const Movement = Registry.Station.Movement
const Sockets = Registry.Rig.Sockets
const TOOLS := {Sockets.PANEL:"panel",Sockets.BEAM:"beam",Sockets.MATERIAL:"block",Registry.Station.DEFINITION:"chest",Sockets.SEAT:"seat",Sockets.WRENCH:"wrench"}
var ghost := MeshInstance3D.new()
var box_preview := BoxMesh.new()
var seat_preview := Node3D.new()
var paint := StandardMaterial3D.new()
var selected_container_id := ""
var placement_item_id := ""
var _placement := {}
var _turn := 0
var _seat_turn := 0
var _source
var _held := {}
var _actor := ""
var registry := Registry.new()
var text := Label.new()
var outline := MeshInstance3D.new()
var lines := ImmediateMesh.new()
var ink := StandardMaterial3D.new()
var detail_ink := StandardMaterial3D.new()
var next_sample := 0
var selected_id := ""
var selected_part := ""
var selected_slot := ""
var selected_revision := 0
var selected_local := Vector3.ZERO
var selected_hit_local := Vector3.ZERO
var _row := {}
var _index := 0
var _pinned := false
var _note := ""
var _until := 0


func start(world: Node3D) -> void:
	layer = 96
	world.add_child(self)
	world.add_child(outline)
	outline.mesh = lines
	outline.add_child(ghost)
	ghost.mesh = box_preview
	ghost.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	paint.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	paint.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	ghost.material_override = paint
	ghost.add_child(seat_preview)
	Sockets.draw(seat_preview,{"kind":"seat","size":Sockets.SIZE.seat,"at":Vector3.ZERO})
	for mesh in seat_preview.get_child(0).get_children():
		mesh.material_override = paint
		mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	outline.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	ink.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	ink.albedo_color = Color("73f4ce")
	detail_ink.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	detail_ink.albedo_color = Color("ffcb58")
	detail_ink.no_depth_test = true
	var panel := PanelContainer.new()
	add_child(panel)
	panel.position = Vector2(16,228)
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var style := StyleBoxFlat.new()
	style.bg_color = Color("0c202cf2")
	style.set_content_margin_all(14)
	style.set_corner_radius_all(8)
	panel.add_theme_stylebox_override("panel",style)
	text.mouse_filter = Control.MOUSE_FILTER_IGNORE
	text.add_theme_font_size_override("font_size",16)
	text.add_theme_color_override("font_color",Color("dafaf4"))
	panel.add_child(text)
	close()


func close() -> void:
	hide()
	_note = ""
	display({})
	next_sample = 0


func show_note(message: String) -> void:
	_note = message
	_until = Time.get_ticks_msec()+3000
	next_sample = 0


func input(event: InputEvent) -> bool:
	if not visible or _row.is_empty():
		return false
	if event is InputEventKey and event.pressed and not event.alt_pressed and ghost.visible and _row.get("held",{}).get("kind") != "module":
		if (event.physical_keycode if event.physical_keycode else event.keycode) == KEY_R:
			if not event.echo:
				if _row.get("held",{}).get("kind") == "seat":
					_seat_turn = (_seat_turn+1)%4
				else:
					_turn = (_turn+1)%4
				display(_row)
			return true
	var step := 0
	if event is InputEventMouseButton and event.alt_pressed and event.pressed:
		match event.button_index:
			MOUSE_BUTTON_WHEEL_DOWN: step = 1
			MOUSE_BUTTON_WHEEL_UP: step = -1
			_: return false
	elif event is InputEventKey and event.alt_pressed and event.pressed:
		match event.physical_keycode if event.physical_keycode else event.keycode:
			KEY_RIGHT: step = 1
			KEY_LEFT: step = -1
			KEY_0: step = 0
			_: return false
	else:
		return false
	_pinned = step != 0
	if _pinned:
		var count := Registry.member_count(_row)
		for offset in range(1,count+1):
			var index := posmod(_index+step*offset,count)
			var part := Registry.member(_row,index)
			if _using_wrench(_row) and (_wrench_slot(part) == "" or part.id == "back"):
				continue
			selected_part = part.id
			break
	display(_row)
	return true


func _draw_bounds(bounds: AABB, material: Material) -> void:
	lines.surface_begin(Mesh.PRIMITIVE_LINES,material)
	var box := bounds.grow(0.015)
	for corner in 8:
		for bit in [1,2,4]:
			if not (corner & bit):
				lines.surface_add_vertex(box.get_endpoint(corner))
				lines.surface_add_vertex(box.get_endpoint(corner | bit))
	lines.surface_end()


func _using_wrench(row: Dictionary) -> bool:
	return row.has("rig") and row.get("held",{}).get("kind") == "wrench"


func _wrench_slot(part: Dictionary) -> String:
	if part.slot:
		return part.slot
	var key := Sockets.module_key(part.id)
	return "stock_"+key if key else ""


func fixed_part_hint() -> String:
	var part := Registry.member(_row,_index)
	return part.label+" — штатная часть багги. Снять нельзя."


func _wrench_target(row: Dictionary, aim: int) -> int:
	var hit: Dictionary = row.members[aim]
	if hit.slot != "":
		return aim
	# A close view can pick the battery under the seat. Resolve only a
	# unique attachment on that support. Never guess between two items.
	var candidate := -1
	for i in row.members.size():
		var slot: String = row.members[i].slot
		if slot == "" or row.rig.mounts.get(slot,{}).get("support","") != hit.id:
			continue
		if candidate != -1:
			return aim
		candidate = i
	return candidate if candidate != -1 else aim


func _selection(row: Dictionary) -> int:
	if selected_id != row.id or row.get("held",{}).get("kind") == "module":
		_pinned = false
	if _pinned:
		# Keep a chosen wheel or installed device selected across snapshots,
		# even if another member disappeared ahead of it in the list.
		if row.members.is_empty():
			if _index < row.boxes.size():
				return _index
		else:
			for i in row.members.size():
				if row.members[i].id == selected_part and (not _using_wrench(row) or _wrench_slot(row.members[i]) != ""):
					return i
		_pinned = false
	var aim: int = row.get("aim",0)
	return _wrench_target(row,aim) if _using_wrench(row) else aim


func display(row: Dictionary) -> void:
	_row = row
	ghost.hide()
	_placement = {}
	selected_container_id = ""
	placement_item_id = ""
	lines.clear_surfaces()
	outline.visible = not row.is_empty()
	var rows := PackedStringArray()
	if _note and Time.get_ticks_msec() < _until:
		rows.append(_note)
	if row.is_empty():
		selected_id = ""
		selected_part = ""
		selected_slot = ""
		selected_revision = 0
		selected_local = Vector3.ZERO
		selected_hit_local = Vector3.ZERO
		_pinned = false
		rows.append("Осмотр грида     Alt+B  •  закрыть")
		rows.append("Наведите прицел на конструкцию до 8 м")
		text.text = "\n".join(rows)
		return
	_index = _selection(row)
	var part := Registry.member(row,_index)
	selected_id = row.id
	selected_revision = row.revision
	selected_part = part.id
	selected_slot = _wrench_slot(part) if _using_wrench(row) else part.slot
	selected_container_id = part.get("container_id","")
	selected_local = part.bounds.get_center()
	selected_hit_local = row.get("hit",selected_local)
	outline.transform = row.pose
	_draw_bounds(row.bounds,ink)
	_draw_bounds(part.bounds,detail_ink)
	rows.append(row.title+"     •     Alt+B  закрыть")
	rows.append(row.id+"   •   рев. %d" % selected_revision if selected_revision else row.id)
	rows.append("Владелец   "+(row.owner if row.owner else "не назначен"))
	var summary := PackedStringArray()
	for kind in row.parts:
		summary.append("%s × %d" % [kind,row.parts[kind]])
	for i in range(0,mini(12,summary.size()),2):
		rows.append("     ".join(summary.slice(i,i+2)))
	if summary.size() > 12:
		rows.append("Других типов   %d" % (summary.size()-12))
	var count := Registry.member_count(row)
	rows.append("Всего   %d     •     " % count + ("%.1f кг" % row.kg if row.kg >= 0 else "масса неизвестна"))
	if row.status:
		rows.append(row.status)
	rows.append("────   %d / %d   %s   ────" % [_index+1,count,part.label])
	rows.append(part.id+"   •   %.1f кг" % part.kg if part.kg >= 0 else part.id)
	var size: Vector3 = part.bounds.size
	rows.append("%.2f × %.2f × %.2f м" % [size.x,size.y,size.z])
	if part.status:
		rows.append(part.status)
	if part.owner and part.owner != row.owner:
		rows.append("Владелец детали   "+part.owner)
	if count > 1:
		rows.append("Alt+колесо / ← →   выбор     Alt+0   прицел")
	if selected_id.begins_with("earth/buggy/"):
		var wrench: bool = row.get("held",{}).get("kind") == "wrench"
		if wrench:
			if not selected_slot:
				rows.append(fixed_part_hint())
				rows.append("Alt+колесо   выбрать съёмную деталь")
			elif row.owner and row.owner != row.actor:
				rows.append("Снять может только владелец "+row.owner)
			elif not row.parked:
				rows.append("Остановите багги и освободите оба кресла")
			elif row.feet.distance_to(row.pose*selected_local) > 4.0:
				rows.append("Подойдите к детали на расстояние до 4 м")
			else:
				var label: String = Sockets.Modules.NAMES.get(selected_slot.trim_prefix("stock_"),part.label)
				rows.append("ЛКМ   снять • "+label)
		elif selected_slot:
			rows.append("Для снятия выберите гаечный ключ")
		if selected_container_id:
			rows.append("Alt+E   открыть")
		if _pinned:
			rows.append("Alt+0   вернуться к выбору прицелом")
		elif row.get("held",{}).is_empty():
			rows.append("Выберите блок, сундук или кресло в быстром слоте")
		elif not wrench:
			_preview(row,rows)
	elif selected_container_id:
		rows.append("Alt+F   взять сундук с содержимым")
	text.text = "\n".join(rows)


func placement() -> Dictionary:
	return _placement.duplicate(true)


static func held(snapshot: Dictionary, actor: String) -> Dictionary:
	var inv: Dictionary = snapshot.get("inventories",{}).get(actor,{})
	var slots: Array = inv.get("hotbar",[])
	var i := int(inv.get("selected_hotbar_index",-1))
	if i < 0 or i >= slots.size() or not slots[i]:
		return {}
	for item in snapshot.get("items",[]):
		if item.item_id != slots[i] or item.location.kind != "INVENTORY" or item.location.get("player_id") != actor:
			continue
		var key := Sockets.module_part(item.definition_id)
		if key != "":
			return {"kind":"module","key":key,"id":item.item_id}
		if TOOLS.has(item.definition_id) and item.quantity > 0:
			return {"id":item.item_id,"kind":TOOLS[item.definition_id]}
	return {}


func _inventory_changed(snapshot: Dictionary) -> void:
	_held = held(snapshot,_actor)
	next_sample = 0


# Physics obstacles live in the simulation chart, not the camera frame.
static func _obstructed(row: Dictionary, shape: Dictionary) -> bool:
	var box: AABB = Registry.Rig.pose(row.motion)*AABB(shape.at-shape.size*.5,shape.size)
	if box.intersects(AABB(row.player-Vector3(.25,0,.25),Vector3(.5,1.78,.5))):
		return true
	var soil = Movement.earth_floor
	var groups := [Movement.nearby_solids(box)]
	if soil != null:
		groups.append(soil.item_obstacles)
		groups.append(soil.timber_obstacles)
	for group in groups:
		for obstacle in group:
			if box.intersects(Movement.solid_box(obstacle)):
				return true
	for car in Movement.earth_vehicles:
		if car.rig == row.rig:
			continue
		var obstacles: Array[AABB] = []
		car.append_walking_boxes(box,obstacles,"")
		if not obstacles.is_empty():
			return true
	return false


func _preview_module(row: Dictionary, rows: PackedStringArray) -> void:
	var key: String = row.held.key
	var label: String = Sockets.Modules.NAMES[key]
	if row.held.id != Sockets.module_id(row.id,key):
		rows.append(label+" • верните на исходный багги")
		return
	if not row.rig.missing.has(key):
		rows.append(label+" • крепление занято")
		return
	var reason := ""
	if row.owner and row.owner != row.actor:
		reason = "Доступ только владельцу"
	elif not row.parked:
		reason = "Остановите багги и освободите кресла"
	for part in row.rig.model.parts:
		if Sockets.module_key(part.key) != key:
			continue
		_draw_bounds(AABB(part.center-part.size*.5,part.size),detail_ink)
		if row.feet.distance_to(row.pose*part.center)>4.0:
			reason = "Подойдите ближе к креплению"
		if part.key == key:
			ghost.position = part.center
			box_preview.size = part.size
			ghost.mesh = box_preview
			seat_preview.hide()
			ghost.show()
	paint.albedo_color = Color("55ff99a6") if not reason else Color("ff4747a6")
	rows.append(label+" • штатное крепление")
	rows.append(reason if reason else "ЛКМ   вернуть на место")
	if reason.is_empty():
		placement_item_id = row.held.id
		_placement = {"factory_slot":"stock_"+key}


func _preview(row: Dictionary, rows: PackedStringArray) -> void:
	var kind: String = row.held.kind
	if kind == "module":
		_preview_module(row,rows)
		return
	var support := selected_slot if selected_slot else selected_part
	# Face away from the driver by default on the rear battery. R rotates
	# relative to this default without affecting chest or block placement.
	var turn := _turn
	if kind == "seat":
		turn = (_seat_turn + (2 if support == "battery" else 0)) % 4
	var data := {"support":support,"hit_mm":Sockets.mm(selected_hit_local),"face":int(row.face),"turn":turn}
	var shape := Sockets.candidate(kind,data)
	if shape.is_empty():
		return
	placement_item_id = row.held.id
	var reason := ""
	if row.owner and row.owner != row.actor:
		reason = "Нет доступа"
	elif not row.parked:
		reason = "Остановите багги и выйдите из него"
	elif row.feet.distance_to(row.pose*shape.at) > 4.0:
		reason = "Подойдите ближе"
	elif kind == "seat" and row.rig.has_passenger_seat():
		reason = "Пассажирское кресло уже установлено"
	elif kind == "seat" and row.face != 2:
		reason = "Установите кресло на верхнюю грань"
	elif Sockets.placement(row.rig,kind,data).is_empty() or (row.has("player") and _obstructed(row,shape)):
		reason = "Место занято или вне границ"
	else:
		_placement = data
	ghost.position = shape.at
	seat_preview.visible = kind == "seat"
	seat_preview.rotation.y = turn*PI*.5
	box_preview.size = shape.size
	ghost.mesh = null if seat_preview.visible else box_preview
	paint.albedo_color = Color("55ff99a6") if not reason else Color("ff4747a6")
	ghost.show()
	if kind == "chest":
		var rotation := Basis(Vector3.UP,_turn*PI*.5)
		var latch: Vector3 = shape.at+rotation*Vector3(0,.192,.397)
		var size := (rotation*Vector3(.11,.15,.026)).abs()
		_draw_bounds(AABB(latch-size*.5,size),detail_ink)
	var label: String = "Пассажирское кресло" if kind == "seat" else Registry.NAMES[kind]
	rows.append("%s   •   R   поворот %d°" % [label,90*turn])
	rows.append(reason if reason else "ЛКМ   установить")


func sample(app, camera: Camera3D, force := false) -> void:
	if not visible or (not force and Time.get_ticks_msec() < next_sample):
		return
	var runtime = app.m3_multiplayer_client_runtime
	var pos: Dictionary = runtime.get_local_player_record().get("position",{})
	if camera == null or pos.is_empty():
		close()
		return
	var map = runtime.earth_soil.map
	var actor: String = runtime.get_local_player_id()
	if _source != runtime or _actor != actor or force:
		if is_instance_valid(_source) and _source.item_graph_updated.is_connected(_inventory_changed):
			_source.item_graph_updated.disconnect(_inventory_changed)
		_source = runtime
		_actor = actor
		_source.item_graph_updated.connect(_inventory_changed)
		_inventory_changed(runtime.get_item_graph_snapshot())
	var row := registry.inspect(app,camera,map.point(pos.x,pos.y,pos.z),_held)
	if row.has("rig"):
		row.actor = actor
		row.player = Vector3(pos.x,pos.y,pos.z)
		row.held = _held
	display(row)
	next_sample = Time.get_ticks_msec() + (40 if ghost.visible else 125)
