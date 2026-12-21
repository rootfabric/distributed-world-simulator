extends "res://scripts/runtime/networked_gameplay/planet_duo/build_view.gd"

const Frame = preload("res://scripts/research/fabric_planet/room_frame.gd")
const NAMES := ["Кладка","Раствор","Крепёж","Груз ±10 кг","Удар"]
const TONES := ["d8995f","bc6242","4e8193"]
const H := Frame.PITCH
const FLOOR := 0.105
var projection := {}
var tiles := {}
var meshes := {}
var target := Vector3i.ZERO
var adjacent := Vector3i.ZERO
var aimed := false
var orbit := 0
var base: Node3D
var cursor_box: MeshInstance3D


func setup(player: String) -> bool:
	if not super.setup(player):
		return false
	get_window().title = "FABRIC   /   F13   Мастерская   /   " + me
	for i in NAMES.size():
		_options[i].text = str(i+1)+"   "+NAMES[i]
	for id in tags:
		tags[id].font_size = 23
	base = _node(self,ground(Frame.ORIGIN))
	_part(base,Vector3(0,0.055,0),Vector3(7*H,0.09,5*H),"263c50")
	for x in range(-3,4):
		for z in range(-2,3):
			_part(base,Vector3(x*H,0.099,z*H),Vector3(H-0.018,0.012,H-0.018),"67828b")
	for side in [-1,1]:
		_part(base,Vector3(side*H*3.5,0.09,0),Vector3(0.026,0.06,5*H),AMBER)
	cursor_box = _part(base,Vector3.ZERO,Vector3.ONE*(H+0.014),"70ffe675")
	cursor_box.visible = false
	return true


func _input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		if event.physical_keycode == KEY_H:
			_request(Vector3i.ZERO,6)
			return
		if event.physical_keycode == KEY_K and aimed and building:
			_request(target,7)
			return
		if event.physical_keycode == KEY_Z:
			orbit = (orbit+1)%8
			return
	if event is InputEventMouseButton and event.pressed and not first_person and building:
		if event.button_index in [MOUSE_BUTTON_WHEEL_DOWN,MOUSE_BUTTON_WHEEL_UP]:
			orbit = posmod(orbit+(1 if event.button_index == MOUSE_BUTTON_WHEEL_UP else -1),8)
			return
	super._input(event)


func _request(cell: Vector3i, tool: int) -> void:
	if projection.is_empty() or not _pending.is_empty():
		return
	_manual = true
	_pending = {"action":"build","spec":{"cell":cell,"revision":projection.revision,"tool":tool}}


func _queue(removing: bool) -> void:
	if not _latest.has(me):
		return
	_aim(_latest)
	if removing and aimed:
		_request(target,5)
	elif not removing and (selected <= 2 or aimed) and cursor_box.visible:
		_request(adjacent if selected <= 2 else target,selected)


func _block(v: Dictionary) -> Node3D:
	var obj := _node(base)
	if v.group == 0:
		for i in 4:
			var part := _part(obj,Vector3((i%2-0.5)*0.22,-0.19,(floori(i/2.0)-0.5)*0.21),
				Vector3(0.17,0.11,0.18),TONES[v.joint])
			part.rotation.y = i*0.6
		return obj
	var color: String = TONES[v.joint]
	if v.group > 0:
		color = "645665"
	elif v.ratio > 1000:
		color = "e44736"
	elif v.damage:
		color = "b34d38"
	elif v.ratio >= 850:
		color = "e89d32"
	_part(obj,Vector3.ZERO,Vector3.ONE*(H-0.022),color)
	if v.joint == 2:
		_part(obj,Vector3.ZERO,Vector3(H-0.014,0.066,H-0.014),"294153")
		for x in [-0.18,0.18]:
			_part(obj,Vector3(x,0,0.27),Vector3(0.035,0.035,0.016),"c3d1d4")
	elif v.joint == 1:
		_part(obj,Vector3(0,-0.248,0),Vector3(H-0.015,0.035,H-0.015),"ecc699")
	else:
		for y in [-0.14,0.14]:
			_part(obj,Vector3(0,y,0),Vector3(H-0.014,0.027,H-0.014),"925939")
	if v.damage:
		for i in 3:
			var cut := _part(obj,Vector3(-0.03,(i-1)*0.137,0.272),Vector3(0.028,0.18,0.015),INK)
			cut.rotation.z = 0.62 if i%2 else -0.62
	if v.cargo:
		var cargo := _node(obj,Vector3.UP*0.405)
		_part(cargo,Vector3.ZERO,Vector3(0.43,0.26,0.43),"f4bb42")
		for x in [-0.125,0.125]:
			_part(cargo,Vector3.RIGHT*x,Vector3(0.047,0.275,0.45),INK)
	return obj


func _sync_items(mine: Dictionary, shift: float) -> void:
	var copy := mine.duplicate()
	copy.placed = []
	super._sync_items(copy,shift)
	var r: Dictionary = mine.placed[0].get("room",{}) if not mine.placed.is_empty() else {}
	base.visible = not r.is_empty()
	if projection == r:
		return
	projection = r
	tiles.clear()
	var a: PackedInt32Array = r.get("blocks",PackedInt32Array())
	for i in range(0,a.size(),9):
		var p := Vector3i(a[i],a[i+1],a[i+2])
		var v := {"joint":a[i+3],"damage":a[i+4],"cargo":a[i+5],"ratio":a[i+6],"group":a[i+8]}
		var key := [v.joint,v.damage>0,v.cargo,v.ratio>1000,v.ratio>=850,v.group]
		if not meshes.has(p) or meshes[p].key != key:
			if meshes.has(p):
				meshes[p].node.queue_free()
			meshes[p] = {"key":key,"node":_block(v)}
		v.pos = Frame.local(p)+Vector3.UP*(FLOOR-a[i+7]*0.001)
		meshes[p].node.position = v.pos
		tiles[p] = v
	for p in meshes.keys():
		if not tiles.has(p):
			meshes[p].node.queue_free()
			meshes.erase(p)


func _aim(states: Dictionary) -> void:
	_target_tile.visible = false
	cursor_box.visible = false
	aimed = false
	_reason = ""
	if projection.is_empty() or not building:
		return
	if not first_person and states[me].pos.distance_to(Frame.ORIGIN) < 6.5:
		var center := base.position + Vector3.UP*1.36
		camera.position = center+Vector3(-1.65,3.25,6.6).rotated(Vector3.UP,orbit*PI/4.0)
		camera.look_at(center)
	var pixel := get_viewport().get_visible_rect().size*0.5 if first_person else _mouse
	if pixel.x < 0 or pixel.y < 0:
		return
	var start := camera.project_ray_origin(pixel)-base.position
	var ray := camera.project_ray_normal(pixel)
	var best := 25.0
	for p in tiles:
		var v: Dictionary = tiles[p]
		var delta := Vector3.ZERO
		var dims := Vector3.ONE*H
		if v.group == 0:
			delta.y = -0.2
			dims.y = 0.14
		if v.cargo and v.group != 0:
			dims.y += 0.27
			delta.y += 0.135
		var box := AABB(v.pos+delta-dims*0.5,dims)
		var hit = box.intersects_ray(start,ray)
		if hit == null or start.distance_to(hit) >= best:
			continue
		best = start.distance_to(hit)
		target = p
		aimed = true
		var rel: Vector3 = hit-v.pos
		var axis := rel.abs().max_axis_index()
		adjacent = p
		adjacent[axis] += 1 if rel[axis]>0 else -1
	if not aimed:
		var plane = Plane(Vector3.UP,FLOOR).intersects_ray(start,ray)
		if plane == null or selected > 2:
			return
		adjacent = Vector3i(roundi(plane.x/H),0,roundi(plane.z/H))
	if selected < 3:
		if not Frame.inside(adjacent) or tiles.has(adjacent):
			return
		cursor_box.position = Frame.local(adjacent)+Vector3.UP*FLOOR
	else:
		cursor_box.position = tiles[target].pos
	cursor_box.visible = true


func _refresh_hud(mine: Dictionary, partner: Dictionary, auto_run: bool) -> void:
	super._refresh_hud(mine,partner,auto_run)
	hud.text = "F13   /   "+me+"   ·   "+mine.owner
	_stock.text = "Материалы  %d" % mine.scrap
	_hint.text = "Z   ракурс"
	_hotkeys.text = "ЛКМ  действие   ПКМ  снять   K  подпорка   H  ремонт   Z  вид   B  стройка   V  камера"
	if projection.is_empty():
		_status.text = "Площадка на западном берегу"
		return
	var r := projection
	_status.text = "%d бл.   %.0f кг на опорах   %.0f Н   Пик %d%%" % [
		tiles.size(),r.mass,r.force,roundi(r.peak*100.0)]
	_status.modulate = Color("ff8468" if r.peak>1.0 else TEAL)
	_task.text = "Группы %d   Разрывы %d   Ремонт %d" % [r.groups,r.cuts,r.repairs]
	if r.falling > 0:
		_notice.text = "Падают фрагменты · %d" % r.falling
	elif r.peak > 1.0:
		_notice.text = "Перегрузка · уберите груз!"
	elif mine.notice != "" and not mine.notice.begins_with("Сборка") and mine.notice != "Удар по блоку":
		_notice.text = mine.notice
	elif aimed:
		var v: Dictionary = tiles[target]
		_notice.text = "%s   %d%%   Урон %d%%" % [NAMES[v.joint],roundi(v.ratio*0.1),roundi(v.damage/0.3)]
	else:
		_notice.text = mine.notice if mine.notice != "" else "Площадка 7 × 5   ·   шаг 55 см"
	_task_tab.reset_size()
