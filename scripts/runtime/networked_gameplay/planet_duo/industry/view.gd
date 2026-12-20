extends "res://scripts/runtime/networked_gameplay/planet_duo/build_view.gd"

const Space = preload("res://scripts/runtime/networked_gameplay/planet_duo/industry/space.gd")
const PLACES := {"planet":"Берег","site":"Двор","west":"Причал","east":"Причал",
	"ship":"Паром","hall":"Завод","shop":"Цех"}
const ERRORS := {"SITE":"Стройте на восточном берегу у разметки","DOOR":"Подойдите к свободной двери",
	"HALL":"Подойдите к генератору в первом зале","SHOP":"Подойдите к станку в цехе",
	"MILL":"Сначала установите станок","GEN":"Установите генератор","EMPTY":"Не хватает сырья или продукции",
	"REACH":"Подойдите ближе","GONE":"Уже забрали","EXISTS":"Уже установлено"}
var parts := {}
var shell: Node3D
var facade: Node3D
var roof: Node3D
var west_wall: Node3D
var shutter: Node3D
var divider: Node3D
var light: OmniLight3D
var blade: Node3D
var beacon: Node3D
var ack_no := 0
var until := 0
var status := ""
var captured := {}


func setup(player: String) -> bool:
	if not super.setup(player): return false
	get_window().title = "Меридиан   /   Промзона   /   "+me
	beacon = _node(self,Vector3(25,0.08,-2.3))
	_ring(beacon,Vector3.ZERO,0.92,AMBER)
	_toolbar.visible = false
	return true


func _input(event: InputEvent) -> void:
	if event is InputEventKey and event.physical_keycode in [KEY_B,KEY_X,KEY_Z,KEY_1,KEY_2,KEY_3,KEY_4,KEY_5]:
		return
	super._input(event)


func _aim(_states: Dictionary) -> void:
	pass


func _wall(z: float) -> Node3D:
	var wall := _node(shell,Vector3(0,0,z))
	for x in [24.06,25.90,26.6,28.6,28.95]:
		_part(wall,Vector3(x,1.47,0),Vector3(0.13,2.95,0.19),HULL)
	for pair in [[26.24,0.7],[28.78,0.38]]:
		_part(wall,Vector3(pair[0],1.28,0),Vector3(pair[1],2.56,0.14),COPPER)
	_part(wall,Vector3(27.58,0.44,0),Vector3(1.93,0.88,0.15),PLATE)
	_part(wall,Vector3(27.58,1.61,0),Vector3(1.93,1.36,0.05),"75dcee55")
	for y in [0.91,2.32]:
		_part(wall,Vector3(27.58,y,0),Vector3(2.05,0.08,0.25),AMBER)
	_part(wall,Vector3(26.5,2.66,0),Vector3(5.15,0.55,0.25),HULL)
	_part(wall,Vector3(25,2.33,0.09),Vector3(1.76,0.1,0.12),CYAN)
	return wall


func _plant() -> void:
	shell = _node(self)
	facade = _wall(-2.4)
	divider = _wall(-5.9)
	roof = _node(shell)
	west_wall = _node(shell)
	for side in [24,29]:
		var wall := west_wall if side == 24 else shell
		_part(wall,Vector3(side,1.47,-6.1),Vector3(0.12,2.94,7.4),PLATE)
		for i in 5:
			_part(wall,Vector3(side,1.5,-2.5-1.8*i),Vector3(0.19,3,0.17),HULL)
	_part(shell,Vector3(26.5,1.49,-9.8),Vector3(5.12,2.98,0.2),HULL)
	for i in 10:
		_part(roof,Vector3(24.25+0.5*i,3,-6.1),Vector3(0.49,0.16,7.65),TILE if i%2 else PLATE)
	for i in 8:
		_part(shell,Vector3(25,0.05,-2.8-0.92*i),Vector3(0.1,0.02,0.55),AMBER)
	shutter = _node(shell)
	for i in 10:
		_part(shutter,Vector3(25,0.12+i*0.23,-2.4),Vector3(1.72,0.215,0.17),COPPER)
	_part(shutter,Vector3(25,1.18,-2.27),Vector3(1.24,0.08,0.1),AMBER)


func _fixture(id: String, pos: Vector2) -> Node3D:
	var obj := _node(self,ground(pos))
	match id:
		"plant/generator":
			_part(obj,Vector3(0,0.39,0),Vector3(1.23,0.78,1.35),DECK)
			for i in 5:
				_drum(obj,Vector3(-0.46+i*0.23,0.92,0),0.095,0.66,COPPER)
			_part(obj,Vector3(0,0.4,0.69),Vector3(0.92,0.09,0.055),CYAN)
			for side in [-0.51,0.51]:
				_part(obj,Vector3(side,0.72,0),Vector3(0.09,1.48,1.39),AMBER)
		"plant/lamp":
			_part(obj,Vector3(0,2.74,0),Vector3(1.2,0.14,0.45),HULL)
			_part(obj,Vector3(0,2.62,0),Vector3(1.08,0.12,0.37),CYAN)
			light = OmniLight3D.new()
			obj.add_child(light)
			light.position = Vector3(0,2.35,0)
			light.omni_range = 5.5
			light.light_color = Color("a2fff0")
		"plant/machine":
			_part(obj,Vector3(0,0.42,0),Vector3(1.55,0.84,1.65),HULL)
			for x in [-0.57,0.57]:
				_drum(obj,Vector3(x,1.3,0),0.1,1.68,PLATE)
			_part(obj,Vector3(0,2.05,0),Vector3(1.56,0.35,1.1),COPPER)
			blade = _node(obj)
			_drum(blade,Vector3.ZERO,0.31,0.62,AMBER)
			for z in range(5):
				_part(obj,Vector3(0,0.9,0.15+0.24*z),Vector3(1,0.08,0.18),DECK)
		"plant/bin":
			for i in 4:
				for j in 2:
					var item := _make_item("scrap")
					item.reparent(obj,false)
					item.position = Vector3(0,i*0.49,j*0.6)
	return obj


func present(states: Dictionary, delta: float, auto_run: bool) -> void:
	super.present(states,delta,auto_run)
	var s: Dictionary = states[me]
	var f: Dictionary = s.fixtures
	beacon.visible = not f.has("plant/hall") and s.arrived
	if f.has("plant/hall") and shell == null: _plant()
	if shell != null:
		shell.visible = f.has("plant/hall")
		var inside: bool = s.domain in ["hall","shop"]
		facade.visible = first_person or not inside
		divider.visible = first_person or s.domain != "shop"
		roof.visible = not inside and s.pos.y > -0.4
		west_wall.visible = first_person or not inside
		shutter.visible = f.get("plant/door",{}).get("value",0) == 1
	for id in parts.keys():
		if not f.has(id):
			parts[id].queue_free()
			parts.erase(id)
	for id in f:
		if id in ["plant/hall","plant/door"]: continue
		if not parts.has(id): parts[id] = _fixture(id,f[id].pos)
		if id == "plant/lamp":
			light.light_energy = 0.85 if f[id].value else 0.0
			parts[id].get_child(1).visible = f[id].value > 0
		if id == "plant/bin":
			for child in parts[id].get_children():
				child.visible = child.get_index()*4 < f[id].value
		if id == "plant/machine":
			blade.position.y = 1.42+0.24*sin(_time*6) if f[id].running else 1.64
	if not first_person and s.domain in ["shop","hall"]:
		var target: Vector3 = avatars[me].position+Vector3(0.65,0.55,-0.4)
		camera.position = target+Vector3(-3,5.0,5.25)
		camera.look_at(target)
	elif not first_person and auto_run and me=="P2" and shell != null and shell.visible and absf(s.pos.x-25)<0.4 and s.pos.y>=-1.4:
		var here: Vector3 = avatars[me].position
		camera.position = here+Vector3(0.94,2.06,3.35)
		camera.look_at(here+Vector3(0.2,1,-3))
	if OS.get_environment("DWS_INDUSTRY_CAPTURE")=="1":
		if s.owner == "E" and s.domain == "shop" and f.has("plant/bin") and f["plant/bin"].value>0:
			_shot("workshop")
		elif me=="P2" and f.get("plant/bin",{}).get("value",0)>0 and s.domain == "site" and states.get("P1",{}).get("owner")=="E":
			_shot("observer")


func _shot(key: String) -> void:
	if captured.has(key): return
	captured[key] = true
	await RenderingServer.frame_post_draw
	var path := OS.get_environment("DWS_DUO_OUT").path_join(me+"-"+key+".png")
	if get_viewport().get_texture().get_image().save_png(path) == OK:
		print("FRAME ",key)


func _refresh_hud(mine: Dictionary, _partner: Dictionary, auto_run: bool) -> void:
	hud.text = "%s  ·  %s    %s    %s" % [me,mine.owner,PLACES.get(mine.domain,mine.domain),"АВТО" if auto_run else "ВРУЧНУЮ"]
	_stock.text = "Сырьё  %d    Комплекты  %d" % [mine.scrap,mine.kits]
	_status.text = "V   камера"
	_cross.visible = first_person
	_hotkeys.text = "WASD ход   F авто   T паром   B завод   O дверь   U генератор   L свет   K питание   M станок"
	var f: Dictionary = mine.fixtures
	if mine.domain=="shop":
		_hotkeys.text = "M станок    H загрузить    E забрать    C крафт    Q взять / бросить    G отдать    F авто"
	_task.text = ""
	if f.has("plant/machine"):
		_task.text = "В станке  %d    Готово  %d" % [f.get("plant/bin",{}).get("value",0),f["plant/machine"].value]
	elif f.has("plant/generator"):
		_task.text = "Мощность  %d Вт" % f["plant/generator"].value
	if mine.ack.get("seq",0)>ack_no:
		ack_no = mine.ack.seq
		status = ERRORS.get(mine.ack.result,"Готово")
		until = mine.tick+32
	_notice.text = "Пробел или WASD   взять управление" if auto_run else "F   автопилот"
	if mine.tick<until: _notice.text = status
	elif not auto_run and not mine.arrived: _notice.text = "Оба на палубу   •   T отплыть"
	elif not auto_run and not f.has("plant/hall"): _notice.text = "B   построить у жёлтого кольца"
	_task_tab.reset_size()
