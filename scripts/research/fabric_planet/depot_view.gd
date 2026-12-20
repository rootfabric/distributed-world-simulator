extends "res://scripts/runtime/networked_gameplay/planet_duo/build_view.gd"

const Depot = preload("res://scripts/research/fabric_planet/depot_stock.gd")
const TASK := {KEY_J:"switch", KEY_Y:"put", KEY_U:"take", KEY_K:"brace", KEY_H:"repair"}
const STATUS := {"ok":"Исправен","warning":"У предела","overload":"ПЕРЕГРУЗКА",
	"damaged":"Повреждён","broken":"СЛОМАН"}
var focus_row := {}
var ledger := Label.new()
var visuals := {}


func _overlay() -> void:
	super._overlay()
	_options[0].text = "1   Помост"
	var panel := _bar(true, 83, 30)
	ledger.add_theme_font_size_override("font_size", 14)
	panel.add_child(ledger)


func _input(event: InputEvent) -> void:
	super._input(event)
	if event is InputEventKey and event.pressed and not event.echo and TASK.has(event.physical_keycode):
		if not focus_row.is_empty() and _pending.is_empty():
			_manual = true
			_pending = {"action":"build", "spec":{"task":TASK[event.physical_keycode],
				"id":focus_row.id, "revision":focus_row.depot.revision}}


func _queue(removing: bool) -> void:
	super._queue(removing)
	if removing and _pending.get("action") == "remove" and _picked != 0 and _latest.has(me):
		for row in _latest[me].placed:
			if row.id == _picked and row.has("depot"):
				_pending.spec.revision = row.depot.revision
				break


static func target_platform(mine: Dictionary, picked: int) -> Dictionary:
	var target := {}
	var nearest := Depot.DISTANCE
	for row in mine.placed:
		if not row.has("depot") or row.deck != (mine.owner == "C"):
			continue
		var dist: float = mine.pos.distance_to(row.pos)
		if row.id == picked and dist <= Depot.DISTANCE:
			return row
		if dist <= nearest:
			target = row
			nearest = dist
	return target


func _refresh_hud(mine: Dictionary, partner: Dictionary, auto_run: bool) -> void:
	super._refresh_hud(mine, partner, auto_run)
	focus_row = target_platform(mine, _picked)
	if focus_row.is_empty():
		ledger.text = "СКЛАД     1  Выберите помост и поставьте его на площадке     •     Подойдите ближе к ящику"
		ledger.modulate = Color(TEAL)
		return
	var f: Dictionary = focus_row.depot
	var box: bool = f.container == "box"
	ledger.modulate = Color(TEAL if f.state == "ok" else ("ffcb69" if f.state == "warning" else "ff9887"))
	ledger.text = "№%d   %s %d %s    %d оп.    %.0f / %.0f Н    %s    Урон %d%%" % [
		focus_row.id, "Ящик" if box else "Бочка", f.units, "шт." if box else "л", f.supports,
		f.load_n, f.limit_n, STATUS[f.state], roundi(f.damage * 100.0 / Depot.Physics.FAILURE_TICKS)]
	_hotkeys.text = "J  сменить тару    Y  загрузить    U  разгрузить    K  усилить    H  ремонт    B  стройка"
	if f.state == "broken" and mine.notice in ["", "Помост №%d" % focus_row.id]:
		_notice.text = "Разгрузите помост, сойдите и нажмите H"
	elif mine.notice != "":
		_notice.text = mine.notice
	_task.text = "Игроки с грузом %.0f кг" % f.people_kg
	_task_tab.reset_size()


func _details(parent: Node3D, f: Dictionary, show_bin := true) -> void:
	var broken: bool = f.state == "broken"
	var tone := "63e1b9" if f.state == "ok" else ("ffbd59" if f.state == "warning" else "ed624e")
	var y := 0.105 if not broken else 0.022
	for side in [-1, 1]:
		_part(parent, Vector3(side * 0.92,y,0), Vector3(0.075,0.06,1.94),tone)
		if f.supports == 4:
			_part(parent,Vector3(side*0.57,y,0),Vector3(0.07,0.04,1.95),"60778b")
		if broken:
			var plank := _part(parent,Vector3(side*0.42,0.07,0.24),Vector3(0.21,0.07,1.25),TRIM)
			plank.rotation.y = side * 0.48
	if not show_bin:
		return
	var bin := _node(parent, Vector3(Depot.BIN_OFFSET.x,y,Depot.BIN_OFFSET.y))
	if broken:
		bin.rotation.z = -0.22
	if f.container == "box":
		_part(bin,Vector3(0,0.21,0),Vector3(0.66,0.42,0.58),"875732")
		for height in [0.06,0.36]:
			_part(bin,Vector3(0,height,0),Vector3(0.69,0.055,0.61),"364552")
		for i in mini(6, ceili(f.units/5.0)):
			_part(bin,Vector3((i%3-1)*0.19,0.46,0.19*(floori(i/3.0)-0.5)),
				Vector3(0.17,0.1,0.16),"99a5ae")
	else:
		_drum(bin,Vector3(0,0.34,0),0.33,0.68,"955830")
		for height in [0.08,0.6]:
			_drum(bin,Vector3(0,height,0),0.345,0.055,"354758")
		_drum(bin,Vector3(0,0.685,0),0.28,0.014,"48bdeb" if f.units else "342720")


func _sync_items(mine: Dictionary, shift: float) -> void:
	super._sync_items(mine, shift)
	var keep := {}
	for row in mine.placed:
		if not row.has("depot"):
			continue
		var f: Dictionary = row.depot
		var obj: Node3D = _built["%d/%s/%d" % [row.id,row.kind,row.plan.turn]]
		# Keep the footprint selectable after failure, but remove its intact planks.
		for child in obj.get_children():
			if child is MeshInstance3D:
				child.visible = f.state != "broken"
		var key := "%d/%s/%d" % [row.id,f.state,f.revision]
		keep[key] = true
		if not visuals.has(key):
			visuals[key] = _node(obj)
			_details(visuals[key],f,not row.has("chest"))
	for key in visuals.keys():
		if not keep.has(key):
			if is_instance_valid(visuals[key]):
				visuals[key].queue_free()
			visuals.erase(key)
