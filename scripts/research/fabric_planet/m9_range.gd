extends "res://scripts/research/fabric_planet/m8_range.gd"
const Tower = preload("res://scripts/research/fabric_planet/m9_tower.gd")
var towers: Array[Tower] = []
var ledger := []
var second := MeshInstance3D.new()
var zoom := false


func _ready() -> void:
	super._ready()
	get_window().title = "FABRIC   /   M9   /   Каскадное обрушение"
	second.mesh = shot.mesh
	second.material_override = shot.material_override
	second.visible = false
	add_child(second)
	for i in 5:
		var label := Label.new()
		_label(label,Vector2(670,202+i*86),260,19,"bad0d7")
		ledger.append(label)
	for side in [-1,1]:
		for z in [-1,1]:
			_block(self,Vector3(side*9,0.01,z*2.75),Vector3(6,0.01,0.06),"ffb652" if side<0 else "6edaca")
	header.position.y = 8
	for card in cards:
		card.position.y = 59
	info.position.y = 746
	helper.position.y = 796
	bottom.position.y = 846
	bottom.text = "ПКМ   вращение       F   фасад       Z   завал       R   трещины       Пробел   этап       H   сброс       D   показ"


func reset(show: bool) -> void:
	schedule.active.clear()
	for t in towers:
		t.free()
	towers.clear()
	for k in 2:
		var t := Tower.new()
		t.secondary = k==1
		t.layer = 2<<k
		t.position.x = k*18-9
		add_child(t)
		t.setup(cache)
		towers.append(t)
	home = towers[1]
	rear = 0
	angle = -0.21
	pitch = 0.16
	zoom = false
	debug = false
	speed = 24
	choice = 2
	auto = show
	pause = 0
	stage = 0
	message = ""
	firing = -1
	shot.visible = false
	second.visible = false
	_camera()


func _camera() -> void:
	var center := Vector3(9 if zoom else 0,4.2 if zoom else 7.9,0)
	camera.size = 26 if zoom else 47
	var a := clampf(angle,-0.54,0.54) if not zoom else angle
	var dir := Vector3(sin(a),tan(pitch),cos(a))*(1-2*rear)
	dir.y = tan(pitch)
	camera.position = center+dir*36
	camera.look_at(center)
	cursor.visible = false
	dirty = true


func _pick(pixel: Vector2) -> bool:
	cursor.visible = false
	var pos = Plane(Vector3.BACK,(1-2*rear)*Home.SPAN/2).intersects_ray(
		camera.project_ray_origin(pixel),camera.project_ray_normal(pixel))
	if pos==null:
		return false
	for t in towers:
		for i in range(rear,t.walls.size(),2):
			var wall := t.walls[i]
			if not wall.live:
				continue
			var p := wall.to_local(pos)
			var uv := Vector2(p.x,p.y)
			if Home.Slab.cell(uv)>=0:
				aim = uv
				selected = i
				cursor.visible = true
				cursor.position = pos+wall.basis.z*0.02
				return true
	return false


func _busy() -> bool:
	return firing>=0 or not schedule.active.is_empty()


func _fire(i: int,p: Vector2) -> void:
	if _busy() or not (towers[0].walls[i].live or home.walls[i].live):
		return
	selected = i
	firing = i
	contact = p
	velocity = speed
	energy = WEIGHT[choice]*velocity*velocity/2.0
	shot.position = home.walls[i].to_global(Vector3(p.x,p.y,4.8))
	shot.scale = Vector3.ONE*(0.18+0.08*choice)
	second.scale = shot.scale
	second.position = shot.position-Vector3.RIGHT*18
	shot.visible = home.walls[i].live
	second.visible = towers[0].walls[i].live
	cursor.visible = false
	message = ""
	dirty = true


func _guide() -> void:
	if _busy() or stage>=3:
		return
	rear = 0
	zoom = false
	_camera()
	choice = 2
	speed = 24
	_fire(Tower.TOP*2,Tower.GUIDED[stage])
	stage += 1


func _input(e: InputEvent) -> void:
	if towers.is_empty():
		return
	if e is InputEventKey and e.pressed and not e.echo and not auto:
		if e.physical_keycode==KEY_Z:
			zoom = not zoom
			_camera()
			return
		if e.physical_keycode==KEY_R:
			for wall in towers[0].walls:
				if wall.live:
					wall.overlay(not debug)
	super._input(e)


func _contact() -> void:
	var accepted := false
	for t in towers:
		if t.impact(firing,contact,energy):
			accepted = true
			schedule.wake(t)
	if not accepted:
		message = "Попадание в проём"
	second.visible = false


func _physics_process(dt: float) -> void:
	super._physics_process(dt)
	if second.visible:
		second.position = shot.position-Vector3.RIGHT*18


func _report() -> void:
	var t := towers[1]
	var state := "ПОКАЗ" if auto else ("ДИНАМИКА" if _busy() else "ПОКОЙ")
	header.text = "FABRIC    /    M9          КАСКАДНОЕ ОБРУШЕНИЕ             %s           %d кг   ×   %d м/с           %d Дж" % [
		state,WEIGHT[choice],speed,WEIGHT[choice]*speed*speed/2]
	for k in 2:
		var model := towers[k]
		var card: Label = cards[1-k if rear else k]
		card.visible = not zoom or k==1
		card.position.x = 422 if zoom else (32+780*(1-k if rear else k))
		card.add_theme_color_override("font_color",Color(GOLD if k==0 else MINT))
		card.text = "%s       Плит осталось   %d / 5       Тел   %d" % [
			"БЕЗ ВТОРИЧНОГО УЩЕРБА" if k==0 else "ВТОРИЧНЫЕ УДАРЫ",
			model.decks.size(),model.debris.active.size()]
	for j in ledger.size():
		var level := Tower.TOP-j
		var label: Label = ledger[j]
		label.visible = not zoom
		var text := "на опорах"
		var color := "bad0d7"
		if not t.decks.has(level):
			text = "утрата опоры"
			color = "ffb35a"
			for ev in t.history:
				if ev.floor==level+1:
					var why: String = {"shot":"снаряд","impact":"удар","weight":"вес"}[ev.cause]
					text = "%s   %.2f с" % [why,ev.tick/60.0]
					color = "ff875c"
		label.text = "%d этаж    ·    %s" % [level+1,text]
		label.add_theme_color_override("font_color",Color(color))
	if t.last_shock.is_empty():
		info.text = "Две одинаковые башни     ·     %.1f т каждая     ·     Удары по одним координатам обоих фасадов" % (t.stock/1000)
	else:
		var ev := t.last_shock
		info.text = "Вторичные контакты   %d       Последний   %d этаж      %.0f кг   ×   %.2f м/с      Передано   %.2f кДж       Пик тел   %d" % [
			t.contacts,ev.floor,ev.kg,ev.speed,ev.joules/1000,t.peak]
	helper.text = "ЛКМ   парный выстрел        1–3   масса        Колесо / ±   скорость"
	if auto:
		helper.text += "        ·        "+["Сравнение","Центральный простенок","Левый простенок","Правый простенок"][stage]
	elif message!="":
		helper.text += "        ·        "+message
	var target := camera.unproject_position(t.walls[8].to_global(Vector3(3,0.66,0.3)))
	status = JSON.stringify({"auto":auto,"busy":_busy(),"stage":stage,"hits":t.hits,"lost":t.deck_losses,
		"control":towers[0].deck_losses,"chain":t.history,"peak":t.peak,"active":t.debris.active.size(),
		"contacts":t.contacts,"balance":t.balance(),"zoom":zoom,"target":[target.x,target.y]})
