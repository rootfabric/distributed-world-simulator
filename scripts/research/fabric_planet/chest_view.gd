extends "res://scripts/research/fabric_planet/workshop_view.gd"

const Storage = preload("res://scripts/research/fabric_planet/chest_stock.gd")
const Chest = Storage.Chest
const Lid = Storage.Lid
const COMMANDS := {KEY_I:"make", KEY_O:"lid", KEY_8:"raise", KEY_9:"lower", KEY_P:"prop",
	KEY_0:"bolt", KEY_Y:"put", KEY_N:"tall", KEY_U:"take", KEY_J:"salvage"}
const STATES := {"cart":"Тележка","bare":"Без крышки","closed":"Закрыт","bolted":"На засове","prop":"Подпорка",
	"held":"На весу","lifting":"Подъём","falling":"Опускается","shelf":"Мешает полка","cargo":"Мешает груз"}
const CHEST_WOOD := "a75b31"
const IRON := "273f48"
const BRASS := "e7ac49"
var selected_stand := {}
var models := {}
var parcels := {}
var showcase := false
var inspect_chest := false
const Menu = preload("res://scripts/research/fabric_planet/storage_menu.gd")
var menu: Menu
var choices := []


func _overlay() -> void:
	super._overlay()
	menu = _new_menu()
	menu.hide()
	add_child(menu)
	menu.dismiss.connect(close_menu)
	menu.cycle.connect(func():
		if not choices.is_empty():
			open_menu(choices[(choices.find(menu.target_id)+1)%choices.size()]))
	menu.command.connect(func(request):
		if menu.visible and _pending.is_empty():
			_pending = {"action":"build","spec":request})


func _new_menu() -> Menu:
	return Menu.new()


func open_menu(id: int) -> void:
	if not choices.has(id):
		return
	if not menu.visible:
		menu.captured = Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
	_manual = true
	build_requested = false
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	menu.target_id = id
	menu.subject = 0
	menu.previous = []
	menu.show()
	_update_menu(_latest[me])


func close_menu() -> void:
	menu.hide()
	if menu.captured and first_person:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _update_menu(mine: Dictionary) -> void:
	choices.clear()
	var rows := {}
	for row in mine.placed:
		if not mine.storage.nearby.has(row.id):
			continue
		var entry: Dictionary = mine.storage.nearby[row.id]
		if row.get("depot",row.get("joint",{})).get("revision") != entry.revision:
			continue
		rows[row.id] = row
		choices.append(row.id)
	if not menu.visible:
		if choices.is_empty() or building:
			return
		var pick: int = _picked if choices.has(_picked) else selected_stand.get("id",0)
		if not choices.has(pick):
			pick = choices[0]
		choices.erase(pick)
		choices.push_front(pick)
		var selected_row: Dictionary = rows[pick]
		var c: Dictionary = selected_row.get("chest",{})
		var label := "Полка" if c.is_empty() else ("Тележка" if c.mode == "cart" else "Сундук")
		_status.text = "E  •  %s №%d" % [label,c.get("id",pick)]
		_hotkeys.text = "E / ПКМ   вещи      Tab   крупно      C   комплект      B   стройка      Shift + E   груз"
		if mine.chest_held:
			_hotkeys.text = "I   поставить на пустой помост     E   вещи     B   стройка"
		return
	if not rows.has(menu.target_id):
		return close_menu()
	var row: Dictionary = rows[menu.target_id]
	var subject: int = row.get("chest",{}).get("id",row.id)
	if menu.subject != 0 and menu.subject != subject:
		return close_menu()
	menu.subject = subject
	menu.refresh(mine,row,mine.storage.nearby[row.id],choices.size())


func _input(event: InputEvent) -> void:
	var press: bool = event is InputEventKey and event.pressed and not event.echo
	if menu.visible:
		if press and event.physical_keycode in [KEY_E,KEY_ESCAPE]:
			close_menu()
			get_viewport().set_input_as_handled()
		return
	if not building and not choices.is_empty() and ((press and event.physical_keycode == KEY_E and (
			not event.shift_pressed)) or (event is InputEventMouseButton and event.pressed and (
			event.button_index == MOUSE_BUTTON_RIGHT))):
		open_menu(choices[0])
		get_viewport().set_input_as_handled()
		return
	if event is InputEventKey and event.pressed and not event.echo and event.physical_keycode == KEY_TAB:
		inspect_chest = not inspect_chest
		return
	if not event is InputEventKey or not event.pressed or event.echo or selected_stand.is_empty():
		return super._input(event)
	var key: int = event.physical_keycode
	if not COMMANDS.has(key) or (key != KEY_I and not selected_stand.has("chest")):
		return super._input(event)
	if not _pending.is_empty():
		return
	var spec := {"id":selected_stand.id,"revision":selected_stand.depot.revision,"chest":COMMANDS[key]}
	if key == KEY_I:
		if selected_stand.has("chest"):
			spec.chest = "carry"
		elif _latest[me].chest_held != 0:
			spec.chest = "place"
			spec.carried = _latest[me].chest_held
	_manual = true
	_pending = {"action":"build","spec":spec}


func _refresh_hud(mine: Dictionary, partner: Dictionary, auto_run: bool) -> void:
	super._refresh_hud(mine,partner,auto_run)
	selected_stand = {}
	var nearest := Storage.DISTANCE
	for row in mine.placed:
		if mine.chest_held and row.has("chest"):
			continue
		if not row.has("depot") or row.deck != (mine.owner == "C"):
			continue
		var at: Vector2 = row.pos + Storage.OFFSET.rotated(row.plan.turn*PI/2)
		var dist: float = mine.pos.distance_to(at)
		if dist <= Storage.DISTANCE and (dist <= nearest or row.id == _picked):
			selected_stand = row
			nearest = dist
			if row.id == _picked:
				break
	if showcase:
		for row in mine.placed:
			if row.has("chest"):
				selected_stand = row
				break
	if not mine.chest_held and not showcase and not target.is_empty() and target.id == _picked:
		selected_stand = {}
		return
	if mine.chest_held:
		ledger.text = "%s №%d    %.1f кг     •     I  поставить на пустой помост" % [
			"Тележка" if mine.towing else "В руках • Сундук",mine.chest_held,mine.bench.packed_kg]
	if selected_stand.is_empty():
		if mine.chest_held == 0 and target.is_empty() and focus_row.is_empty():
			ledger.text = "СУНДУК     1  поставить помост      I  собрать корпус      O  навесить крышку"
		return
	if not selected_stand.has("chest"):
		if mine.chest_held == 0:
			_hotkeys.text = "I  собрать сундук на пустом помосте     J  сменить тару     K  усилить"
		return
	var c: Dictionary = selected_stand.chest
	ledger.modulate = Color("ffcb69" if c.mode in ["cargo","shelf"] else TEAL)
	ledger.text = "СУНДУК №%d    %.1f кг     %d/4     %.0f°    %s    •    %.0f / %.0f Н" % [
		c.id,c.kg,c.count,rad_to_deg(c.angle),STATES[c.mode],selected_stand.depot.load_n,
		selected_stand.depot.limit_n]
	_status.text = "Tab  крупный план" if not showcase else "Опыт   /   Крышка"
	_task.text = "Центр массы   %.0f / %.0f / %.0f см" % [c.center.x*100,c.center.y*100,c.center.z*100]
	_task_tab.reset_size()
	if c.mode == "cart":
		_hotkeys.text = "I  везти     E  вещи"
	elif c.mode == "bare":
		_hotkeys.text = "O  крышка    Y  груз    N  высокий    U  взять    J  разобрать"
	elif c.mode in ["held","prop"]:
		_hotkeys.text = "P  подпорка    Y  груз    N  высокий    U  взять    9  закрыть"
		if c.mode == "prop":
			_hotkeys.text += "    O  снять"
	elif c.mode == "bolted":
		_hotkeys.text = "0  снять засов    I  перенести"
	elif c.mode in ["lifting","shelf"]:
		_hotkeys.text = "9  отпустить    •    P  подпорка при полном открытии"
	elif c.mode in ["cargo","falling"]:
		_hotkeys.text = "8  поднять крышку" + ("    O  снять" if c.mode == "cargo" else "")
	else:
		_hotkeys.text = "8  открыть    0  засов    O  снять крышку"


func _model(parent: Node3D, c: Dictionary) -> Node3D:
	var root_box := _node(parent)
	_part(root_box,Vector3(0,0.025,0),Vector3(0.64,0.05,0.5),IRON)
	for side in [-1,1]:
		for level in 3:
			var y := 0.10 + level*0.12
			var tone := CHEST_WOOD if level != 1 else "bd7540"
			_part(root_box,Vector3(0,y,side*0.234),Vector3(0.64,0.116,0.032),tone)
			_part(root_box,Vector3(side*0.302,y,0),Vector3(0.036,0.116,0.445),tone)
		_part(root_box,Vector3(side*0.33,0.22,0),Vector3(0.03,0.056,0.19),BRASS)
		for edge in [-1,1]:
			_part(root_box,Vector3(side*0.285,0.205,edge*0.25),Vector3(0.05,0.405,0.02),IRON)
		_part(root_box,Vector3(side*0.22,0.406,0.25),Vector3(0.11,0.05,0.04),BRASS)
	if c.mode == "cart":
		for side in [-1,1]:
			var wheel := _drum(root_box,Vector3(side*0.37,0,-0.12),0.105,0.065,IRON)
			wheel.rotation.z = PI/2
			_part(root_box,Vector3(side*0.24,0.065,0.43),Vector3(0.04,0.045,0.58),CHEST_WOOD)
		_part(root_box,Vector3(0,0,-0.12),Vector3(0.84,0.04,0.04),BRASS)
	for i in Chest.CAPACITY:
		if (c.get("occupied",(1 << c.count)-1) & (1 << i)) == 0:
			continue
		var tall: bool = (c.tall & (1 << i)) != 0
		_part(root_box,Chest.slot(i,tall),Vector3(0.17,Chest.TALL if tall else Chest.SHORT,0.11),
			"b5cbd4" if tall else "568a8a")
	var axis := _node(root_box,Vector3(0,Lid.RIM,Lid.LENGTH/2))
	axis.name = "Pivot"
	root_box.set_meta("axis",axis)
	if c.mode not in ["bare","cart"]:
		for i in 4:
			_part(axis,Vector3(0,0,-0.0625-i*0.125),Vector3(0.65,0.06,0.122),"d18a49")
		for side in [-1,1]:
			_part(axis,Vector3(side*0.22,0.033,-0.25),Vector3(0.052,0.012,0.50),IRON)
		_part(axis,Vector3(0,-0.035,-0.51),Vector3(0.11,0.12,0.022),BRASS)
	if c.mode == "bolted":
		_part(root_box,Vector3(0,0.35,-0.275),Vector3(0.21,0.04,0.04),IRON)
	if c.mode == "prop":
		var a := Vector3(0.32,0.20,-0.21)
		var b := Vector3(0.32,Lid.RIM+sin(c.angle)*0.42,0.25-cos(c.angle)*0.42)
		var strut := _part(root_box,(a+b)/2,Vector3(0.026,a.distance_to(b),0.026),BRASS)
		strut.rotation.x = atan2(b.z-a.z,b.y-a.y)
	return root_box


func _sync_items(mine: Dictionary, shift: float) -> void:
	super._sync_items(mine,shift)
	var keep := {}
	for row in mine.placed:
		if not row.has("chest"):
			continue
		var c: Dictionary = row.chest
		var key := "%d/%d" % [row.id,row.depot.revision]
		keep[key] = true
		if not models.has(key):
			var parent: Node3D = _built["%d/%s/%d" % [row.id,row.kind,row.plan.turn]]
			models[key] = _model(parent,c)
		var pos := Storage.OFFSET
		models[key].position = Vector3(pos.x,0.022 if row.depot.state == "broken" else 0.105,pos.y)
		models[key].get_meta("axis").rotation.x = c.angle
	for key in models.keys():
		if not keep.has(key):
			if is_instance_valid(models[key]):
				models[key].queue_free()
			models.erase(key)
	for parcel in parcels.values():
		parcel.visible = false
	for p in _latest:
		if _latest[p].get("chest_held",0) == 0 or not _latest[p].online:
			continue
		var cart: bool = _latest[p].get("towing",false)
		if parcels.has(p) and parcels[p].get_meta("cart") != cart:
			parcels[p].queue_free()
			parcels.erase(p)
		if not parcels.has(p):
			parcels[p] = _model(self,{"mode":"cart" if cart else "bolted","count":0})
			parcels[p].set_meta("cart",cart)
		var obj: Node3D = parcels[p]
		obj.visible = p != me or not first_person
		obj.rotation.y = yaw.get(p,0.0)
		obj.position = avatars[p].position + obj.basis.z*0.47 + Vector3.UP*0.8
		if cart:
			obj.position = avatars[p].position - obj.basis.z*0.9 + Vector3.UP*0.105


func present(states: Dictionary, delta: float, auto_run: bool) -> void:
	super.present(states,delta,auto_run)
	_update_menu(states[me])
	for control in [_task_tab,ledger.get_parent().get_parent(),_hotkeys.get_parent().get_parent()]:
		control.visible = not menu.visible
	if menu.visible:
		_cross.hide()
		_status.text = "Перемещение вещей"
	if first_person or building or not (showcase or inspect_chest) or not selected_stand.has("chest"):
		return
	var key := "%d/%d" % [selected_stand.id,selected_stand.depot.revision]
	if not models.has(key):
		return
	var box: Node3D = models[key]
	var focus := box.global_position + Vector3.UP*0.52
	var side := false
	for row in states[me].placed:
		if row.kind == "wall" and row.pos.distance_to(selected_stand.pos) <= 1.01:
			side = true
	camera.fov = 42
	var offset := Vector3(1.94,0.82,-0.26) if side else Vector3(1.25,1.12,-1.65)
	camera.position = focus + box.global_basis * offset
	camera.look_at(focus)
	for label in tags.values():
		label.visible = false
