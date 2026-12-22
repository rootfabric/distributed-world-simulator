extends "res://scripts/runtime/networked_gameplay/planet_duo/build_view.gd"

const Wall = preload("res://scripts/research/fabric_planet/brick_wall.gd")
const STAGES := ["Покой","Полёт","Разрушение","Оседание"]
const CLAY := ["a14b30","b45737","aa563e","be663e","94482f","ac6148"]
var bricks := MultiMesh.new()
var site: Node3D
var ball: Node3D
var cursor: MeshInstance3D
var target := -1
var side := false
var state := {}
var draw_step := -1
var dust := []


func setup(player: String) -> bool:
	if not super.setup(player):
		return false
	_setup_range(player)
	return true


func _setup_range(player: String) -> void:
	get_window().title = "FABRIC   /   Кирпичная стена   /   " + player
	selected = 2
	for i in _options.size():
		if i < 3:
			_options[i].text = "%d   Ядро %d кг" % [i+1,Wall.MASS[i]]
		else:
			_options[i].visible = false
	site = _node(self,ground(Wall.ORIGIN)+Vector3.UP*Wall.BASE)
	_part(site,Vector3(0,-0.045,0),Vector3(5.14,0.09,0.38),"354556")
	for x in [-2.53,2.53]:
		_part(site,Vector3(x,-0.03,0),Vector3(0.045,0.065,0.4),AMBER)
	var mesh := BoxMesh.new()
	mesh.size = Wall.SIZE-Vector3(0.007,0.006,0.003)
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.roughness = 0.94
	mesh.material = mat
	bricks.transform_format = MultiMesh.TRANSFORM_3D
	bricks.use_colors = true
	bricks.mesh = mesh
	bricks.instance_count = Wall.COUNT
	var batch := MultiMeshInstance3D.new()
	# The render loop consumes completed network poses, including teleports on reset.
	batch.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	batch.multimesh = bricks
	site.add_child(batch)
	_projectile(Wall.SIZE)


func _projectile(cursor_size: Vector3) -> void:
	cursor = _part(site,Vector3.ZERO,cursor_size+Vector3.ONE*0.012,"62ffd69f")
	ball = _node(site)
	var sphere := SphereMesh.new()
	sphere.radius = 1
	sphere.height = 2
	_mesh(ball,Vector3.ZERO,sphere,"1e293d")
	_drum(ball,Vector3.ZERO,1.01,0.22,"e19837")
	ball.visible = false
	for i in 5:
		var trace := _part(site,Vector3.ZERO,Vector3.ONE*(0.035+i*0.008),AMBER)
		trace.visible = false
		dust.append(trace)


func _input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		match event.physical_keycode:
			KEY_H:
				_request(-1,-1)
				return
			KEY_Z:
				side = not side
				return
			KEY_4,KEY_5:
				return
	if event is InputEventMouseButton and event.button_index in [MOUSE_BUTTON_WHEEL_DOWN,MOUSE_BUTTON_WHEEL_UP]:
		if event.pressed:
			selected = posmod(selected+(1 if event.button_index == MOUSE_BUTTON_WHEEL_UP else -1),3)
		return
	super._input(event)
	selected = clampi(selected,0,2)


func _request(at: int, choice: int) -> void:
	if state.is_empty() or state.phase != Wall.SLEEP or not _pending.is_empty():
		return
	_manual = true
	_pending = {"action":"build","spec":{"target":at,"mass":choice,"revision":state.revision}}


func _queue(removing: bool) -> void:
	if not _latest.has(me) or removing:
		return
	_aim(_latest)
	if target >= 0:
		_request(target,selected)


func _sync_items(mine: Dictionary, shift: float) -> void:
	var copy := mine.duplicate()
	copy.placed = []
	super._sync_items(copy,shift)
	_update_range(mine.placed[0] if not mine.placed.is_empty() else {})


func _update_range(row: Dictionary) -> void:
	var r: Dictionary = row.get("bricks",{})
	site.visible = not r.is_empty()
	if r.is_empty():
		state = {}
		draw_step = -1
		return
	if not state.is_empty() and r.revision == state.revision and r.age == draw_step:
		return
	var redraw: bool = state.is_empty() or r.bakes != state.bakes or r.phase != Wall.SHOT and r.poses != state.poses
	state = r
	draw_step = r.age
	_draw_ball(r,Wall.RADIUS[r.preset])
	if not redraw:
		return
	var idx := 0
	for i in Wall.COUNT:
		var hp: int = r.hp[i]
		var color := Color(CLAY[(i*19+floori(i/7.0))%CLAY.size()])
		var pose := Transform3D(Basis.IDENTITY,Wall.center(i))
		if hp == 0:
			var packed: PackedByteArray = r.poses
			pose.origin = Vector3(packed.decode_s16(idx),packed.decode_s16(idx+2),packed.decode_s16(idx+4))*0.001
			pose.basis = Basis(Vector3.BACK,packed.decode_s16(idx+6)*0.001)
			color = color.darkened(0.23)
			idx += 8
		elif hp < 100:
			color = color.lerp(Color("361e28"),(100-hp)*0.0085)
		bricks.set_instance_transform(i,pose)
		bricks.set_instance_color(i,color)


func _aim(states: Dictionary) -> void:
	_target_tile.visible = false
	cursor.visible = false
	target = -1
	if state.is_empty() or not building:
		return
	if not first_person and states[me].pos.distance_to(Wall.ORIGIN) < 7.0:
		var aim := site.position+Vector3.UP*1.03
		camera.position = aim+(Vector3(-3.35,1.95,4.95) if side else Vector3(-0.45,1.38,4.65))
		camera.look_at(aim)
		for id in tags:
			tags[id].visible = false
	if state.phase != Wall.SLEEP:
		return
	var pixel := get_viewport().get_visible_rect().size*0.5 if first_person else _mouse
	if pixel.x < 0 or pixel.y < 0:
		return
	var ray := camera.project_ray_normal(pixel)
	var hit = Plane(Vector3.BACK,Wall.SIZE.z*0.5).intersects_ray(camera.project_ray_origin(pixel)-site.position,ray)
	if hit == null:
		return
	var row := floori(hit.y/Wall.SIZE.y)
	var col := floori(hit.x/Wall.SIZE.x + Wall.COLS*0.5-(0.25 if row%2 else -0.25))
	if row>=0 and row<Wall.ROWS and col>=0 and col<Wall.COLS:
		target = row*Wall.COLS+col
		cursor.visible = true
		cursor.position = Wall.center(target)


func _refresh_hud(mine: Dictionary, partner: Dictionary, auto_run: bool) -> void:
	super._refresh_hud(mine,partner,auto_run)
	_range_hud(mine)


func _range_hud(mine: Dictionary) -> void:
	hud.text = "FABRIC   /   "+me
	_hotkeys.text = "ЛКМ  выстрел    1–3  масса    H  новая стена    Z  ракурс    WASD  ход    V  камера"
	_hint.text = "Колесо   /   сменить ядро"
	_stock.text = ""
	if not building:
		_hotkeys.text = "B   вернуться к стрельбе    WASD   ход    V   камера"
	if state.is_empty():
		_status.text = "Полигон на западном берегу"
		_notice.text = ""
		_task.text = ""
		return
	var r := state
	_stock.text = "%d / %d кирпичей" % [Wall.COUNT-r.direct-r.lost-r.crushed,Wall.COUNT]
	_status.text = "%s   ·   Сборка %d   ·   Пересчёт %d мкс" % [STAGES[r.phase],r.bakes,r.usec]
	_status.modulate = Color(TEAL if r.phase==Wall.SLEEP else AMBER)
	_notice.text = "Удар %d    Потеря опоры %d    Перегрузка %d" % [r.direct,r.lost,r.crushed]
	_task.text = "%d Дж    Мимо %d" % [r.energy,r.miss]
	if mine.notice != "" and mine.notice not in ["Выстрел","Кладка восстановлена"]:
		_task.text = mine.notice
	_task_tab.reset_size()


func _draw_ball(r: Dictionary, radius: float) -> void:
	ball.visible = r.phase == Wall.SHOT
	for i in dust.size():
		if ball.visible:
			dust[i].position = dust[i+1].position if i+1 < dust.size() else ball.position
			dust[i].visible = i >= dust.size()-draw_step
		else:
			dust[i].visible = false
	ball.position = r.ball
	ball.scale = Vector3.ONE*radius
