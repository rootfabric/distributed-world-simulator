extends "breach_range.gd"
const Masonry = preload("masonry_world.gd")
const ONE := Vector2(1.125,1.6875)
const TWO := Vector2(3.75,2.0625)
const WORK := 170.0
var outline := Node3D.new()
var stats: Label


func _new_world() -> World:
	return Masonry.new()


func _ready() -> void:
	add_child(outline)
	super._ready()
	get_window().title = "FABRIC    /    Бетонная кладка"


func _hud() -> void:
	_box(24,22,428,96)
	_label(46,35,"FABRIC     /     СТРОИТЕЛЬСТВО",16,MINT)
	_label(45,62,"Бетонная кладка",28,Color.WHITE)
	_box(475,22,508,96)
	state = _label(496,35,"",21,Color.WHITE)
	metric = _label(496,72,"",18,GOLD)
	_box(1007,22,569,96)
	_label(1029,36,"68 блоков     /     172 шва     /     6 × 3 м",19,MINT)
	stats = _label(1029,72,"",18,DIM)
	_box(24,742,1552,136)
	var titles := ["1   3 кг","2   24 кг","3   84 кг","4   Клин","5   Блок","6   Пара"]
	_tools(titles,103)
	angle = _button(792,755,177,"",_turn)
	_button(980,755,115,"R   Швы",_debug)
	_button(1106,755,137,"V   Проход",_walk_mode)
	_button(1254,755,122,"H   Сброс",_reset)
	_button(1387,755,167,"D   Показ",_reset.bind(true))
	setting = _label(46,818,"",19,MINT)
	note = _label(377,818,"",19,GOLD)
	controls = _label(46,849,"",16,DIM)


func _reset(play := false) -> void:
	super._reset(play)
	_choose(4)
	note.text = "Выберите блок левой кнопкой мыши. Пробел повторяет удар по его швам."
	_refresh()


func _choose(i: int) -> void:
	super._choose(i)
	outline.hide()


func _select(i: int) -> void:
	super._select(i)
	if i in [4,5] and tool==i and not walking:
		note.text = "Разрушайте швы вокруг блока." if i==4 else "У пары разрушаются внешние швы. Средний шов остаётся целым."


func _refresh() -> void:
	super._refresh()
	var wall := world as Masonry
	var live := wall.active.size()+wall.debris.active.size()
	var count := wall.sections.size()
	var flag := "Показ" if auto else ("Движение" if live or flights.active or burst else "Покой")
	state.text = "%s     /     Секций   %d     /     Активно   %d"%[flag,count,live]
	var fixed_kg := 0.0
	for item in wall.sections.values():
		if item.fixed:
			fixed_kg += item.kg
	metric.text = ("На опоре   %.1f кг      Снято   %.1f кг"%[fixed_kg,wall.accounted()-fixed_kg]).replace(".",",")
	stats.text = ("Сборка   %.2f мс      Удар   %.2f мс      Пересборок   %d"%[wall.compile_us/1000.0,wall.elapsed/1000.0,wall.recompiles]).replace(".",",")
	if tool in [4,5]:
		setting.text = "Зубило    /    %s"%("1 блок" if tool==4 else "2 блока")
	if not walking and not _gun():
		controls.text = "ЛКМ   выбрать и ударить       Пробел   повторить       1–3, 7   снаряды      B   серия ×6      Колесо   скорость      ПКМ   камера      Z   масштаб"
	var extra: Dictionary = JSON.parse_string(status)
	extra.fixed_kg = fixed_kg
	extra.cuts = wall.cuts
	extra.live = live
	extra.bakes = wall.recompiles
	status = JSON.stringify(extra)


func _focus(point: Vector2) -> Dictionary:
	var item := world.largest()
	if not item:
		return {}
	return {"uid":item.uid,"point":point,"world":world.frame_of(item)*Vector3(point.x,point.y,World.Plate.D)}


func _center() -> Dictionary:
	if _gun() or tool==3:
		# A detached section must not shift the aim of a shot at the wall.
		if _gun() and world.largest() and world.largest().fixed:
			return _focus(Vector2(3,0.93))
		return super._center()
	if selected and world.sections.has(selected.uid):
		return selected.duplicate()
	return _focus(ONE if tool==4 else TWO)


func _highlight(item: Dictionary,point: Vector2) -> void:
	for child in outline.get_children():
		child.free()
	var slab: Masonry.Wall = item.slab
	var block := slab.block_at(point)
	if block<0:
		return
	var layout := Masonry.Wall.layout
	var bounds := layout.blocks[block]
	for id in layout.group(block,tool==5):
		bounds = bounds.merge(layout.blocks[id])
	var dimensions := Vector2(bounds.size)*World.Plate.P
	var mid := Vector2(bounds.get_center())*World.Plate.P
	outline.transform = world.frame_of(item).translated_local(Vector3(mid.x,mid.y,World.Plate.D+0.018))
	for side in [-1,1]:
		Walker._block(outline,Vector3.RIGHT*side*dimensions.x/2,Vector3(0.022,dimensions.y,0.012),"ffac38")
		Walker._block(outline,Vector3.UP*side*dimensions.y/2,Vector3(dimensions.x,0.022,0.012),"ffac38")
	outline.show()


func _act(hit: Dictionary) -> void:
	if _gun() or tool==3 or not hit:
		super._act(hit)
		return
	if walking or flights.active or world.busy():
		return
	var wall := world as Masonry
	var item: Dictionary = wall.sections[hit.uid]
	var result := wall.chisel(hit.uid,hit.point,tool==5,WORK)
	if not result:
		selected.clear()
		outline.hide()
		note.text = "В этой точке нет подходящих соединений. Выберите другой блок."
		_refresh()
		return
	if wall.sections.has(hit.uid):
		selected = hit.duplicate()
		_highlight(item,hit.point)
		note.text = "Осталось работы по швам   %.1f ед.     •     Пробел — продолжить."%result.left
	else:
		selected.clear()
		outline.hide()
		note.text = "Контур разомкнут. Секции без опоры переходят в движение."
	_feedback(hit.world,not outline.visible)


func _demo_step() -> void:
	timer = 0.72
	if stage<=7:
		_choose(4 if stage<=3 else 5)
		_act(_center())
	elif stage<=9:
		_choose(1 if stage==8 else 2)
		_act(_center())
	else:
		auto = false
		note.text = "Показ завершён. Выберите блок или стреляйте по краям пролома."
		_refresh()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.keycode in [KEY_5,KEY_6]:
		_select(event.keycode-KEY_1)
		return
	super._unhandled_input(event)
