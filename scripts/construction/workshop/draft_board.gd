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
const FINISHES := ["Краска","Бирюза","Дерево","Каркас","Сигнал","Цинк","Дуб","Настил","Линза","Резина","Заряд",
	"Белый","Чёрный","Алый","Апельсин","Лимон","Лайм","Хвоя","Небо","Синий","Индиго","Фиолетовый","Роза","Песок"]
const BATTERY := [
	["box",0,0,0,60,5,30,"rubber","base"],
	["box",2,5,2,56,32,26,"trim","case"],
	["panel",0,37,0,60,4,30,"frame","case"],
	["cylinder",6,41,10,10,7,10,"zinc","contacts"],
	["cylinder",44,41,10,10,7,10,"safety","contacts"],
	["panel",10,15,28,40,12,2,"rubber","meter"],
	["box",13,17,30,6,8,1,"charge","meter"],
	["box",22,17,30,6,8,1,"charge","meter"],
	["box",31,17,30,6,8,1,"charge","meter"],
	["box",40,17,30,6,8,1,"zinc","meter"]
]
var source_id := 0
var source_stamp := ""
var pieces := []
var chosen := -1
var marked := []
var history := []
var part_kind := 0
var finish := 0
var stock := "sheet"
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
var space := preload("draft_space.gd").new()
var spatial := false
var mesh_tab := false
signal action(op: String, value: String)


func _ready() -> void:
	space.setup(self)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	hide()


func open(names: Array, library: bool) -> void:
	space.finish(self,false)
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
	space.frame(pieces)
	queue_redraw()


func _unique_name() -> void:
	var i := 1
	while ("Секция %d" % i) in plans:
		i += 1
	title = "Секция %d" % i


func remember() -> void:
	history.append([pieces.duplicate(true),source_id,source_stamp,title])
	if history.size()>40:
		history.pop_front()


func replace(value: Array,source := 0,stamp := "") -> void:
	remember()
	source_id = source
	source_stamp = stamp
	pieces = value.duplicate(true)
	chosen = pieces.size()-1
	if chosen>=0:
		finish = Plan.COLORS.find(pieces[chosen][7])
	marked.clear()
	guide = false
	shelf = false
	_unique_name()
	space.frame(pieces)
	queue_redraw()


func insert(value: Array) -> void:
	var offset := Plan.size_cm(pieces).x
	if offset+Plan.size_cm(value).x>Plan.MAX_COORD:
		message = "Для вставки справа нужно больше места"
		return
	group_id += 1
	var result := pieces.duplicate(true)
	for p in value.duplicate(true):
		p[1] += offset
		p[8] = ("n%d_" % group_id + p[8]).left(24)
		result.append(p)
	replace(result,source_id,source_stamp)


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
	_button(Rect2(315,16,176,54),"2D  Чертёж","draft",not shelf and not spatial)
	_button(Rect2(499,16,176,54),"3D  Модель","spatial",not shelf and spatial)
	_button(Rect2(684,16,226,54),"Заготовки  ·  %d" % plans.size(),"shelf",shelf)
	_button(Rect2(919,16,210,54),"Из Blender","import")
	_button(Rect2(1212,16,258,54),"Esc   Вернуться","close")
	draw_line(Vector2(30,88),Vector2(1470,88),Color("35515d"),2)
	if shelf:
		_draw_shelf()
	else:
		_draw_draft()
	if message!="":
		draw_rect(Rect2(315,728,770,72),INK)
		_label(Vector2(315,771),message,19,GOLD,764)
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
	if spatial:
		_button(Rect2(30,101,115,42),"Детали","parts",not mesh_tab)
		_button(Rect2(151,101,129,42),"Цифры +","meshes",mesh_tab)
	else:
		_label(Vector2(32,130),"ДЕТАЛЬ",20,SUB)
	if spatial and mesh_tab:
		for i in 10:
			_button(Rect2(30+(i%5)*51,154+floori(i/5.0)*55,46,49),str(i),"mesh:"+str(i))
		_button(Rect2(30,266,250,45),"+  Шестерня","mesh:10")
		_button(Rect2(30,317,250,45),"+  Звезда","mesh:11")
		_button(Rect2(30,368,250,45),"Табло  0–9","digits")
	else:
		for i in Plan.SHAPES.size():
			_button(Rect2(30,153+i*53,250,47),("+  " if spatial else "")+Plan.TITLES[i],"kind:"+str(i),not spatial and part_kind==i)
	_label(Vector2(32,438),"ЦВЕТ   ·   "+(FINISHES[finish] if finish>=0 else (pieces[chosen][7] if chosen>=0 else FINISHES[0])),19,SUB)
	for i in Plan.COLORS.size():
		var r := Rect2(33+(i%6)*42,451+floori(i/6.0)*31,33,22)
		buttons.append([r,"color:"+str(i)])
		draw_rect(r,Color(Parts.PALETTE[Plan.COLORS[i]]))
		if finish==i:
			draw_rect(r.grow(4),MINT,false,3)
	var current := Plan.Stock.of(pieces[chosen]) if chosen>=0 else stock
	var law = Plan.Stock.profile(current)
	_label(Vector2(32,596),"МАТЕРИАЛ",19,SUB)
	for i in Plan.Stock.IDS.size():
		_button(Rect2(30+(i%3)*85,598+floori(i/3.0)*30,81,28),Plan.Stock.TITLES[i],"stock:"+str(i),Plan.Stock.IDS[i]==current)
	_label(Vector2(32,703),"Смятие %d · Разрыв %d Дж/кг"%[law.dent,law.tear],16,GOLD,249)
	_button(Rect2(30,715,110,39),"Окно","guide",guide)
	_button(Rect2(145,715,135,39),"Аккумулятор","battery")
	_button(Rect2(30,760,110,39),"Очистить","new")
	_button(Rect2(145,760,135,39),"Отменить","undo")
	if spatial:
		space.draw(self)
		_button(Rect2(1090,755,180,44),"Шаг %d см"%step,"pitch")
		_button(Rect2(1280,755,190,44),"Магнит","sticking",space.sticking)
	else:
		_draw_elevation()
	var ext := Plan.size_cm(Plan.normalize(pieces))
	_label(Vector2(315,698),"%d деталей     /     %d × %d × %d см" % [pieces.size(),ext.x,ext.y,ext.z],22,MINT)
	if guide and not guide_piece().is_empty():
		_button(Rect2(774,672,280,51),"Добавить   %d / 4" % (pieces.size()+1),"next",false,true)
	elif not marked.is_empty():
		_button(Rect2(738,672,316,51),"Сохранить выбранные","subset")
	elif spatial:
		_button(Rect2(755,672,150,50),"Вся модель","frame")
		_button(Rect2(914,672,141,50),"Копия","duplicate")
	else:
		_label(Vector2(748,698),"Shift + щелчок   Выделить",20,SUB)
	_draw_properties()


func _draw_elevation() -> void:
	_label(Vector2(316,124),"ВИД СПЕРЕДИ    /    см",19,SUB)
	for i in STEPS.size():
		var s: int = STEPS[i]
		_button(Rect2(680+76*i,95,69,36),str(s),"step:"+str(i),step==s)
	draw_rect(AREA,Color("0b1c28"))
	var px := pixels()
	var pitch := maxi(maxi(5,step),ceili(5/px))
	for x in range(0,mini(Plan.MAX_COORD,floori(700/px))+1,pitch):
		var a := base()+Vector2(x*px,0)
		draw_line(a,a-Vector2(0,500),Color("345467") if x%50==0 else WELL,1.0)
	for y in range(0,mini(Plan.MAX_COORD,floori(500/px))+1,pitch):
		var a := base()-Vector2(0,y*px)
		draw_line(a,a+Vector2(700,0),Color("345467") if y%50==0 else WELL,1.0)
	for i in pieces.size():
		var p: Array = pieces[i]
		var box := _rect(p)
		var c := Color(Parts.PALETTE.get(p[7],p[7]))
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
	_label(Vector2(315,778),"Тяните по сетке. Щелчок — выбор. Shift — группа. ПКМ — удалить.",21,SUB)


func _draw_properties() -> void:
	_label(Vector2(1088,128),"НАЗВАНИЕ",20,SUB)
	_button(Rect2(1087,145,383,54),title+("│" if editing==0 else ""),"field:0",editing==0)
	_label(Vector2(1088,239),"Деталь  %d   ·   см" % (chosen+1) if chosen>=0 else ("Выберите деталь" if spatial else "Задайте толщину"),23,MINT)
	for i in range(1,7):
		var y := 255+(i-1)*(51 if source_id else 58)
		_label(Vector2(1088,y+33),["X","Y","Z","Размер X","Размер Y","Размер Z"][i-1] if spatial else FIELDS[i-1],21)
		var value := str(pieces[chosen][i]) if chosen>=0 else (str(thickness) if i==6 else "—")
		_button(Rect2(1234,y,53,48),"−","minus:"+str(i))
		_button(Rect2(1294,y,115,48),value+("│" if editing==i else ""),"field:"+str(i),editing==i)
		_button(Rect2(1416,y,54,48),"+","plus:"+str(i))
	var row_y := 566 if source_id else 617
	if spatial:
		for i in 3:
			_button(Rect2(1087+68*i,row_y,63,50),"XYZ"[i]+"↻","turn:"+str(i))
	else:
		_button(Rect2(1087,row_y,186,50),"Повернуть","rotate")
	_button(Rect2(1297,row_y,173,50),"Удалить","remove")
	if source_id:
		_button(Rect2(1087,624,383,50),"Заменить на месте","replace")
	_button(Rect2(1087,682,383,57),"Сохранить копию" if source_id else "Сохранить и поставить","save",false,true)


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
	return point.clamp(Vector2i.ZERO,Vector2i.ONE*Plan.MAX_COORD)


func drag_piece() -> Array:
	var low := start.min(end)
	var dim := (end-start).abs()
	return [Plan.SHAPES[part_kind],low.x,low.y,0,dim.x,dim.y,dim.x if part_kind==3 else thickness,Plan.COLORS[maxi(finish,0)],""]


func guide_piece() -> Array:
	return GUIDES[pieces.size()] if guide and pieces.size()<4 else []


func add_piece(p: Array) -> void:
	remember()
	chosen = pieces.size()
	var fresh_piece := p.duplicate()
	if not guide and p.size()<11:
		Plan.Stock.assign(fresh_piece,stock)
	pieces.append(fresh_piece)
	finish = Plan.COLORS.find(p[7])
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
	value = clampi(value,0 if i<4 else 1,Plan.MAX_COORD)
	if i==6:
		thickness = maxi(value,1)
	if chosen>=0:
		remember()
		if i>=4:
			Plan.Geo.resize(pieces[chosen],i-4,value)
		else:
			pieces[chosen][i] = value


func _save(subset: bool) -> void:
	var source := pieces
	if subset:
		source = []
		for i in marked:
			source.append(pieces[i])
	message = Plan.validate(source)
	if message=="":
		action.emit("save",title)


func _insert_mesh(i: int) -> void:
	var kind: String = Plan.Catalog.NAMES[i]
	var dim := Plan.Catalog.dimensions(kind)
	var p := [kind,Plan.size_cm(pieces).x,0,0,dim.x,dim.y,dim.z,Plan.COLORS[maxi(finish,0)],""]
	if chosen>=0:
		var base: Array = pieces[chosen]
		if base[0] in Plan.Catalog.NAMES:
			p[1] = base[1]+base[4]
			p[2] = base[2]
			p[3] = base[3]
		else:
			Plan.Geo.mate(p,base,Vector3.BACK,true)
			p[3] -= 1
	spatial = true
	mesh_tab = true
	guide = false
	step = 1
	add_piece(p)
	space._positive(self)
	space.frame(pieces)


func _number_board() -> void:
	# One shared panel, with each numeral embedded 1 cm into its front.
	var result := [["panel",0,0,0,182,108,6,"frame",""]]
	for i in 10:
		var kind: String = Plan.Catalog.NAMES[i]
		var d := Plan.Catalog.dimensions(kind)
		var x := 23+34*(i%5)-floori(d.x*.5)
		result.append([kind,x,59 if i<5 else 9,5,d.x,d.y,d.z,"paint" if i<5 else "safety",""])
	replace(result)
	chosen = -1
	finish = 0
	spatial = true
	mesh_tab = true
	step = 1
	space.yaw = .32
	space.pitch = -.18
	space.frame(pieces)


func click(key: String) -> void:
	var was_mating := space.mating
	space.finish(self,false)
	message = ""
	editing = -1
	var op := key.get_slice(":",0)
	var i := int(key.get_slice(":",1))
	if key!=confirm:
		confirm = ""
	match op:
		"parts","meshes": mesh_tab = op=="meshes"
		"mesh": _insert_mesh(i)
		"digits": _number_board()
		"close": action.emit("close","")
		"shelf": shelf = true
		"draft","spatial":
			shelf = false
			spatial = op=="spatial"
			space.frame(pieces)
		"tool": space.mode = ["move","rotate","scale"][i]
		"pitch": step = STEPS[(STEPS.find(step)+1)%STEPS.size()]
		"sticking": space.sticking = not space.sticking
		"frame": space.frame(pieces)
		"focus": space.frame([pieces[chosen]] if chosen>=0 else pieces)
		"mate":
			space.mating = not was_mating and chosen>=0 and pieces.size()>1
			if not was_mating:
				message = "Нажмите на грань опоры. Shift сохранит смещение. Esc отменяет." if space.mating else "Сначала выберите одну из двух деталей"
		"duplicate": duplicate_part()
		"import": import_parts(DisplayServer.clipboard_get())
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
			if spatial:
				space.add_part(self,i)
			else:
				chosen = -1
		"step": step = i
		"color":
			finish = i
			if chosen>=0:
				remember()
				var p: Array = pieces[chosen]
				Plan.Stock.assign(p,Plan.Stock.of(p))
				p[7] = Plan.COLORS[i]
		"stock":
			stock = Plan.Stock.IDS[i]
			if chosen>=0:
				remember()
				Plan.Stock.assign(pieces[chosen],stock)
		"plus","minus":
			if chosen>=0 or i==6:
				var v: int = pieces[chosen][i] if chosen>=0 else thickness
				_set_value(i,v+(step if op=="plus" else -step))
		"rotate","turn":
			if chosen>=0:
				remember()
				Plan.Geo.rotate(pieces[chosen],2 if op=="rotate" else i,1)
				space._positive(self)
		"battery":
			mesh_tab = false
			replace(BATTERY)
			step = 1
			spatial = true
			chosen = 4
			finish = Plan.COLORS.find(pieces[chosen][7])
		"guide","new":
			replace([])
			guide = op=="guide"
			if guide:
				message = "Соберите четыре детали кнопкой «Добавить»"
		"next":
			if not guide_piece().is_empty():
				add_piece(guide_piece())
				space.frame(pieces)
		"undo":
			if not history.is_empty():
				var previous: Array = history.pop_back()
				pieces = previous[0]
				source_id = previous[1]
				source_stamp = previous[2]
				title = previous[3]
				space.frame(pieces)
				chosen = mini(chosen,pieces.size()-1)
				if chosen>=0:
					finish = Plan.COLORS.find(pieces[chosen][7])
				marked.clear()
				guide = false
		"remove": _remove()
		"replace":
			if source_id:
				message = Plan.validate(pieces)
				if message=="":
					marked.clear()
					action.emit("replace",title)
		"save","subset":
			if op=="save":
				marked.clear()
			_save(op=="subset")
	queue_redraw()


func duplicate_part() -> void:
	if chosen<0:
		return
	var copy: Array = pieces[chosen].duplicate()
	Plan.Stock.assign(copy,Plan.Stock.of(copy))
	copy[1] += copy[4]
	add_piece(copy)
	space.frame(pieces)


func import_parts(text: String) -> void:
	message = "Скопируйте детали из Blender через скрипт Earth Workshop"
	if text.length()>Plan.EDIT_BYTES or text.strip_edges().left(1)!="{":
		return
	var data = JSON.parse_string(text)
	if not data is Dictionary or data.get("schema")!="earth.parts.v1" or not data.get("pieces") is Array:
		return
	var incoming: Array = []
	for token in data.pieces:
		if not token is String or token.length()>Plan.MAX_TOKEN:
			return
		incoming.append(Plan.decode(token))
	message = Plan.validate(incoming)
	if message!="":
		return
	replace(Plan.normalize(incoming))
	spatial = true
	message = "Импортировано деталей из Blender — %d. Отмена вернёт прежний чертёж."%pieces.size()


# One-based part numbers mirror the inspector. Agents use the same transaction
# and undo path as keyboard edits, without synthesising mouse coordinates.
func agent_edit(args: Array) -> bool:
	if not space.original.is_empty() or dragging:
		return false
	var op: String = args[0]
	if args==["replace"] and source_id and not shelf:
		click("replace")
		return waiting
	if args.size()==2 and op in ["color","material"] and not shelf:
		var index := Plan.COLORS.find(args[1]) if op=="color" else Plan.Stock.IDS.find(args[1])
		if index<0:
			return false
		click(("color:" if op=="color" else "stock:")+str(index))
		return true
	if args.size()==2 and op=="mesh" and args[1] in Plan.Catalog.NAMES and not shelf:
		click("mesh:"+str(Plan.Catalog.NAMES.find(args[1])))
		return true
	if args.size()==1 and op in ["close","guide","next","save","draft","spatial","battery","frame","digits",
			"new","kind:0","kind:1","kind:2","kind:3","kind:4","undo","remove","duplicate"]:
		click(op)
		return op!="save" or waiting
	if not spatial or shelf:
		return false
	if op in ["pick","mate"] and args.size()>=2 and args[1].is_valid_int():
		var index := int(args[1])-1
		if index<0 or index>=pieces.size():
			return false
		if op=="pick" and args.size()==2:
			chosen = index
			finish = Plan.COLORS.find(pieces[index][7])
			queue_redraw()
			return true
		if op=="mate" and args.size()==3 and index!=chosen and chosen>=0:
			var side := ["+X","+Y","+Z","-X","-Y","-Z"].find(args[2].to_upper())
			if side<0:
				return false
			space.attach(self,index,Plan.Geo.UNITS[side],true)
			queue_redraw()
			return true
	if args.size()!=3 or op not in ["move","size","rotate"] or chosen<0 or not args[2].is_valid_int():
		return false
	var axis := ["X","Y","Z"].find(args[1].to_upper())
	var n := int(args[2])
	if axis<0 or n < -Plan.MAX_COORD or n>Plan.MAX_COORD or (op=="size" and n<1) or (op=="rotate" and n%90!=0):
		return false
	space.begin(self,"scale" if op=="size" else op,axis,false)
	space.numeric = str(n)
	space.preview(self,n)
	space.finish(self,true)
	return true


func handle(event: InputEvent) -> void:
	if waiting:
		return
	if event is InputEventKey and event.pressed:
		if editing<0 and event.echo:
			return
		if not shelf and editing<0 and not event.echo:
			if spatial and space.key(self,event):
				queue_redraw()
				return
			if not spatial and event.keycode==KEY_TAB:
				click("spatial")
				return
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
	if spatial and not shelf and space.handle(self,event,at):
		queue_redraw()
		return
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
		elif AREA.has_point(at) and not shelf and not spatial and event.button_index in [MOUSE_BUTTON_LEFT,MOUSE_BUTTON_RIGHT]:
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
					part_kind = maxi(0,Plan.SHAPES.find(pieces[i][0]))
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
