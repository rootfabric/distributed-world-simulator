extends "res://scripts/research/fabric_planet/m8_range.gd"
## Three independent lanes. Shots share material coordinates and energy.
const Trace = preload("building_trace.gd")
const Tower = preload("building_tower.gd")
const IDS := ["stone","concrete","steel"]
const TINTS := ["ffbd78","e2e4e4","82d9fa"]
const ENERGIES := [24192.0,241920.0]
var models: Array[Tower] = []
const MAX_FLIGHTS := 32
const DISTANCE := 4.5
const SPEED := 24.0
var flights: Array[Dictionary] = []
var available := []
var launched := 0
var local_hits := 0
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
	bottom.text = "ЛКМ   фасады / обломок     ПКМ   поворот     F   фасад     R   повреждения     Пробел   шаг     H   сброс"
	_camera()


func reset(show: bool) -> void:
	if not started:
		started = true
		var third := Label.new()
		_label(third,Vector2.ZERO,480,20,TINTS[2])
		cards.append(third)
		shot.visible = false
	for flight in flights:
		_recycle(flight)
	flights.clear()
	launched = 0
	local_hits = 0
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
	home = models[1]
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
	return not flights.is_empty() or not schedule.active.is_empty()


func _target_at(pixel: Vector2) -> Dictionary:
	var eye := camera.project_position(pixel,camera.near)
	var ray := camera.project_ray_normal(pixel)
	var hit := Trace.new().cast(models,eye,eye+ray*120)
	cursor.visible = not hit.is_empty()
	if cursor.visible:
		cursor.position = hit.at-ray*0.04
	return hit


func _pick(pixel: Vector2) -> bool:
	return not _target_at(pixel).is_empty()


func _manual(pixel: Vector2) -> void:
	var hit := _target_at(pixel)
	dirty = true
	auto = false
	# Only matching exterior facades have a common material coordinate.
	# A specific fragment or surface behind a gap belongs to one lane.
	if hit.get("kind")=="wall" and hit.key%2==rear:
		_fire(hit.key,hit.point)
		return
	if flights.size()>=MAX_FLIGHTS:
		message = "Достигнут предел залпов в полёте (%d)" % MAX_FLIGHTS
		return
	var group := _rounds()
	var lane := models.find(hit.get("tower"))
	var ball: MeshInstance3D = group[maxi(0,lane)]
	var ray := camera.project_ray_normal(pixel)
	var at: Vector3 = hit.get("at",camera.project_position(pixel,camera.near)+ray*50)
	ball.position = at-ray*DISTANCE
	ball.scale = Vector3.ONE*(0.32+0.13*power)
	ball.visible = true
	flights.append({"lane":lane,"at":at,"ray":ray,"energy":ENERGIES[power],
		"left":DISTANCE,"rounds":group})
	launched += 1
	message = "Выстрел в пустоту" if lane<0 else "Выстрел по объекту   ·   "+models[lane].profile.name


func _rounds() -> Array:
	if not available.is_empty():
		return available.pop_back()
	var group := []
	for k in models.size():
		var ball := MeshInstance3D.new()
		ball.mesh = shot.mesh
		ball.material_override = shot.material_override
		add_child(ball)
		group.append(ball)
	return group


func _recycle(flight: Dictionary) -> void:
	for ball in flight.rounds:
		ball.visible = false
	available.append(flight.rounds)


func _fire(i: int,p: Vector2) -> void:
	dirty = true
	if flights.size()>=MAX_FLIGHTS:
		message = "Достигнут предел залпов в полёте (%d)" % MAX_FLIGHTS
		return
	var group := _rounds()
	for k in models.size():
		var w := models[k].walls[i]
		var ball: MeshInstance3D = group[k]
		ball.position = w.to_global(Vector3(p.x,p.y,Home.Slab.D+DISTANCE))
		ball.scale = Vector3.ONE*(0.32+0.13*power)
		ball.visible = w.live
	flights.append({"wall":i,"point":p,"ray":-home.walls[i].basis.z,"energy":ENERGIES[power],"left":DISTANCE,"rounds":group})
	launched += 1
	message = "Залп %d   ·   этаж %d" % [launched,i/2+1]


func _resolve_flight(flight: Dictionary) -> void:
	shots += 1
	if flight.has("lane"):
		if flight.lane<0:
			message = "Пролёт"
			_recycle(flight)
			return
		var b := models[flight.lane]
		# The old body may have moved, split, or changed from rigid to static.
		# Resolve the same line again without keeping a stale body or index.
		var hit := Trace.new().cast([b],flight.at-flight.ray*DISTANCE,flight.at+flight.ray*0.15)
		message = "Пролёт"
		if not hit.is_empty():
			message = b.strike_visible(hit,flight.ray,flight.energy)
			if message!="Пролёт":
				local_hits += 1
			schedule.wake(b)
		_recycle(flight)
		return
	var hits := 0
	for b in models:
		if b.impact(flight.wall,flight.point,flight.energy):
			hits += 1
			schedule.wake(b)
	message = "Этаж %d     ·     попаданий %d / 3"%[flight.wall/2+1,hits]
	_recycle(flight)


func _physics_process(dt: float) -> void:
	# Step existing debris even when rounds are in flight. New impacts enqueue
	# fragments for the next tick, preserving the M9 contact ordering.
	if _busy():
		schedule.step(dt)
		# Flights have the same speed and distance, so arrivals are FIFO.
		var finished := 0
		for flight in flights:
			var travel := minf(flight.left,SPEED*dt)
			flight.left -= travel
			if flight.left<=0:
				finished += 1
				_resolve_flight(flight)
			else:
				var motion: Vector3 = flight.ray*travel
				for ball in flight.rounds:
					ball.position += motion
		for i in finished:
			flights.pop_front()
		dirty = true
	elif auto:
		pause += 1
		if pause>=80:
			pause = 0
			if stage<Tower.GUIDED.size():
				_guide()
			else:
				auto = false
				message = "Управление передано"
				dirty = true
	if dirty:
		_report()
		dirty = false


func _guide() -> void:
	if stage>=Tower.GUIDED.size():
		stage = 0
	var count := launched
	_fire((floors-1)*2+rear if top else rear,Tower.GUIDED[stage])
	if launched>count:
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
				if not auto:
					power = k-KEY_1
			KEY_D,KEY_B:
				top = k==KEY_D
				reset(true)
			KEY_H: reset(false)
			KEY_SPACE:
				auto = false
				_guide()
			KEY_F:
				if not auto:
					rear = 1-rear
					_camera()
			KEY_R:
				debug = not debug
				for b in models:
					for w in b.walls:
						if w.live:
							w.overlay(debug)
		dirty = true
	if e is InputEventMouseMotion:
		if e.button_mask & MOUSE_BUTTON_MASK_RIGHT:
			angle = clampf(angle-e.relative.x*0.005,-0.52,0.52)
			pitch = clampf(pitch+e.relative.y*0.005,0.03,0.47)
			_camera()
		else:
			_pick(e.position)
	if e is InputEventMouseButton and e.pressed and e.button_index==MOUSE_BUTTON_LEFT:
		_manual(e.position)


func _report() -> void:
	var mode := "ПОКАЗ" if auto else ("ДИНАМИКА" if _busy() else "ПОКОЙ")
	header.text = "FABRIC     /     %s          %s          %.2f кДж          Залпов  %d     ·     В полёте  %d" % ["3 ЭТАЖА" if floors==3 else "5 ЭТАЖЕЙ",mode,ENERGIES[power]/1000,launched,flights.size()]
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
			"splits":b.debris.splits,"dust":b.dust,"balance":b.balance(),"causes":b.history.map(func(entry):return entry.cause)})
	var target := get_viewport().get_final_transform()*camera.unproject_position(home.walls[0].to_global(Vector3(3,0.66,Home.Slab.D)))
	info.text = "%s      ·      Движущихся обломков  %d     ·     Вторичных контактов   %d  /  %d  /  %d" % [
		message if message!="" else "Три независимые конструкции",active,models[0].contacts,models[1].contacts,models[2].contacts]
	helper.text = "3 / 5   этажность      1 / 2   энергия      D   серия по верхнему этажу      B   серия по первому этажу"
	status = JSON.stringify({"samples":samples,"local_hits":local_hits,"shots":shots,"launched":launched,"flights":flights.size(),"stage":stage,"auto":auto,"active":active,
		"busy":_busy(),"floors":floors,"power":power,"top":top,"target":[target.x,target.y]})
