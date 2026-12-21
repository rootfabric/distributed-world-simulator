extends "res://scripts/research/fabric_planet/brick_view.gd"
const HouseMesh = preload("res://scripts/research/fabric_planet/house_mesh.gd")
const Plan = HouseMesh.Plan
var plan := Plan.new()
var model := HouseMesh.new()
var cut := false
var sliced := PackedByteArray()


func _setup_range(player: String) -> void:
	get_window().title = "FABRIC   /   Кирпичный дом   /   "+player
	selected = 2
	for i in _options.size():
		if i<3:
			_options[i].text = "%d   Ядро %d кг" % [i+1,Plan.MASS[i]]
		else:
			_options[i].visible = false
	site = _node(self,ground(Plan.ORIGIN)+Vector3.UP*0.13)
	_part(site,Vector3.DOWN*0.05,Plan.FOUNDATION,"485864")
	model.setup(plan)
	site.add_child(model)
	_projectile(Vector3.ONE-Vector3.ONE*0.012)


func _input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.physical_keycode==KEY_R:
		cut = not cut
		if not state.is_empty():
			model.draw(state,cut)
		return
	super._input(event)


func _update_range(row: Dictionary) -> void:
	var r: Dictionary = row.get("house",{})
	site.visible = not r.is_empty()
	if r.is_empty():
		state = {}
		draw_step = -1
		return
	if not state.is_empty() and r.revision==state.revision and r.age==draw_step:
		return
	var redraw: bool = state.is_empty() or r.bakes!=state.bakes or r.poses!=state.poses
	state = r
	if redraw:
		sliced = r.hp.duplicate()
		for i in plan.count:
			if plan.kind[i]==Plan.ROOF:
				sliced[i] = 0
	draw_step = r.age
	_draw_ball(r,Plan.RADII[r.preset])
	if redraw:
		model.draw(r,cut)


func _aim(states: Dictionary) -> void:
	_target_tile.visible = false
	cursor.visible = false
	target = -1
	if not building or state.is_empty():
		return
	if not first_person and states[me].pos.distance_to(Plan.ORIGIN)<8.0:
		var focus := site.position+Vector3.UP*1.36
		camera.position = focus+(Vector3(5.25,6.2,6.8) if side else Vector3(-2.65,3.45,8.75))
		camera.look_at(focus)
		for id in tags:
			tags[id].visible = false
	if state.phase!=0:
		return
	var pixel := get_viewport().get_visible_rect().size*0.5 if first_person else _mouse
	if pixel.x<0 or pixel.y<0:
		return
	var origin := camera.project_ray_origin(pixel)-site.position
	var valid: PackedByteArray = sliced if cut else state.hp
	target = int(plan.intersect(origin,origin+camera.project_ray_normal(pixel)*24,valid).x)
	if target>=0:
		cursor.visible = true
		cursor.transform = plan.pose[target].scaled_local(plan.size[target]+Vector3.ONE*0.018)


func _range_hud(mine: Dictionary) -> void:
	hud.text = "ДОМ   /   "+me
	_hotkeys.text = "ЛКМ  выстрел    1–3  масса    H  заново    Z  ракурс    R  крыша    WASD  ход    V  вид"
	_hint.text = "R   показать крышу" if cut else "R   скрыть крышу"
	if not building:
		_hotkeys.text = "B   вернуться к стрельбе    WASD   ход    V   камера"
	if state.is_empty():
		_stock.text = ""
		_status.text = "Дом на западном берегу"
		_notice.text = ""
		_task.text = ""
		return
	var r := state
	_stock.text = "%d / %d деталей" % [plan.count-r.direct-r.lost-r.crushed,plan.count]
	_status.text = "%s   ·   Перекрытие %d/8   ·   Крыша %d/16" % [STAGES[r.phase],8-r.decks,16-r.roofs]
	_status.modulate = Color(TEAL if r.phase==0 else AMBER)
	_notice.text = "Удар %d   Опора %d   Перегрузка %d" % [r.direct,r.lost,r.crushed]
	_task.text = "Тел %d   Сборка %d   Завалы %d" % [r.moving,r.bakes,r.packed]
	if mine.notice!="" and mine.notice not in ["Выстрел","Дом восстановлен"]:
		_task.text = mine.notice
	_task_tab.reset_size()
