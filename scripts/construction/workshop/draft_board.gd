extends Control

# Elevation editor. Mouse and agent drags share the same centimetre coordinates.
const Plan = preload("blueprint.gd")
const Parts = preload("parts.gd")
const INK := Color("102330")
const WELL := Color("162f3e")
const TEXT := Color("ecf4f1")
const SUB := Color("acbfcb")
const MINT := Color("80e8c5")
const GOLD := Color("ffca75")
const RED := Color("ff9f86")
const AREA := Rect2(315,138,740,526)
const STEPS := [25,10,5,1,50]
const GUIDES := [
	["panel",0,0,0,200,75,20,"paint",""],
	["beam",0,75,0,25,125,20,"trim",""],
	["beam",175,75,0,25,125,20,"trim",""],
	["panel",0,200,0,200,50,20,"paint",""]
]
const FIELDS := ["Слева","Снизу","В глубину","Ширина","Высота","Толщина"]
var pieces := []
var chosen := -1
var marked := []
var history := []
var part_kind := 0
var finish := 0
var step := 25
var thickness := 20
var title := "Секция 1"
var editing := -1
var fresh := false
var buttons := []
var over := ""
var start := Vector2i.ZERO
var end := Vector2i.ZERO
var dragging := false
var guide := false
var message := ""
var plans := []
var shelf := false
var page := 0
var confirm := ""
var waiting := false
var group_id := 0
signal action(op: String, value: String)


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	hide()


func open(names: Array, library: bool) -> void:
	plans = names
	shelf = library
	editing = -1
	dragging = false
	confirm = ""
	waiting = false
	message = ""
	page = 0
	show()
	if pieces.is_empty():
		_unique_name()
	queue_redraw()


func _unique_name() -> void:
	var i := 1
	while ("Секция %d" % i) in plans:
		i += 1
	title = "Секция %d" % i


func remember() -> void:
	history.append(pieces.duplicate(true))
	if history.size()>40:
		history.pop_front()


func replace(value: Array) -> void:
	remember()
	pieces = value.duplicate(true)
	chosen = pieces.size()-1
	marked.clear()
	guide = false
	shelf = false
	_unique_name()
	queue_redraw()


func insert(value: Array) -> void:
	if pieces.size()+value.size()>Plan.LIMIT:
		message = "Слишком много деталей"
		return
	var offset := Plan.size_cm(pieces).x
	if offset+Plan.size_cm(value).x>Plan.EXTENT:
		message = "Для вставки справа нужно больше места"
		return
	group_id += 1
	var result := pieces.duplicate(true)
	for p in value.duplicate(true):
		p[1] += offset
		p[8] = "n%d_" % group_id + p[8]
		result.append(p)
	replace(result)


func _scale() -> float:
	return minf(size.x/1500.0,size.y/820.0)


func _origin() -> Vector2:
	return (size-Vector2(1500,820)*_scale())*.5


func pixels() -> float:
	var extent := Plan.size_cm(pieces)
	return minf(700.0/maxi(350,extent.x),500.0/maxi(275,extent.y))


func base() -> Vector2:
	return AREA.position+Vector2(20,AREA.size.y-14)


func _label(at: Vector2,s: String,sz:=22,color:=TEXT,width:= -1.0,align:=HORIZONTAL_ALIGNMENT_LEFT) -> void:
	draw_string(ThemeDB.fallback_font,at,s,align,width,sz,color)


func _button(r: Rect2,s: String,key: String,on:=false,strong:=false) -> void:
	buttons.append([r,key])
	var bg := MINT if strong else (Color("285362") if on or over==key else Color("203d4e"))
	draw_rect(r,bg)
	if on or key==over:
		draw_rect(r,MINT,false,2)
	_label(r.position+Vector2(0,r.size.y*.5+7),s,21,INK if strong else (MINT if on else TEXT),r.size.x,HORIZONTAL_ALIGNMENT_CENTER)


func _draw() -> void:
	buttons.clear()
	draw_rect(Rect2(Vector2.ZERO,size),Color("08141ce8"))
	draw_set_transform(_origin(),0,Vector2.ONE*_scale())
	draw_rect(Rect2(0,0,1500,820),INK)
	_label(Vector2(32,54),"МАСТЕРСКАЯ",28,MINT)
	_button(Rect2(315,16,230,54),"Конструктор","draft",not shelf)
	_button(Rect2(554,16,258,54),"Заготовки  ·  %d" % plans.size(),"shelf",shelf)
	_button(Rect2(1212,16,258,54),"Esc   Вернуться","close")
	draw_line(Vector2(30,88),Vector2(1470,88),Color("35515d"),2)
	if shelf:
		_draw_shelf()
	else:
		_draw_draft()
	if message!="":
		draw_rect(Rect2(315,746,875,55),INK)
		_label(Vector2(315,782),message,22,GOLD,860)
	if waiting:
		_label(Vector2(34,783),"Сохраняю…",22,GOLD)


func _draw_shelf() -> void:
	_label(Vector2(34,138),"Мои заготовки",28)
	_label(Vector2(315,136),"Вставка добавит составные детали справа на текущий чертёж.",22,SUB)
	if plans.is_empty():
		_label(Vector2(318,350),"Пока нет заготовок. Нарисуйте секцию и сохраните её под своим именем.",24)
	for i in range(page*8,mini(page*8+8,plans.size())):
		var y := 170+68*(i%8)
		draw_rect(Rect2(30,y,1440,63),WELL)
		_label(Vector2(50,y+42),str(plans[i]),25,TEXT,556)
		for j in 4:
			var op: String = ["use","edit","insert","forget"][j]
			var key := op+":"+str(i)
			var text: String = ["Поставить","Изменить","Вставить","Точно удалить?" if confirm==key else "Удалить"][j]
			_button(Rect2(626+j*210,y+7,202,49),text,key,false,j==0)
	if plans.size()>8:
		_button(Rect2(32,745,243,52),"Ещё  →" if page==0 else "←  Назад","page")


func _draw_draft() -> void:
	_label(Vector2(32,130),"ДЕТАЛЬ",20,SUB)
	for i in Plan.SHAPES.size():
		_button(Rect2(30,153+i*53,250,47),Plan.TITLES[i],"kind:"+str(i),part_kind==i)
	_label(Vector2(32,458),"ОТДЕЛКА",20,SUB)
	for i in 8:
		var r := Rect2(31+(i%4)*64,478+floori(i/4.0)*56,54,44)
		buttons.append([r,"color:"+str(i)])
		draw_rect(r,Color(Parts.PALETTE[Plan.COLORS[i]]))
		if finish==i:
			draw_rect(r.grow(4),MINT,false,3)
	_button(Rect2(30,612,250,52),"Окно по шагам","guide",guide)
	_button(Rect2(30,675,250,50),"Чистый лист","new")
	_button(Rect2(30,740,250,50),"Отменить","undo")
	_label(Vector2(316,124),"ВИД СПЕРЕДИ    /    см",19,SUB)
	for i in STEPS.size():
		var s: int = STEPS[i]
		_button(Rect2(680+76*i,95,69,36),str(s),"step:"+str(i),step==s)
	draw_rect(AREA,Color("0b1c28"))
	var px := pixels()
	var pitch := maxi(5,step)
	for x in range(0,mini(600,floori(700/px))+1,pitch):
		var a := base()+Vector2(x*px,0)
		draw_line(a,a-Vector2(0,500),Color("345467") if x%50==0 else WELL,1.0)
	for y in range(0,mini(600,floori(500/px))+1,pitch):
		var a := base()-Vector2(0,y*px)
		draw_line(a,a+Vector2(700,0),Color("345467") if y%50==0 else WELL,1.0)
	for i in pieces.size():
		var p: Array = pieces[i]
		var box := _rect(p)
		var c := Color(Parts.PALETTE[p[7]])
		var border := GOLD if i in marked else (MINT if i==chosen else Color("607d8b"))
		if p[0]=="wedge":
			draw_colored_polygon(PackedVector2Array([box.position,Vector2(box.position.x,box.end.y),box.end]),c)
		else:
			draw_rect(box,c)
		draw_rect(box,border,false,3 if i==chosen or i in marked else 1.5)
		if box.size.x>34 and box.size.y>30:
			_label(box.position+Vector2(7,23),str(i+1),19,INK if c.get_luminance()>.4 else TEXT)
	var ghost := guide_piece()
	if not ghost.is_empty():
		draw_rect(_rect(ghost),Color("80e8c538"))
		draw_rect(_rect(ghost),MINT,false,2)
	if dragging:
		draw_rect(_rect(drag_piece()),GOLD,false,3)
	var ext := Plan.size_cm(pieces)
	_label(Vector2(315,698),"%d деталей     /     %d × %d × %d см" % [pieces.size(),ext.x,ext.y,ext.z],22,MINT)
	if guide and not ghost.is_empty():
		_button(Rect2(774,672,280,51),"Добавить   %d / 4" % (pieces.size()+1),"next",false,true)
	elif not marked.is_empty():
		_button(Rect2(738,672,316,51),"Сохранить выбранные","subset")
	else:
		_label(Vector2(748,698),"Shift + щелчок   Выделить",20,SUB)
	_label(Vector2(315,778),"Тяните по сетке. Щелчок — выбор. Shift — группа. ПКМ — удалить.",21,SUB)
	_label(Vector2(1088,128),"НАЗВАНИЕ",20,SUB)
	_button(Rect2(1087,145,383,54),title+("│" if editing==0 else ""),"field:0",editing==0)
	_label(Vector2(1088,239),"Деталь  %d" % (chosen+1) if chosen>=0 else "Задайте толщину",23,MINT)
	for i in range(1,7):
		var y := 255+(i-1)*58
		_label(Vector2(1088,y+33),FIELDS[i-1],21)
		var value := str(pieces[chosen][i]) if chosen>=0 else (str(thickness) if i==6 else "—")
		_button(Rect2(1234,y,53,48),"−","minus:"+str(i))
		_button(Rect2(1294,y,115,48),value+("│" if editing==i else ""),"field:"+str(i),editing==i)
		_button(Rect2(1416,y,54,48),"+","plus:"+str(i))
	_button(Rect2(1087,617,186,50),"Повернуть","rotate")
	_button(Rect2(1281,617,189,50),"Удалить","remove")
	_button(Rect2(1087,682,383,57),"Сохранить и поставить","save",false,true)


func _rect(p: Array) -> Rect2:
	return Rect2(base()+Vector2(p[1],-p[2]-p[5])*pixels(),Vector2(p[4],p[5])*pixels())


func _snap(at: Vector2) -> Vector2i:
	var v := (at-base())*Vector2(1,-1)/pixels()
	var point := Vector2i(v.snapped(Vector2.ONE*step))
	# Prefer a real edge when a dimension does not divide the current pitch.
	for axis in 2:
		var best := minf(9/pixels(),step*.48)
		for p in pieces:
			for pos in [p[axis+1],p[axis+1]+p[axis+4]]:
				if absf(v[axis]-pos)<best:
					best = absf(v[axis]-pos)
					point[axis] = pos
	return point.clamp(Vector2i.ZERO,Vector2i.ONE*Plan.EXTENT)


func drag_piece() -> Array:
	var low := start.min(end)
	var dim := (end-start).abs()
	return [Plan.SHAPES[part_kind],low.x,low.y,0,dim.x,dim.y,dim.x if part_kind==3 else thickness,Plan.COLORS[finish],""]


func guide_piece() -> Array:
	return GUIDES[pieces.size()] if guide and pieces.size()<4 else []


func add_piece(p: Array) -> void:
	if pieces.size()>=Plan.LIMIT:
		message = "Достигнут предел деталей"
		return
	remember()
	chosen = pieces.size()
	pieces.append(p.duplicate())
	marked.clear()
	if guide and pieces.size()==4:
		guide = false
		message = "Проём готов. Задайте имя и сохраните секцию."
	queue_redraw()


func _remove() -> void:
	if chosen>=0:
		remember()
		pieces.remove_at(chosen)
		chosen = -1
		marked.clear()
		guide = false


func _set_value(i: int,value: int) -> void:
	value = clampi(value,0 if i<4 else 1,600)
	if i==6:
		thickness = maxi(value,1)
	if chosen>=0:
		remember()
		pieces[chosen][i] = value
		if pieces[chosen][0]=="cylinder" and i in [4,6]:
			pieces[chosen][4] = value
			pieces[chosen][6] = value


func _save(subset: bool) -> void:
	var source := pieces
	if subset:
		source = []
		for i in marked:
			source.append(pieces[i])
	message = Plan.validate(source)
	if message=="":
		action.emit("save",title)


func click(key: String) -> void:
	message = ""
	editing = -1
	var op := key.get_slice(":",0)
	var i := int(key.get_slice(":",1))
	if key!=confirm:
		confirm = ""
	match op:
		"close": action.emit("close","")
		"shelf","draft": shelf = op=="shelf"
		"page": page = 1-page
		"use","insert","edit": action.emit(op,plans[i])
		"forget":
			if confirm==key:
				action.emit(op,plans[i])
			else:
				confirm = key
		"field":
			editing = i
			fresh = true
		"kind":
			part_kind = i
			chosen = -1
		"step": step = i
		"color":
			finish = i
			if chosen>=0:
				remember()
				pieces[chosen][7] = Plan.COLORS[i]
		"plus","minus":
			if chosen>=0 or i==6:
				var v: int = pieces[chosen][i] if chosen>=0 else thickness
				_set_value(i,v+(step if op=="plus" else -step))
		"rotate":
			if chosen>=0:
				remember()
				var p: Array = pieces[chosen]
				var old: int = p[4]
				p[4] = p[5]
				p[5] = old
				if p[0]=="cylinder":
					p[6] = p[4]
		"guide","new":
			replace([])
			guide = op=="guide"
			if guide:
				message = "Соберите четыре детали кнопкой «Добавить»"
		"next":
			if not guide_piece().is_empty():
				add_piece(guide_piece())
		"undo":
			if not history.is_empty():
				pieces = history.pop_back()
				chosen = -1
				marked.clear()
				guide = false
		"remove": _remove()
		"save","subset":
			if op=="save":
				marked.clear()
			_save(op=="subset")
	queue_redraw()


func handle(event: InputEvent) -> void:
	if waiting:
		return
	if event is InputEventKey and event.pressed:
		if event.keycode==KEY_ESCAPE:
			action.emit("close","")
		elif editing>=0 and event.keycode in [KEY_ENTER,KEY_KP_ENTER]:
			editing = -1
		elif editing==0:
			if event.keycode==KEY_BACKSPACE:
				title = title.left(-1)
			elif event.unicode>=32:
				title = (("" if fresh else title)+String.chr(event.unicode)).left(24)
			fresh = false
		elif editing>0 and (chosen>=0 or editing==6):
			var value := str(pieces[chosen][editing] if chosen>=0 else thickness)
			if event.unicode in range(48,58):
				_set_value(editing,int(("" if fresh else value)+String.chr(event.unicode)))
				fresh = false
			elif event.keycode==KEY_BACKSPACE:
				_set_value(editing,int(value.left(-1)))
		queue_redraw()
		return
	if not event is InputEventMouse:
		return
	var at: Vector2 = (event.position-_origin())/_scale()
	over = ""
	for pair in buttons:
		if pair[0].has_point(at):
			over = pair[1]
			break
	if dragging:
		end = _snap(at)
		if event is InputEventMouseButton and not event.pressed:
			dragging = false
			if start.x!=end.x and start.y!=end.y:
				guide = false
				add_piece(drag_piece())
	elif event is InputEventMouseButton and event.pressed:
		if over!="" and event.button_index==MOUSE_BUTTON_LEFT:
			click(over)
		elif AREA.has_point(at) and not shelf and event.button_index in [MOUSE_BUTTON_LEFT,MOUSE_BUTTON_RIGHT]:
			message = ""
			editing = -1
			chosen = -1
			for i in range(pieces.size()-1,-1,-1):
				var rect := _rect(pieces[i])
				if rect.has_point(at) and rect.size.x>10 and rect.size.y>10 and not rect.grow(-4).has_point(at):
					continue
				if _rect(pieces[i]).has_point(at):
					chosen = i
					finish = Plan.COLORS.find(pieces[i][7])
					part_kind = Plan.SHAPES.find(pieces[i][0])
					break
			if event.button_index==MOUSE_BUTTON_RIGHT:
				_remove()
			elif event.shift_pressed and chosen>=0:
				if chosen in marked:
					marked.erase(chosen)
				else:
					marked.append(chosen)
			elif chosen<0:
				start = _snap(at)
				end = start
				dragging = true
	queue_redraw()
