extends "projection.gd"

const SHORTCUTS := ["floor","wall","door","window","roof","cube","table","board","light"]
var model := Model.new()
var net
var active := true
var selected := "cube"
var turn := 0
var fine := false
var target := 0
var preview := []
var invalid := ""
var ghost: Node3D
var overlay: CanvasLayer
var title: Label
var hint: Label
var tips: Label
var dot: Label
var note := ""
var until := 0
var pending := ""
var last_draw := []
var tick := 0
var last_camera: Camera3D
var last_feet := Vector3.ZERO


func _label(parent: Node, size: int, color: Color) -> Label:
	var label := Label.new()
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size",size)
	label.add_theme_color_override("font_color",color)
	parent.add_child(label)
	return label


func _ready() -> void:
	overlay = CanvasLayer.new()
	overlay.layer = 94
	add_child(overlay)
	dot = _label(overlay,24,Color.WHITE)
	dot.text = "+"
	dot.add_theme_constant_override("outline_size",4)
	dot.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	var center := CenterContainer.new()
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	overlay.add_child(center)
	center.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	center.offset_top = -188
	center.offset_bottom = -34
	var panel := PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	center.add_child(panel)
	var style := StyleBoxFlat.new()
	style.bg_color = Color("10242ef2")
	style.set_corner_radius_all(8)
	style.set_content_margin_all(12)
	panel.add_theme_stylebox_override("panel",style)
	var stack := VBoxContainer.new()
	stack.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(stack)
	title = _label(stack,20,Color("97f7d9"))
	hint = _label(stack,16,Color.WHITE)
	var keys := _label(stack,15,Color("ffda93"))
	keys.text = "1  Пол     2  Стена     3  Вход     4  Окно     5  Крыша     6  Куб     7  Верстак     8  Стенд     9  Свет"
	tips = _label(stack,15,Color("cae0e8"))
	tips.text = "Колесо  Все детали     R  Поворот     G  Шаг     ЛКМ  Поставить     ПКМ  Убрать\nX  Снять узел     C  Чертёж     Z  Отмена     B  Выйти из стройки"


func bind(runtime) -> void:
	if net!=runtime:
		pending = ""
		if is_instance_valid(net) and net.workshop_changed.is_connected(_sync):
			net.workshop_changed.disconnect(_sync)
		net = runtime
		net.workshop_changed.connect(_sync)
		if not net.workshop_frame.is_empty():
			_sync()


func _say(message: String) -> void:
	note = message
	until = Time.get_ticks_msec()+1800


func _invalidate() -> void:
	preview = []
	target = 0
	invalid = "Наведите на площадку"
	last_draw = []
	tick = 0
	if ghost!=null:
		ghost.hide()


# Console commands can follow one another while the scene process is paused.
func _resample() -> void:
	_invalidate()
	if active and overlay.visible and is_instance_valid(last_camera):
		aim(last_camera,last_feet)


func _sync() -> void:
	var state: Dictionary = net.workshop_frame
	if state.ack==0 and state.get("joined",false):
		pending = ""
		selected = "cube"
	model.load_frame(state)
	apply(model,false)
	_invalidate()
	if state.ack>0:
		if state.note!="":
			_say(state.note)
		else:
			if pending=="take":
				selected = "held"
				turn = state.held[0].t
			if pending=="copy":
				selected = "copy"
				turn = state.book[0].t
			_say({"put":"Установлено","take":"Узел в руках","remove":"Деталь убрана","copy":"Чертёж сохранён","undo":"Действие отменено"}.get(pending,"Готово"))
		pending = ""
	if selected=="held" and state.held.is_empty():
		selected = "cube"
	if selected=="copy" and state.book.is_empty():
		selected = "cube"


func choices() -> Array:
	var result := Parts.LABELS.keys()
	if not net.workshop_frame.get("book",[]).is_empty():
		result.append("copy")
	if not net.workshop_frame.get("held",[]).is_empty():
		result.append("held")
	return result


func command(args: Array) -> Dictionary:
	if net==null or net.workshop_frame.is_empty():
		return {"success":false,"error_code":"WORKSHOP_NOT_READY"}
	if args.is_empty() or args==["status"]:
		var data := model.snapshot()
		data["book"] = net.workshop_frame.book
		data["held"] = net.workshop_frame.held
		data["catalog"] = choices()
		data["pending"] = pending
		data["reason"] = net.workshop_frame.note
		data["preview"] = preview
		data["target"] = target
		data["blocked"] = invalid
		return {"success":true,"details":data,"output":"Мастерская · %d деталей · версия %d"%[model.rows.size(),model.revision]}
	if args.size()==2 and args[0]=="select" and args[1] in choices():
		selected = args[1]
		_resample()
		return {"success":true,"output":selected}
	if args==["place"]:
		if not active or not overlay.visible or preview.is_empty() or not invalid.is_empty():
			return {"success":false,"error_code":"WORKSHOP_BLOCKED","output":invalid}
		args = preview
	if pending!="" or not Model.valid(args) or not net.workshop_edit(args,model.revision):
		return {"success":false,"error_code":"WORKSHOP_COMMAND_REJECTED"}
	pending = args[0]
	return {"success":true,"output":"Команда отправлена на сервер"}


func input(event: InputEvent) -> bool:
	if net==null or net.workshop_frame.is_empty():
		return false
	if event is InputEventKey and event.pressed and not event.echo:
		var key: int = event.physical_keycode if event.physical_keycode else event.keycode
		if key==KEY_B:
			active = not active
			_invalidate()
			return true
		if not active:
			return false
		match key:
			KEY_R: turn = (turn+1)%4
			KEY_G: fine = not fine
			KEY_X,KEY_C: command(["take" if key==KEY_X else "copy",str(target)])
			KEY_Z: command(["undo"])
			_:
				if key<KEY_1 or key>KEY_9:
					return false
				selected = SHORTCUTS[key-KEY_1]
		_resample()
		return true
	if not active or not event is InputEventMouseButton or Input.mouse_mode!=Input.MOUSE_MODE_CAPTURED:
		return false
	if event.pressed:
		match event.button_index:
			MOUSE_BUTTON_LEFT:
				if invalid.is_empty():
					command(["place"])
				else:
					_say(invalid)
			MOUSE_BUTTON_RIGHT: command(["remove",str(target)])
			MOUSE_BUTTON_WHEEL_UP,MOUSE_BUTTON_WHEEL_DOWN:
				var list := choices()
				selected = list[posmod(list.find(selected)+(1 if event.button_index==MOUSE_BUTTON_WHEEL_DOWN else -1),list.size())]
				_resample()
	return true


func ray(origin: Vector3, direction: Vector3) -> Dictionary:
	var at := origin+direction*Model.REACH
	var normal := Vector3.UP
	var id := 0
	if direction.y<-.001:
		at = origin+direction*minf(Model.REACH,-origin.y/direction.y)
	for key in model.shapes:
		for box: AABB in model.shapes[key]:
			var hit = box.intersects_ray(origin,direction)
			if hit==null or origin.distance_squared_to(hit)>=origin.distance_squared_to(at)+.000001:
				continue
			at = hit
			id = key
			var local := (at-box.get_center())/box.size
			var axis := local.abs().max_axis_index()
			normal = Vector3.ZERO
			normal[axis] = signf(local[axis])
	return {"at":at,"normal":normal,"id":id}


func aim(camera: Camera3D, feet: Vector3) -> void:
	last_camera = camera
	last_feet = feet
	var tr := global_transform.affine_inverse()*camera.global_transform
	var hit := ray(tr.origin,-tr.basis.z)
	target = hit.id
	var template: Array = []
	if selected in ["copy","held"]:
		template = net.workshop_frame["book" if selected=="copy" else "held"]
	var kind: String = selected if template.is_empty() else template[0].k
	var at: Vector3 = hit.at
	var normal: Vector3 = hit.normal
	var base := model.get_part(target)
	if base.get("k")=="floor":
		normal = Vector3.UP
	var parent := target
	var angle := turn
	var step := 5 if fine else 25
	if kind in ["floor","roof"]:
		step = 5 if fine else 200
	elif kind in Parts.PANELS and not fine:
		step = 100
	var point := Vector3(snappedi(roundi(at.x*100),step),0,snappedi(roundi(at.z*100),step))
	if step==200:
		point.z = snappedi(roundi(at.z*100)+100,200)-100
	if kind=="floor":
		parent = 0
	elif kind=="roof":
		point.y = 250
		parent = 0
		for row in model.rows:
			if row.k in ["wall","window","door","pillar"] and absf(row.x-point.x)<=100 and absf(row.z-point.z)<=100:
				parent = row.id
				break
	elif kind in ["cube","block"] and normal.y==0:
		parent = 0
		var half := 25 if kind=="cube" else 50
		if normal.x!=0:
			point.x = roundi(at.x*100+half*normal.x)
		else:
			point.z = roundi(at.z*100+half*normal.z)
	elif kind in Parts.MOUNT and normal.y==0:
		angle = [Vector3.BACK,Vector3.RIGHT,Vector3.FORWARD,Vector3.LEFT].find(normal)
		var offset := -Parts.bounds(kind).position.z*100
		if normal.x!=0:
			point.x = roundi(at.x*100+offset*normal.x)
		else:
			point.z = roundi(at.z*100+offset*normal.z)
		point.y = snappedi(roundi((at.y-Parts.bounds(kind).size.y*.5)*100),step)
	elif normal.y>0 and not base.is_empty() and base.k!="floor":
		point.y = roundi(at.y*100)
		if not fine and base.k in ["cube","block","pillar","board"]:
			point.x = base.x
			point.z = base.z
	else:
		parent = 0
	var spec := {"x":int(point.x),"y":int(point.y),"z":int(point.z),"t":angle,"parent":parent,"k":selected}
	var group := Model.expand(spec,model.serial,template,selected=="held")
	invalid = model.check(group,feet,[feet])
	if target==0 and at.y>.02:
		invalid = "Наведите на площадку"
	preview = ["put",selected,str(spec.x),str(spec.y),str(spec.z),str(angle),str(parent)]
	var key := [preview,invalid]
	if last_draw!=key:
		last_draw = key
		if ghost!=null:
			ghost.free()
		ghost = Node3D.new()
		add_child(ghost)
		for row in group:
			ghost.add_child(part(row,false,"yes" if invalid.is_empty() else "no"))
	var description: String = Parts.LABELS.get(selected,"Чертёж" if selected=="copy" else "Снятый узел")
	title.text = "МАСТЕРСКАЯ     /     %s     ·     %d°     ·     %d см     ·     %d из %d"%[description,angle*90,step,model.rows.size(),Model.LIMIT]
	var focus := "Площадка" if base.is_empty() else "%s  №%d"%[Parts.LABELS[base.k],target]
	var status := "Можно установить" if invalid.is_empty() else invalid
	hint.text = focus+"     /     "+(note if Time.get_ticks_msec()<until else status)
	hint.modulate = Color.WHITE if invalid.is_empty() else Color("ffca92")


func refresh(camera: Camera3D, enabled: bool) -> void:
	overlay.visible = active and enabled and not net.workshop_frame.is_empty()
	if not overlay.visible and not preview.is_empty():
		_invalidate()
	if ghost!=null:
		ghost.visible = overlay.visible
	if not overlay.visible or camera==null or Time.get_ticks_msec()<tick:
		return
	tick = Time.get_ticks_msec()+34
	var p: Dictionary = net.get_local_player_record().get("position",{})
	if not p.is_empty():
		aim(camera,Vector3(p.x,p.y,p.z))
