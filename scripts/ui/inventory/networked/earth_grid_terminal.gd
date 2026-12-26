extends Control
## A terminal pins one grid identity. The pack shell owns all slot operations.
const Registry = preload("res://scripts/world/earth/earth_grid_registry.gd")
const MINT := Color("88e4ca")
const TEXT := Color("eff6fa")
const DIM := Color("adc4cf")
const GOLD := Color("ffca7c")
const TABS := ["Устройства","Инвентарь","Производство"]
const ERRORS := {"GRID_STALE":"Состав изменился, повторите","GRID_INVALID_NAME":"Проверьте название",
	"GRID_ACCESS_DENIED":"Изменения доступны владельцу","GRID_OUT_OF_REACH":"Подойдите ближе",
	"GRID_PARK_REQUIRED":"Припаркуйте багги","GRID_NOT_LOCAL":"Грид недоступен",
	"ITEM_INTERACTION_OCCLUDED":"Нет прямой видимости","CONTAINER_NOT_FOUND":"Хранилище недоступно"}
var shell
var board
var app
var registry := Registry.new()
var row := {}
var tab := 0
var selected := ""
var wanted := ""
var access := ""
var contact := false
var containers := {}
var search := LineEdit.new()
var scroll := ScrollContainer.new()
var entries := VBoxContainer.new()
var tabs := []
var action: Button
var root_button: Button
var fold_button: Button
var rename := LineEdit.new()
var save_name: Button
var power: Button
var expanded := true
var notice := ""
var edit_op := ""
var original := ""
var selected_button: Button
var backdrop := ColorRect.new()
var next_refresh := 0
var last_list := []
var storage := {}
var opening := ""
var requested_id := ""
var confirmed_id := ""
var rejection := ""


func _button(parent: Node, caption: String, callback: Callable, rect := Rect2()) -> Button:
	var button := Button.new()
	button.text = caption
	button.focus_mode = Control.FOCUS_NONE
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	button.add_theme_font_size_override("font_size",23)
	button.add_theme_color_override("font_color",TEXT)
	var style := StyleBoxFlat.new()
	style.bg_color = Color("203744")
	style.set_corner_radius_all(7)
	style.content_margin_left = 18
	style.content_margin_right = 18
	button.add_theme_stylebox_override("normal",style)
	var hover := style.duplicate() as StyleBoxFlat
	hover.bg_color = Color("325561")
	button.add_theme_stylebox_override("hover",hover)
	button.pressed.connect(callback)
	parent.add_child(button)
	button.position = rect.position
	button.custom_minimum_size = rect.size
	button.size = rect.size
	return button


func _highlight(button: Button, active: bool) -> void:
	button.get_theme_stylebox("normal").bg_color = Color("19605a") if active else Color("203744")
	button.add_theme_color_override("font_color",MINT if active else TEXT)


func setup(host) -> void:
	shell = host
	board = host.board
	app = host.get_parent()
	backdrop.color = Color("07141df7")
	backdrop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	host.add_child(backdrop)
	host.move_child(backdrop,0)
	backdrop.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	backdrop.hide()
	host.add_child(self)
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	mouse_filter = MOUSE_FILTER_IGNORE
	for i in TABS.size():
		tabs.append(_button(self,"%d    %s"%[i+1,TABS[i]],switch_tab.bind(i),Rect2(32+i*274,105,260,56)))
	_button(self,"Закрыть   ×",dismiss,Rect2(1380,26,188,55))
	fold_button = _button(self,"−",_fold,Rect2(52,208,55,56))
	root_button = _button(self,"",_choose.bind(""),Rect2(115,208,457,56))
	root_button.clip_text = true
	root_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	add_child(rename)
	rename.max_length = 48
	rename.position = Vector2(666,278)
	rename.size = Vector2(540,56)
	rename.add_theme_font_size_override("font_size",25)
	rename.text_submitted.connect(_rename)
	save_name = _button(self,"Сохранить",func(): _rename(rename.text),Rect2(1230,278,280,56))
	power = _button(self,"",_toggle_power,Rect2(666,726,414,62))
	search.placeholder_text = "Поиск по названию и состоянию"
	search.clear_button_enabled = true
	search.add_theme_font_size_override("font_size",23)
	add_child(search)
	search.position = Vector2(52,281)
	search.size = Vector2(520,53)
	search.text_changed.connect(func(_s): _list())
	add_child(scroll)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.add_child(entries)
	entries.size_flags_horizontal = SIZE_EXPAND_FILL
	action = _button(self,"Открыть хранилище  →",switch_tab.bind(1),Rect2(666,733,390,64))
	hide()


func begin(target: Dictionary, page: int, part_id: String) -> void:
	row = target
	selected = part_id if part_id else target.get("passenger_part","")
	expanded = true
	original = display_name()
	rename.text = original
	notice = ""
	wanted = ""
	rejection = ""
	last_list.clear()
	search.clear()
	scroll.scroll_vertical = 0
	board.terminal_mode = true
	backdrop.show()
	show()
	shell.set_inventory_visible(true)
	switch_tab(page)
	if page == 0 and is_instance_valid(selected_button):
		scroll.ensure_control_visible.call_deferred(selected_button)


func dismiss() -> void:
	shell.set_inventory_visible(false)


func finish() -> void:
	hide()
	backdrop.hide()
	confirmed_id = ""
	board.terminal_mode = false
	board.terminal_ready = false
	board.terminal_cargo = false
	board._cancel()
	row = {}
	last_list.clear()


func _input(event: InputEvent) -> void:
	if not visible or not event is InputEventKey or not event.pressed:
		return
	var key: int = event.physical_keycode if event.physical_keycode else event.keycode
	if key in [KEY_ESCAPE,KEY_TAB] or (key == KEY_G and event.alt_pressed):
		if key == KEY_ESCAPE and not board.cursor.is_empty():
			board._cancel()
		else:
			dismiss()
	elif search.has_focus() or rename.has_focus():
		return
	elif key in [KEY_1,KEY_2,KEY_3]:
		switch_tab(key-KEY_1)
	else:
		return
	get_viewport().set_input_as_handled()


func switch_tab(page: int) -> void:
	tab = page
	board._cancel()
	board.terminal_cargo = page == 1
	search.release_focus()
	search.visible = page == 0
	scroll.visible = page != 2
	scroll.position = Vector2(52,350) if page == 0 else Vector2(1240,265)
	scroll.size = Vector2(520,468) if page == 0 else Vector2(310,545)
	scroll.scroll_vertical = 0
	action.visible = page == 0
	for i in tabs.size():
		_highlight(tabs[i],i == page)
	rejection = ""
	_refresh()


func _choose(id: String) -> void:
	if tab == 0:
		selected = id
	else:
		wanted = id
		board._cancel()
		rejection = ""
	_refresh()


func display_name() -> String:
	return row.grid_name if row.get("grid_name","") else row.title


func _is_device(part: Dictionary) -> bool:
	return part.get("device",false) or part.has("container_id")


func device_count() -> int:
	return row.members.filter(_is_device).size()


func block_count() -> int:
	return row.members.size()-device_count()


func _fold() -> void:
	expanded = not expanded
	if not expanded:
		selected = ""
	_refresh()


func _rename(value: String) -> void:
	value = value.strip_edges()
	if value.is_empty():
		notice = "Введите название"
		return
	_edit("grid_name",value)


func _toggle_power() -> void:
	_edit("grid_enabled",not row.get("enabled",true))


func _edit(field: String, value) -> void:
	if not edit_op.is_empty() or not shell._pending.is_empty():
		notice = "Дождитесь ответа сервера"
		return
	rename.release_focus()
	if row.has("workshop_id"):
		if app._workshop.model.revision != row.revision:
			notice = "Состав изменился, повторите"
			return
		var args := [field,str(row.workshop_id),str(value)]
		var reply: Dictionary = app._workshop.command(args)
		notice = reply.get("output","Команда недоступна")
		if reply.success:
			edit_op = "workshop"
		return
	var payload := {"mount_id":"grid/"+row.id+"/settings","grid_revision":row.revision}
	payload[field] = value
	var result: Dictionary = shell._submit("item.mount",payload)
	if result.get("pending",false):
		edit_op = result.operation_id
		notice = "Сохраняем…"
	else:
		notice = "Не удалось отправить команду"


func _controls() -> void:
	var current := _current()
	if current.is_empty() or not _is_device(current):
		selected = ""
	var root: bool = tab == 0 and selected.is_empty()
	var editable: bool = row.has("rig") or row.has("workshop_id") or row.id.begins_with("item/earth/chest/")
	var permitted: bool = access == "OK"
	root_button.visible = tab == 0
	fold_button.visible = tab == 0
	root_button.text = display_name()
	root_button.tooltip_text = root_button.text
	_highlight(root_button,selected.is_empty())
	fold_button.text = "−" if expanded else "+"
	search.visible = tab == 0 and expanded
	scroll.visible = search.visible or tab == 1
	rename.visible = root and editable
	save_name.visible = rename.visible
	rename.editable = permitted
	save_name.disabled = not permitted or edit_op != ""
	power.visible = root and row.has("enabled")
	power.disabled = save_name.disabled
	power.text = "Отключить грид" if row.get("enabled",true) else "Включить грид"
	_highlight(power,not row.get("enabled",true))
	if not rename.has_focus() and original != display_name():
		original = display_name()
		rename.text = original
	action.position.x = 1110 if root else 666
	action.visible = tab == 0 and not containers.is_empty()


func _list() -> void:
	var rows := []
	if tab == 0:
		var query := search.text.strip_edges().to_lower()
		for part in row.get("members",[]):
			if not _is_device(part):
				continue
			var title := _title(part)
			var state := _state(part)
			if query.is_empty() or (title+" "+state+" "+part.id).to_lower().contains(query):
				rows.append([part.id,title+"    "+state,part.id == selected])
	elif tab == 1:
		for cid in containers:
			rows.append([cid,"Сундук "+str(containers[cid])+"    "+str(storage.get(cid,"")),cid == wanted])
	if last_list == [tab,rows]:
		return
	last_list = [tab,rows]
	for child in entries.get_children():
		entries.remove_child(child)
		child.queue_free()
	selected_button = null
	for data in rows:
		var b := _button(entries,data[1],_choose.bind(data[0]),Rect2(0,0,0,56))
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.clip_text = true
		b.tooltip_text = data[1]
		_highlight(b,data[2])
		if data[2]:
			selected_button = b
	if rows.is_empty():
		var empty := Label.new()
		empty.text = ("Нет устройств" if search.text.is_empty() else "Нет совпадений") if tab == 0 else "Нет контейнеров"
		empty.add_theme_font_size_override("font_size",22)
		entries.add_child(empty)


func _state(part: Dictionary) -> String:
	if part.has("container_id"):
		return storage.get(part.container_id,"")
	if part.slot and not part.get("device",false):
		return "Закреплён"
	return part.status.replace("Номинал ","")


func _title(part: Dictionary) -> String:
	var id: String = part.id
	if id in ["front_bar","rear_bar"]:
		return "Передний бампер" if id == "front_bar" else "Задний бампер"
	if id.begins_with("motor_") or id.begins_with("wheel_"):
		var side := "лев." if id.ends_with("_l") else "прав."
		var axle := "перед." if "_front_" in id else "зад."
		return ("Двигатель" if id.begins_with("motor_") else "Колесо")+" · "+axle+" "+side
	if part.get("container_id","") != "":
		return "Сундук "+str(containers.get(part.container_id,1))
	return part.label + ("  ·  "+part.id.get_file() if row.parts.get(part.label,0)>1 else "")


func _current() -> Dictionary:
	for part in row.members:
		if part.id == selected:
			return part
	return {}


func _refresh() -> void:
	containers.clear()
	for part in row.members:
		if part.get("container_id","") != "":
			containers[part.container_id] = containers.size()+1
	if not containers.has(wanted) or tab == 0:
		wanted = _current().get("container_id",containers.keys().front() if containers else "")
	var local: Vector3 = row.pose.affine_inverse()*row.feet
	contact = false
	for bounds: AABB in row.boxes:
		if local.distance_squared_to(local.clamp(bounds.position,bounds.end)) <= 16.0:
			contact = true
			break
	access = "OK" if contact else "GRID_OUT_OF_REACH"
	if row.has("rig"):
		if row.owner != "" and row.owner != shell._actor:
			access = "GRID_ACCESS_DENIED"
		elif not row.parked and (tab == 1 or not row.get("seated",false)):
			access = "GRID_PARK_REQUIRED"
	if access != "OK":
		confirmed_id = ""
		rejection = ""
	elif rejection:
		access = rejection
	var confirmed: bool = wanted != "" and confirmed_id == wanted and board.chest_id == wanted
	if tab == 1 and wanted and access == "OK" and not confirmed and not opening and not shell._pending:
		var result: Dictionary = shell._submit("container.open",{"container_id":wanted})
		if result.get("pending",false):
			requested_id = wanted
			opening = result.operation_id
		elif not result.success:
			rejection = result.get("error_code","CONTAINER_NOT_FOUND")
	board.terminal_ready = access == "OK" and confirmed and not opening
	_controls()
	_list()
	board.queue_redraw()
	queue_redraw()


func completed(result: Dictionary) -> void:
	var op: String = result.get("operation_id","")
	if not op or op != shell._pending:
		return
	var error: String = result.get("error_code","")
	if op == edit_op:
		edit_op = ""
		notice = "Сохранено" if result.status == "SUCCEEDED" else ERRORS.get(error,"Изменение отклонено · "+error)
		next_refresh = 0
		return
	if op == opening:
		opening = ""
		if result.status == "SUCCEEDED" and visible:
			confirmed_id = requested_id
		elif requested_id == wanted:
			rejection = error if error else "CONTAINER_NOT_FOUND"
		requested_id = ""
	elif visible and result.status != "SUCCEEDED" and ERRORS.has(error):
		# Visibility can change without a distance change. Re-open on retry.
		confirmed_id = ""
		rejection = error
		board.terminal_ready = false
	next_refresh = 0


func _process(_delta: float) -> void:
	if not visible or Time.get_ticks_msec() < next_refresh:
		return
	next_refresh = Time.get_ticks_msec()+220
	var runtime = app.m3_multiplayer_client_runtime
	var camera = get_viewport().get_camera_3d()
	if not app._m3_attached or runtime == null or camera == null or app._range == null:
		dismiss()
		return
	var pos: Dictionary = runtime.get_local_player_record().get("position",{})
	if pos.is_empty():
		dismiss()
		return
	var feet: Vector3 = runtime.earth_soil.map.point(pos.x,pos.y,pos.z)
	if row.get("seated",false):
		registry.seated(app,feet)
	else:
		registry.inspect(app,camera,feet)
	if edit_op == "workshop" and app._workshop.pending == "":
		notice = app._workshop.net.workshop_frame.get("note","")
		if notice == "":
			notice = "Сохранено"
		edit_op = ""
	if not registry.records.has(row.id):
		dismiss()
		return
	row = registry.records[row.id].duplicate()
	row.feet = feet
	_refresh()


func _text(value: String, x: int,y: int, font_size: int, color := TEXT, width := 900) -> void:
	draw_string(ThemeDB.fallback_font,Vector2(x,y),value,HORIZONTAL_ALIGNMENT_LEFT,width,font_size,color)


func _draw() -> void:
	if row.is_empty():
		return
	var mass := "%.1f кг"%row.kg if row.kg >= 0 else "Масса неизвестна"
	_text(display_name(),32,59,39,TEXT,410)
	_text(row.id,34,87,18,DIM,415)
	_text("%s    ·    %d деталей    ·    %s"%[mass,Registry.member_count(row),"Владелец "+row.owner if row.owner else "Без владельца"],460,56,23,DIM,590)
	_text("В пределах 4 м" if contact else "Вне контакта",1100,56,22,MINT if contact else GOLD,265)
	var hint: String = ERRORS.get(access,access) if access != "OK" else "1–3   Вкладки      ·      Tab / Esc   Закрыть"
	if tab == 0 and selected.is_empty():
		if notice:
			hint = notice
		elif row.get("seated",false) and access == "OK":
			hint = "За рулём    ·    Tab / Esc   Вернуться к управлению"
	_text(hint,32,880,22,GOLD if access != "OK" else DIM)
	if tab == 1:
		draw_rect(Rect2(1220,184,348,656),Color("112632"))
		_text("Хранилища  ·  %d"%containers.size(),1240,232,26,MINT)
		if opening:
			_text("Открываем…",1250,804,20,GOLD)
		return
	if tab == 2:
		draw_rect(Rect2(32,184,1536,656),Color("112632"))
		_text("ПРОИЗВОДСТВО",80,260,22,MINT)
		_text("Нет производственных устройств",80,365,40)
		_text("На этой конструкции пока нет станков для сборки.",80,425,26,DIM)
		return
	draw_rect(Rect2(32,184,560,656),Color("10232f"))
	draw_rect(Rect2(612,184,956,656),Color("132a36"))
	var part := _current()
	if part.is_empty():
		_overview()
		return
	_text("УСТРОЙСТВО     /     "+display_name(),666,249,22,MINT,845)
	_text(_title(part) if part else row.title,666,325,42,TEXT,835)
	_text(row.status,666,380,23,DIM,830)
	if not part:
		return
	var dimensions: Vector3 = part.bounds.size
	var fields := [["Состояние",("Закреплён" if part.slot and not part.get("device",false) else part.status) if part.status else "В составе грида"],
		["Масса","%.2f кг"%part.kg if part.kg>=0 else "Нет данных"],
		["Размеры","%.2f × %.2f × %.2f м"%[dimensions.x,dimensions.y,dimensions.z]],
		["Идентификатор",part.id]]
	if part.slot and row.has("rig") and is_instance_valid(row.rig):
		var support: String = row.rig.mounts.get(part.slot,{}).get("support","")
		for parent in row.members:
			if support and support in [parent.id,parent.slot]:
				fields.append(["Опора",_title(parent)])
				break
	if part.has("container_id") and fields.size() < 5:
		fields.append(["Занято ячеек",storage.get(part.container_id,"—")])
	var y := 432
	for field in fields:
		draw_line(Vector2(666,y-30),Vector2(1510,y-30),Color("36505c"))
		_text(field[0],666,y,22,DIM,245)
		_text(str(field[1]),935,y,22,TEXT,575)
		y += 60

func _overview() -> void:
	_text("ГРИД     /     "+row.title,666,249,22,MINT,840)
	if not rename.visible:
		_text(display_name(),666,323,36,TEXT,840)
	var fields := [["Владелец",row.owner if row.owner else "Не назначен"],
		["Устройства",str(device_count())],
		["Строительные детали",str(block_count()) if row.members else "Нет данных"],
		["Хранилища",str(containers.size())]]
	if row.has("enabled"):
		fields.append(["Питание","Включено" if row.enabled else "Отключено"])
	var y := 402
	for field in fields:
		draw_line(Vector2(666,y-32),Vector2(1510,y-32),Color("36505c"))
		_text(field[0],666,y,22,DIM,295)
		_text(field[1],990,y,22,TEXT,510)
		y += 54
	_text(row.status,666,682,21,MINT,845)
