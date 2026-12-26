extends "projection.gd"

const Blueprint = Parts.Blueprint
const Snap = preload("section_snap.gd")
var board := preload("draft_board.gd").new()
signal editor_changed(opened: bool)
var editor_request := ""
var marked := []
var room_mode := false
var covered := false
var seam := true
var grid_origin := Vector3.ZERO
var grid_turn := 0
var anchored := false
var snap_label := ""

const SHORTCUTS := ["floor","wall","door","window","roof","cube","table","board","light"]
var model := Model.new()
var net
var active := true
var selected := "cube"
var turn := 0
const GRID_STEPS := [0,1,2,5,10,25,50]
var grid_cm := 0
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
	center.offset_top = -235
	center.offset_bottom = -18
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
	tips.text = "N  Конструктор     L  Заготовки     H  Выделить     K  Контур     Shift+K  С полом и крышей\nPgUp/PgDn  X     Ins/Del  Y     Home/End  Z     Backspace  Сброс     G  Шаг     U  Сетка     J  Стык\nКолесо  Деталь     ЛКМ  Поставить     ПКМ  Убрать     X  Снять     C  Копия     Z  Отмена     B  Выйти\nCtrl+C  Постройка в редактор     Shift+C  Узел в редактор     Shift+X  Убрать опору     B → Кирка  Испытать"
	overlay.add_child(board)
	board.spatial = true
	board.action.connect(_editor_action)


func _capture_editor(id: int,whole: bool) -> bool:
	if pending!="" or board.visible or not active:
		_say("Дождитесь завершения операции")
		return false
	if id<0 and not whole:
		_say("Ctrl+C откроет всё здание в редакторе")
		return false
	if id==0 or (id>0 and model.get_part(id).is_empty()):
		_say("Наведите на установленную деталь мастерской")
		return false
	var pieces: Array
	var draft := {}
	if whole:
		draft = model.grid_draft(id,last_feet)
		if draft.has("error"):
			_say(draft.error)
			return false
		pieces = draft.pieces
	else:
		var tokens := model.subtree(id).map(func(row):return str(row.id))
		pieces = model.capture(tokens,last_feet)
		if pieces.is_empty() or not Blueprint.fits(pieces):
			_say("Подойдите ближе или выделите меньшую часть через H → N")
			return false
	marked.clear()
	_open_editor(false)
	board.spatial = true
	board.replace(pieces,draft.get("site",0),draft.get("stamp",""))
	board.message = "Копия · %d деталей. Исходная постройка останется на месте."%pieces.size()
	if board.source_id:
		board.message = "Копия · %d частей. «Заменить на месте» обновит оригинал."%pieces.size()
	return true


func _turn(axis: int,steps: int) -> void:
	if room_mode and axis!=1:
		room_mode = false
	turn = Parts.pose_id(Basis(Blueprint.Geo.UNITS[axis],steps*PI*.5)*Parts.rotation(turn))


func _open_editor(shelf: bool) -> void:
	_invalidate()
	board.open(net.workshop_frame.get("plans",[]),shelf)
	if not shelf and not marked.is_empty():
		var tokens := marked.map(func(id):return str(id))
		var pieces := model.capture(tokens,last_feet)
		if pieces.is_empty() or not Blueprint.fits(pieces):
			board.message = "Нельзя выделить эту группу. Проверьте дальность и число деталей."
		else:
			board.replace(pieces)
			marked.clear()
	if net.workshop_frame.get("library_error",false):
		board.message = "Проверьте файл библиотеки. Запись отключена."
	editor_changed.emit(true)


func _editor_action(op: String, value: String) -> void:
	if op=="close":
		board.hide()
		editor_changed.emit(false)
		_invalidate()
		return
	var args := [op,value]
	if op in ["save","replace"]:
		if op=="replace":
			args.append_array([str(board.source_id),board.source_stamp])
		for i in board.pieces.size():
			if board.marked.is_empty() or i in board.marked:
				args.append(Blueprint.encode(board.pieces[i]))
	elif op in ["insert","edit"]:
		args[0] = "use"
	if command(args).success:
		board.waiting = true
		editor_request = op
	else:
		board.message = "Проверьте название и дождитесь ответа сервера"
	board.queue_redraw()


func _editor_result(state: Dictionary) -> void:
	board.waiting = false
	board.plans = state.get("plans",[])
	board.confirm = ""
	board.page = mini(board.page,0 if board.plans.size()<=8 else 1)
	board.message = state.note
	if state.note=="":
		match editor_request:
			"insert": board.insert(state.book[0].pieces)
			"edit": board.replace(state.book[0].pieces)
			"save","use","replace": _editor_action("close","")
			"forget": board.message = "Удалено из библиотеки"
	editor_request = ""
	board.queue_redraw()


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
		board.waiting = false
		selected = "cube"
		room_mode = false
		marked.clear()
		if board.visible:
			_editor_action("close","")
		editor_request = ""
	model.load_frame(state)
	apply(model,false)
	marked = marked.filter(func(id):return not model.get_part(id).is_empty())
	_invalidate()
	if state.ack>0:
		if editor_request!="":
			_editor_result(state)
		if state.note!="":
			_say(state.note)
		else:
			if pending=="replace":
				selected = "cube"
				room_mode = false
				turn = 0
				board.source_id = 0
				board.source_stamp = ""
			if pending=="take":
				selected = "held"
				room_mode = false
				turn = state.held[0].t
			if pending in ["copy","group","save","use"]:
				selected = "copy"
				turn = state.book[0].t
				room_mode = false
			_say({"put":"Установлено","take":"Узел в руках","remove":"Деталь убрана","copy":"Скопировано","save":"Сохранено · K для комнаты","replace":"Модуль установлен · Z отменить","room":"Контур готов","undo":"Действие отменено"}.get(pending,"Готово"))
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
		data["colors"] = Blueprint.COLORS
		data["materials"] = Blueprint.Stock.IDS
		data["plans"] = net.workshop_frame.get("plans",[])
		data["editor"] = board.visible
		if board.visible:
			data["draft"] = {"pieces":board.pieces.duplicate(true),"part":board.chosen+1,
				"spatial":board.spatial,"source":board.source_id,"message":board.message,"title":board.title}
		data["selection"] = marked
		data["pending"] = pending
		data["reason"] = net.workshop_frame.note
		data["preview"] = preview
		data["target"] = target
		data["grid_cm"] = grid_cm
		data["orientation"] = Blueprint.Geo.POSES[turn]
		data["buildings"] = model.surfaces.anchors()
		data["blocked"] = invalid
		return {"success":true,"details":data,"output":"Мастерская · %d деталей · версия %d"%[model.rows.size(),model.revision]}
	if args.size()==2 and args[0]=="grid" and args[1].is_valid_int() and int(args[1]) in GRID_STEPS:
		grid_cm = int(args[1])
		_resample()
		return {"success":true,"output":str(grid_cm)}
	if args==["rotate","reset"]:
		turn = 0
		_resample()
		return {"success":true,"output":"xy"}
	if args.size()==3 and args[0]=="rotate" and args[1].to_lower() in ["x","y","z"] and args[2] in ["90","-90","180"]:
		_turn("xyz".find(args[1].to_lower()),int(args[2])/90)
		_resample()
		return {"success":true,"output":Blueprint.Geo.POSES[turn]}
	if args.size()>=2 and args[0]=="editor":
		if board.waiting or not active:
			return {"success":false,"error_code":"WORKSHOP_BUSY"}
		if args[1] in ["capture","node"] and (args.size()==2 or (args.size()==3 and args[2].is_valid_int())):
			if not _capture_editor(target if args.size()==2 else int(args[2]),args[1]=="capture"):
				return {"success":false,"error_code":"WORKSHOP_CAPTURE_REJECTED","output":note}
		elif args.size()==2 and args[1] in ["open","library"]:
			_open_editor(args[1]=="library")
		elif not board.visible or not board.agent_edit(args.slice(1)):
			return {"success":false,"error_code":"WORKSHOP_EDITOR_REJECTED","output":board.message}
		return {"success":true,"output":"Конструктор"}
	if args.size()==2 and args[0]=="layout" and args[1] in ["room","single","cabin","inspect"]:
		active = args[1]!="inspect"
		room_mode = args[1] in ["room","cabin"]
		covered = args[1]=="cabin"
		_resample()
		return {"success":true,"output":"Режим монтажа"}
	if args.size()>2 and args[0] in ["use","forget"]:
		args = [args[0]," ".join(args.slice(1))]
	if args.size()==2 and args[0]=="select" and args[1] in choices():
		selected = args[1]
		_resample()
		return {"success":true,"output":selected}
	if args==["place"]:
		if board.visible or not active or not overlay.visible or preview.is_empty() or not invalid.is_empty():
			return {"success":false,"error_code":"WORKSHOP_BLOCKED","output":invalid}
		args = preview
	if pending!="" or not Model.valid(args) or not net.workshop_edit(args,model.revision):
		return {"success":false,"error_code":"WORKSHOP_COMMAND_REJECTED"}
	pending = args[0]
	return {"success":true,"output":"Команда отправлена на сервер"}


func input(event: InputEvent) -> bool:
	if board.visible:
		board.handle(event)
		return true
	if net==null or net.workshop_frame.is_empty():
		return false
	if event is InputEventKey and event.pressed and not event.echo:
		var key: int = event.physical_keycode if event.physical_keycode else event.keycode
		if key==KEY_B:
			active = not active
			_invalidate()
			return true
		if key==KEY_C and event.ctrl_pressed:
			# B toggles construction. In walking mode the cached target is
			# cleared, so sample the current camera before opening the editor.
			if not active or not target:
				active = true
				tick = 0
				refresh(get_viewport().get_camera_3d(),true)
			_capture_editor(target,true)
			return true
		if not active:
			return false
		if key==KEY_C and event.shift_pressed:
			_capture_editor(target,false)
			return true
		match key:
			KEY_N,KEY_L:
				_open_editor(key==KEY_L)
				return true
			KEY_H:
				if target<=0:
					marked.clear()
				elif target in marked:
					marked.erase(target)
				else:
					marked.append(target)
			KEY_J: seam = not seam
			KEY_U:
				var row := model.get_part(target)
				anchored = not row.is_empty()
				grid_origin = Vector3(row.x,row.y,row.z) if anchored else Vector3.ZERO
				grid_turn = row.t if anchored and row.t<4 else 0
				if model.surfaces.sites.has(target):
					grid_origin = model.surfaces.sites[target].origin*100
					anchored = true
				turn = grid_turn
			KEY_K:
				if selected=="copy" and net.workshop_frame.book.size()==1 and net.workshop_frame.book[0].k=="section":
					room_mode = not room_mode or covered!=event.shift_pressed
					covered = event.shift_pressed
				else:
					_say("Сначала выберите секцию в библиотеке L")
			KEY_PAGEUP,KEY_PAGEDOWN: _turn(0,1 if key==KEY_PAGEUP else -1)
			KEY_R,KEY_INSERT,KEY_DELETE: _turn(1,-1 if key==KEY_DELETE else 1)
			KEY_HOME,KEY_END: _turn(2,1 if key==KEY_HOME else -1)
			KEY_BACKSPACE: turn = 0
			KEY_G: grid_cm = GRID_STEPS[posmod(GRID_STEPS.find(grid_cm)+(-1 if event.shift_pressed else 1),GRID_STEPS.size())]
			KEY_X: command(["cut" if event.shift_pressed else "take",str(target)])
			KEY_C: command(["copy",str(target)])
			KEY_Z: command(["undo"])
			_:
				if key<KEY_1 or key>KEY_9:
					return false
				selected = SHORTCUTS[key-KEY_1]
				room_mode = false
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
				room_mode = false
				_resample()
	return true


func ray(origin: Vector3,direction: Vector3) -> Dictionary:
	return model.ray(origin,direction)


static func _axis_label(vector: Vector3) -> String:
	var axis := vector.abs().max_axis_index()
	return ("+" if vector[axis]>0 else "−")+"XYZ"[axis]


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
	var room: bool = room_mode and selected=="copy" and kind=="section" and template.size()==1
	snap_label = "Сетка детали" if anchored else "Сетка"
	if kind=="section" and not seam:
		snap_label += " без стыка"
	var ground_tile: bool = base.get("k")=="floor" and base.parent==0 and base.t<4
	if ground_tile:
		normal = Vector3.UP
	var parent := target
	var angle := turn
	var step := grid_cm
	if not step:
		step = 200 if kind in ["floor","roof"] else (100 if kind in Parts.PANELS else 25)
	var point := Vector3(snappedi(roundi(at.x*100),step),0,snappedi(roundi(at.z*100),step))
	if anchored:
		point = Snap.grid(at,grid_origin,grid_turn,step)
		point.y = 0
	elif step==200:
		point.z = snappedi(roundi(at.z*100)+100,200)-100
	if room:
		angle = turn if turn<4 else 0
		parent = 0
		snap_label = "Комната 2 × 2" if covered else "Контур 2 × 2"
	elif kind=="section" and seam and base.get("k")=="section" and normal.y==0 and turn<4 and base.t<4 and base.parent==0 and base.get("title")==template[0].title and base.pieces==template[0].pieces:
		point = Snap.join(base,template[0],at,angle)
		parent = base.parent
		snap_label = "Стык" if angle%2==base.t%2 else "Угол"
	elif target!=0 and not ground_tile and (target<0 or angle>=4 or normal.y<=0 or base.k=="floor" or kind in ["floor","roof"]):
		var supports: Array = model.surfaces.sites[target].boxes if target<0 else model.shapes[target]
		step = grid_cm if grid_cm else 5
		if normal.y==0:
			var facing := [Vector3.BACK,Vector3.RIGHT,Vector3.FORWARD,Vector3.LEFT].find(normal)
			var initial: int = 0 if template.is_empty() or template[0].t>=4 else template[0].t
			angle = Parts.pose_id(Parts.rotation(facing)*Parts.rotation(turn)*Parts.rotation(initial).transposed())
		var root: Dictionary = Model.expand({"k":selected,"x":0,"y":0,"z":0,"t":angle,"parent":target},model.serial,template)[0]
		point = Snap.mount(root,at,normal,hit.face,supports,grid_origin if anchored else Vector3.ZERO,step)
		snap_label = "Стена" if normal.y==0 else ("Потолок" if normal.y<0 else "Опора")
	elif kind=="floor":
		parent = 0
	elif kind=="roof":
		point.y = 250
		parent = 0
		for row in model.rows:
			if row.k in ["wall","window","door","pillar","section"] and absf(row.x-point.x)<=100 and absf(row.z-point.z)<=100:
				parent = row.id
				break
	elif normal.y>0 and not base.is_empty() and not ground_tile:
		point.y = roundi(at.y*100)
		if kind=="section" and seam:
			var sample: Dictionary = template[0].duplicate()
			sample.merge({"x":0,"y":0,"z":0,"t":angle},true)
			point = Snap.features(point,hit.face,Parts.envelope(sample),normal,step*.55)
			snap_label = "Грань"
		if not grid_cm and base.k in ["cube","block","pillar","board"]:
			point.x = base.x
			point.z = base.z
	else:
		parent = 0
	var spec := {"x":int(point.x),"y":int(point.y),"z":int(point.z),"t":angle,"parent":parent,"k":selected}
	if parent==0 and angle>=4 and kind!="roof":
		var sample: Dictionary = Model.expand(spec,model.serial,template)[0]
		var bounds := Parts.envelope(sample)
		spec.x -= roundi(bounds.get_center().x*100)-int(point.x)
		spec.z -= roundi(bounds.get_center().z*100)-int(point.z)
		spec.y -= roundi(bounds.position.y*100)
	var group := Blueprint.perimeter(spec,template[0],model.serial,2,2,covered) if room else Model.expand(spec,model.serial,template,selected=="held")
	invalid = model.check(group,feet,[feet])
	if not room and parent>0 and net!=null and net.has_method("get_local_player_id") and not model.can_edit(parent,net.get_local_player_id()):
		invalid = "Изменять эту конструкцию может только владелец"
	if hit.get("tilted",false):
		invalid = "Выберите плоскую грань"
	if room and covered and group.is_empty():
		invalid = "Нужна ширина 200 см. K — только контур"
	if target==0 and at.y>.02:
		invalid = "Наведите на площадку"
	preview = ["put",selected,str(spec.x),str(spec.y),str(spec.z),Parts.turn_token(angle),str(parent)]
	if room:
		preview = ["cabin" if covered else "room",str(spec.x),str(spec.z),str(angle),"2","2"]
	var key := [preview,invalid]
	if last_draw!=key:
		# Keep the mesh instances while moving a whole module. A state
		# update invalidates the preview, including changes to the library.
		if kind=="section" and not room and group.size()==1 and ghost!=null and not last_draw.is_empty() and last_draw[0].slice(0,2)==preview.slice(0,2) and last_draw[1].is_empty()==invalid.is_empty():
			ghost.get_child(0).transform = Parts.pose(group[0])
		else:
			if ghost!=null:
				ghost.free()
			ghost = Node3D.new()
			add_child(ghost)
			for row in group:
				ghost.add_child(part(row,false,"yes" if invalid.is_empty() else "no"))
		last_draw = key
	var description: String = Parts.LABELS.get(selected,"Чертёж" if selected=="copy" else "Снятый узел")
	if kind=="section":
		description = template[0].title
	title.text = "МАСТЕРСКАЯ     /     %s     ·     %s     ·     %s  %d см     ·     %d объектов"%[description,("%d°"%(angle*90) if angle<4 else "Верх "+_axis_label(Parts.rotation(angle).y)+" · Фасад "+_axis_label(Parts.rotation(angle).z)),snap_label,step,model.rows.size()]
	var focus := "Площадка" if base.is_empty() else "%s  №%d"%[Parts.LABELS.get(base.k,base.get("title","Секция")),target]
	if target<0:
		focus = model.surfaces.sites[target].title
	if not marked.is_empty():
		focus += "   •   Выбрано %d → N" % marked.size()
	var status := "Можно установить" if invalid.is_empty() else invalid
	hint.text = focus+"     /     "+(note if Time.get_ticks_msec()<until else status)
	hint.modulate = Color.WHITE if invalid.is_empty() else Color("ffca92")


func refresh(camera: Camera3D, enabled: bool) -> void:
	overlay.visible = active and enabled and not net.workshop_frame.is_empty()
	if board.visible:
		if not overlay.visible:
			_editor_action("close","")
		return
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
