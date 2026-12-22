extends "res://scripts/research/fabric_planet/m8_range.gd"
## Three independent lanes. Shots share material coordinates and energy.
const Tower = preload("building_tower.gd")
const IDS := ["stone","concrete","steel"]
const TINTS := ["ffbd78","e2e4e4","82d9fa"]
const ENERGIES := [24192.0,241920.0]
var models: Array[Tower] = []
var rounds: Array[MeshInstance3D] = []
var floors := 5
var power := 0
var top := true
var shots := 0
var spacing := 13.0
var started := false


func _ground_size() -> Vector3:
	return Tower.GROUND


func _ready() -> void:
	super._ready()
	get_window().title = "FABRIC   /   Три материала   /   Разрушение домов"
	bottom.text = "ЛКМ   выстрел по трём     ПКМ   поворот     F   фасад     R   повреждения     Пробел   шаг     H   сброс"
	_camera()


func reset(show: bool) -> void:
	if not started:
		started = true
		var third := Label.new()
		_label(third,Vector2.ZERO,480,20,TINTS[2])
		cards.append(third)
		rounds.append(shot)
		for j in 2:
			var model := MeshInstance3D.new()
			model.mesh = shot.mesh
			model.material_override = shot.material_override
			add_child(model)
			rounds.append(model)
	schedule.active.clear()
	for model in models:
		model.free()
	models.clear()
	spacing = 14.3 if floors==5 else 10.5
	for k in 3:
		var b := Tower.new(floors,IDS[k])
		b.layer = 2<<k
		b.position.x = spacing*(k-1)
		add_child(b)
		b.setup(cache)
		models.append(b)
		rounds[k].visible = false
	home = models[1]
	firing = -1
	shots = 0
	stage = 0
	pause = 0
	auto = show
	angle = -0.22
	pitch = 0.13
	rear = 0
	debug = false
	message = ""
	_camera()


func _camera() -> void:
	var center := Vector3(0,floors*Home.HEIGHT*0.5-0.44,0)
	camera.size = 51.5 if floors==5 else 36.5
	var dir := Vector3(sin(angle),0,cos(angle))*(1-2*rear)
	dir.y = tan(pitch)
	camera.position = center+dir*50.0
	camera.look_at(center)
	cursor.visible = false
	dirty = true


func _busy() -> bool:
	return firing>=0 or not schedule.active.is_empty()


func _pick(pixel: Vector2) -> bool:
	cursor.visible = false
	var pos = Plane(Vector3.BACK,(1-2*rear)*Home.SPAN/2).intersects_ray(
		camera.project_ray_origin(pixel),camera.project_ray_normal(pixel))
	if pos==null:
		return false
	for b in models:
		for i in range(rear,b.walls.size(),2):
			var p := b.walls[i].to_local(pos)
			var uv := Vector2(p.x,p.y)
			if Home.Slab.cell(uv)>=0 and b.walls[i].live:
				selected = i
				aim = uv
				cursor.visible = true
				cursor.position = pos+b.walls[i].basis.z*0.02
				return true
	return false


func _fire(i: int,p: Vector2) -> void:
	if _busy():
		return
	selected = i
	firing = i
	contact = p
	velocity = 24.0
	energy = ENERGIES[power]
	message = ""
	cursor.visible = false
	for k in 3:
		var w := models[k].walls[i]
		rounds[k].position = w.to_global(Vector3(p.x,p.y,4.8))
		rounds[k].scale = Vector3.ONE*(0.32+0.13*power)
		rounds[k].visible = w.live
	dirty = true


func _contact() -> void:
	shots += 1
	var hits := 0
	for k in 3:
		var b := models[k]
		if b.impact(firing,contact,energy):
			hits += 1
			schedule.wake(b)
		rounds[k].visible = false
	message = "Этаж %d     ·     попаданий %d / 3"%[firing/2+1,hits]


func _physics_process(dt: float) -> void:
	super._physics_process(dt)
	if firing>=0:
		rounds[1].position = shot.position+Vector3.RIGHT*spacing
		rounds[2].position = shot.position+Vector3.RIGHT*spacing*2


func _guide() -> void:
	if _busy() or stage>=Tower.GUIDED.size():
		return
	_fire((floors-1)*2+rear if top else rear,Tower.GUIDED[stage])
	stage += 1


func _input(e: InputEvent) -> void:
	if models.is_empty():
		return
	if e is InputEventKey and e.pressed and not e.echo:
		var k: int = e.physical_keycode if e.physical_keycode else e.keycode
		match k:
			KEY_3,KEY_5:
				floors = 3 if k==KEY_3 else 5
				reset(false)
			KEY_1,KEY_2:
				if not auto and not _busy():
					power = k-KEY_1
			KEY_D,KEY_B:
				top = k==KEY_D
				reset(true)
			KEY_H: reset(false)
			KEY_SPACE:
				if not auto:
					_guide()
			KEY_F:
				if not _busy() and not auto:
					rear = 1-rear
					_camera()
			KEY_R:
				debug = not debug
				for b in models:
					for w in b.walls:
						if w.live:
							w.overlay(debug)
		dirty = true
	if auto:
		return
	if e is InputEventMouseMotion:
		if e.button_mask & MOUSE_BUTTON_MASK_RIGHT:
			angle = clampf(angle-e.relative.x*0.005,-0.52,0.52)
			pitch = clampf(pitch+e.relative.y*0.005,0.03,0.47)
			_camera()
		elif not _busy():
			_pick(e.position)
	if e is InputEventMouseButton and e.pressed and e.button_index==MOUSE_BUTTON_LEFT:
		if not _busy() and _pick(e.position):
			_fire(selected,aim)


func _report() -> void:
	var mode := "ПОКАЗ" if auto else ("ДИНАМИКА" if _busy() else "ПОКОЙ")
	header.text = "FABRIC     /     %s          %s          %.2f кДж          Залпов  %d" % ["3 ЭТАЖА" if floors==3 else "5 ЭТАЖЕЙ",mode,ENERGIES[power]/1000,shots]
	var samples := []
	var active := 0
	for k in 3:
		var b := models[k]
		var card: Label = cards[k]
		var x := camera.unproject_position(b.position).x
		card.position = Vector2(x-207,73)
		card.size.x = 414
		card.add_theme_color_override("font_color",Color(TINTS[k]))
		card.text = "%s   ·   %.1f т    |    Плит %d / %d" % [b.profile.name,b.stock/1000,b.decks.size(),floors]
		active += b.debris.active.size()
		samples.append({"hits":b.hits,"lost":b.deck_losses,"peak":b.peak,"contacts":b.contacts,
			"balance":b.balance(),"causes":b.history.map(func(entry):return entry.cause)})
	var target := get_viewport().get_final_transform()*camera.unproject_position(home.walls[0].to_global(Vector3(3,0.66,Home.Slab.D)))
	info.text = "%s      ·      Движущихся обломков  %d     ·     Вторичных контактов   %d  /  %d  /  %d" % [
		message if message!="" else "Три независимые конструкции",active,models[0].contacts,models[1].contacts,models[2].contacts]
	helper.text = "3 / 5   этажность      1 / 2   энергия      D   серия по верхнему этажу      B   серия по первому этажу"
	status = JSON.stringify({"samples":samples,"shots":shots,"stage":stage,"auto":auto,"active":active,
		"busy":_busy(),"floors":floors,"power":power,"top":top,"target":[target.x,target.y]})
