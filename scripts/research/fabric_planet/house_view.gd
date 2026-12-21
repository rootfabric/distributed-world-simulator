extends "res://scripts/research/fabric_planet/brick_view.gd"
const HouseMesh = preload("res://scripts/research/fabric_planet/house_mesh.gd")
const Plan = HouseMesh.Plan
var plan := Plan.new(OS.get_environment("DWS_HOUSE_VILLAGE")=="1")
var fragments := {}
var queued := -1
var queued_mass := 0
var floor_view := false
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
	if plan.village:
		_part(site,Vector3.DOWN*0.11,Vector3(20,0.12,7),"354556")
		for x in [-Plan.STREET,Plan.STREET]:
			_part(site,Vector3(x,-0.05,0),Plan.FOUNDATION,"485864")
	model.setup(plan)
	site.add_child(model)
	_projectile(Vector3.ONE-Vector3.ONE*0.012)


func _input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		if event.physical_keycode==KEY_F and plan.village:
			floor_view = not floor_view
			return
		if event.physical_keycode==KEY_E and target>=0:
			_request(target,-2)
			return
	if event is InputEventKey and event.pressed and not event.echo and event.physical_keycode==KEY_R:
		cut = not cut
		if not state.is_empty():
			model.draw(state,cut)
		return
	super._input(event)


func _request(at: int, choice: int) -> void:
	if state.is_empty():
		return
	if choice>=0 and (state.phase==1 or not _pending.is_empty()):
		queued = at
		queued_mass = choice
		return
	queued = -1
	_manual = true
	_pending = {"action":"build","spec":{"target":at,"mass":choice,"revision":state.revision}}


func _update_range(row: Dictionary) -> void:
	var r: Dictionary = row.get("house",{})
	site.visible = not r.is_empty()
	if r.is_empty():
		state = {}
		queued = -1
		draw_step = -1
		return
	if not state.is_empty() and r.revision==state.revision and r.age==draw_step:
		return
	var redraw: bool = state.is_empty() or r.bakes!=state.bakes or r.poses!=state.poses or r.taken!=state.taken
	state = r
	if queued>=0 and r.phase!=1 and _pending.is_empty():
		_request(queued,queued_mass)
	if redraw:
		fragments.clear()
		var n := 0
		for i in plan.count:
			if r.hp[i]==0 and i not in r.taken:
				fragments[i] = Transform3D(Basis.from_euler(r.poses[n+1]),r.poses[n])
				n += 2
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
		if plan.village:
			focus = site.position+Vector3.UP*2.6
			camera.position = focus+(Vector3(5,8.6,16.5) if side else Vector3(-1.7,3.4,14))
			if floor_view:
				camera.position = focus+Vector3(-2.4,1.8,10.2)
		camera.look_at(focus)
		for id in tags:
			tags[id].visible = false
	var pixel := get_viewport().get_visible_rect().size*0.5 if first_person else _mouse
	if pixel.x<0 or pixel.y<0:
		return
	var origin := camera.project_ray_origin(pixel)-site.position
	var valid: PackedByteArray = sliced if cut else state.hp
	target = int(plan.intersect(origin,origin+camera.project_ray_normal(pixel)*36,valid,0.0,fragments).x)
	if target>=0:
		cursor.visible = true
		var at: Transform3D = fragments.get(target,plan.pose[target])
		cursor.transform = at.scaled_local(plan.size[target]+Vector3.ONE*0.018)


func _range_hud(mine: Dictionary) -> void:
	hud.text = "ДОМ   /   "+me
	_hotkeys.text = "ЛКМ  удар   E  забрать   H  заново   Z  ракурс   R  крыша   V  вид   WASD  ход"
	_hint.text = "R   показать крышу" if cut else "R   скрыть крышу"
	if plan.village:
		_hint.text = "F   ближе    R   крыша"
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
	var floors := 32 if plan.village else 8
	_status.text = "%s   ·   Плиты %d/%d   ·   Опоры %d" % [STAGES[r.phase],floors-r.decks,floors,r.props]
	_status.modulate = Color(TEAL if r.phase==0 else AMBER)
	_notice.text = "Попадания %d/%d   Обвалы %d   Пробития %d" % [r.hits,r.shots,r.secondary,r.pierced]
	_task.text = "Тел %d   Повторно %d   Лом %d" % [r.moving,r.wake,mine.scrap]
	if queued>=0:
		_task.text = "Выстрел в очереди"
	if mine.notice!="" and mine.notice not in ["Выстрел","Дом восстановлен"]:
		_task.text = mine.notice
	_task_tab.reset_size()
