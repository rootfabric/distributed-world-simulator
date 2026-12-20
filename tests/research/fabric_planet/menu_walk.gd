extends "res://tests/research/fabric_planet/chest_walk.gd"

const Menu = preload("res://scripts/research/fabric_planet/storage_menu.gd")
var panel: Menu
var menu_request := {}
var original := 0
var tall := 0


func _configure() -> bool:
	var result := super._configure()
	if view != null:
		view.showcase = false
		panel = view.menu
	elif role in ["P1","P2"]:
		panel = Menu.new()
		root.add_child(panel)
		panel.command.connect(func(request): menu_request = request)
	return result


func _input_tick() -> void:
	if done:
		return super._input_tick()
	if not seen.has("P1") or not seen.has("P2"):
		return
	var s: Dictionary = seen[role]
	age += 1
	if age % 90 == 0:
		print("MENU_STAGE ",role," ",s.pos," ",flags.keys()," ",s.notice)
	if pause > 0:
		pause -= 1
		return _move()
	var goal := Vector2(-6.4,-0.55 if role == "P1" else 0.12)
	if s.pos.distance_to(goal) > 0.15:
		return _move((goal-s.pos)*3)
	if s.placed.size() < 4:
		if role == "P2":
			return _move()
		var plans := [_plan("floor"),_plan("wall"),_plan("floor",1),_plan("floor",1)]
		plans[1].cell.x = -7
		plans[3].cell.x = -7
		return _issue("build%d"%s.placed.size(),plans[s.placed.size()])
	var row: Dictionary = s.placed[0]
	var wall: Dictionary = s.placed[1]
	var cart: Dictionary = s.placed[2]
	if not cart.has("chest") or cart.chest.mode == "bare":
		if role == "P2":
			return _move()
		if not row.has("chest"):
			return _box("body","make",row)
		if row.chest.mode == "bare":
			return _box("lid","lid",row)
		if wall.joint.wood == "":
			if s.bench.ready == 0:
				return _issue("saw",{"work":"pine"})
			return _issue("mount",{"work":"mount","id":wall.id,"rev":wall.joint.revision})
		if not cart.has("chest"):
			return _box("cart","make",cart)
		return _box("wheels","wheels",cart)
	if not flags.has("craft"):
		flags.craft = true
		return _send_controls({"axis":Vector2.ZERO,"action":"craft"})
	if not flags.has("ready"):
		if s.kits == 0 or not s.storage.nearby.has(row.id):
			return _move()
		if view != null:
			if not view.choices.has(row.id):
				return _move()
			view.open_menu(row.id)
		flags.ready = true
		if not checking:
			print("FINISHED ",role," MENU_READY ",row.id)
			done = true
			return _move()
	_check_menu(s,row)


func _press(label: String, button: Button) -> void:
	if flags.has(label):
		return _move()
	if button == null or button.disabled:
		return fail("unavailable menu button "+label)
	button.pressed.emit()
	var request: Dictionary = view.consume_placement().spec if view != null else menu_request
	if request.is_empty():
		return fail("missing menu request")
	_issue(label,request)


func _action_button(text: String) -> Button:
	for b in panel.actions.get_children():
		if b.text == text:
			return b
	return null


func _check_menu(s: Dictionary,row: Dictionary) -> void:
	var entry: Dictionary = s.storage.nearby[row.id]
	panel.refresh(s,row,entry,3)
	var c: Dictionary = row.chest
	if c.mode == "closed":
		_show("closed",c)
		if entry.has("items"):
			return fail("closed contents")
		if role == "P1" and not pause:
			return _press("open",_action_button("Открыть"))
	elif c.mode == "prop":
		var bag: Node = panel.find_child("bag",true,false)
		var box: Node = panel.find_child("box",true,false)
		if c.count == 0 and not flags.has("loaded"):
			if role == "P1":
				return _press("first",bag.get_child(1))
		elif c.count == 1 and c.tall == 0:
			if role == "P1":
				return _press("high",bag.get_child(0))
		elif c.count == 2:
			original = entry.items[0]
			tall = entry.items[1]
			if original <= 0 or tall >= 0:
				return fail("wrong cargo types")
			_show("loaded",c)
			if role == "P2" and not pause:
				return _press("chosen",box.get_child(0))
		elif c.count == 1 and c.tall == 2:
			if entry.items[0] != 0 or entry.items[1] != tall or (
					s.storage.bag.has(original) != (role == "P2")):
				return fail("wrong serial or slot")
			if not flags.has("jam") and role == "P1":
				return _press("close",_action_button("Закрыть крышку"))
			if flags.has("jam") and role == "P2":
				return _press("all",_action_button("Забрать всё"))
		elif c.count == 0:
			if s.storage.bag.has(tall) != (role == "P2") or not flags.has("jam"):
				return fail("wrong kit recipient")
			_show("taken",c)
			if not pause:
				print("MENU_MATCH ",original," ",tall)
				print("FINISHED ",role)
				done = true
	elif c.mode == "cargo":
		_show("jam",c)
		if role == "P1" and not pause:
			return _press("again",_action_button("Открыть"))
	_move()
