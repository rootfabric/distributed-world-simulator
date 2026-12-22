extends "res://scripts/research/fabric_planet/m8_range.gd"
## Three independent lanes. Shots share material coordinates and energy.
const Trace = preload("building_trace.gd")
const Tower = preload("building_tower.gd")
const IDS := ["stone","concrete","steel"]
const TINTS := ["ffbd78","e2e4e4","82d9fa"]
const ENERGIES := [24192.0,241920.0]
const Budget = preload("rubble_contacts.gd").StepBudget
var budget := Budget.new()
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
const SOILS := ["sand","soil","rock"]
const NAMES := ["Песок","Земля","Скала"]
var soil := 1
var ground_mode := false
var dropped_on := 1
var samples_mode := false
var drop_height := 0.0
var offset_material := 0
const SAMPLE_ROW := Vector3(6.3,0,0)
const SAMPLE_CENTER := Vector3(0,0.125,42)
var started := false


func _ground_size() -> Vector3:
	return Tower.GROUND


func _ready() -> void:
	super._ready()
	get_window().title = "FABRIC   /   Три материала   /   Локальное разрушение плит"
	_camera()


func reset(show: bool) -> void:
	ground_mode = false
	drop_height = 0
	samples_mode = false
	bottom.text = "ЛКМ   фасады / обломок     ПКМ   поворот     F   фасад     R   повреждения     Пробел   шаг     H   сброс"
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
	budget = Budget.new()
	for model in models:
		model.free()
	models.clear()
	spacing = 14.3 if floors==5 else 10.5
	for k in 3:
		var b := Tower.new(floors,IDS[k])
		b.clashes.ground_id = SOILS[soil]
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


func _samples() -> void:
	reset(false)
	samples_mode = true
	power = 0
	angle = 0
	pitch = 0.59
	var size := Vector3(4.8,0.24,2)
	for i in models.size():
		var b := models[i]
		var at := SAMPLE_CENTER+SAMPLE_ROW*(i-1)-b.position
		b.stock += b.deck_mass()/3
		var parts := [AABB(-size/2,size)]
		b._queue(parts,Transform3D(Basis.IDENTITY,at),Vector3.ZERO,Vector3.ZERO,b.deck_color)
		b.pending.back().append(Tower.FragmentPanel.blank(b.material_id,parts))
		schedule.wake(b)
	_camera()


func drop_test(height: float,shift: int,damage := true,both_moving := false) -> void:
	reset(false)
	samples_mode = true
	drop_height = height
	offset_material = shift
	angle = 0
	pitch = 0.49
	for i in models.size():
		var b := models[i]
		b.clashes.enabled = damage
		var center := SAMPLE_CENTER+SAMPLE_ROW*(i-1)
		b.sample_box(IDS[i],Vector3(4.8,0.24,2),center,not both_moving)
		b.sample_box(IDS[(i+shift)%3],Vector3(2,0.96,2),center+Vector3.UP*(height+0.60),false)
		schedule.wake(b)
	_camera()


func ground_test(height: float) -> void:
	reset(false)
	samples_mode = true
	ground_mode = true
	dropped_on = soil
	drop_height = height
	angle = 0
	pitch = 0.49
	for i in models.size():
		var b := models[i]
		var center := SAMPLE_CENTER+SAMPLE_ROW*(i-1)
		b.sample_box(IDS[i],Vector3(4.8,0.24,2),center+Vector3.UP*height,false)
		schedule.wake(b)
	_camera()


func _camera() -> void:
	var center := Vector3(0,floors*Home.HEIGHT*0.5-0.44,0)
	camera.size = 51.5 if floors==5 else 36.5
	if samples_mode:
		center = SAMPLE_CENTER
		camera.size = 19.5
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
		budget.begin()
		for b in models:
			b.clashes.budget = budget
		schedule.step(dt)
		for b in models:
			b.clashes.budget = null
		# The scheduler iterates backwards. Let the first waiting tower
		# go first, including when every single impact exceeds the limit.
		if budget.first!=null and schedule.active.has(budget.first):
			while schedule.active.back()!=budget.first:
				schedule.active.push_front(schedule.active.pop_back())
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
				message = "Управление передано" if power==0 else "Мощный заряд   ·   1 для вмятин"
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
			KEY_M: _samples()
			KEY_T:
				soil = (soil+1)%SOILS.size()
				if not ground_mode:
					for b in models:
						b.clashes.ground_id = SOILS[soil]
			KEY_G: ground_test(5.0 if power==0 else 12.0)
			KEY_C,KEY_V: drop_test(5.0 if power==0 else 12.0,0 if k==KEY_C else 1)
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
				if samples_mode:
					return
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
			pitch = clampf(pitch+e.relative.y*0.005,0.3 if samples_mode else 0.03,1.45 if samples_mode else 0.47)
			_camera()
		else:
			_pick(e.position)
	if e is InputEventMouseButton and e.pressed and e.button_index==MOUSE_BUTTON_LEFT:
		_manual(e.position)


func _report() -> void:
	var mode := "ПОКАЗ" if auto else ("ДИНАМИКА" if _busy() else "ПОКОЙ")
	header.text = "FABRIC     /     %s          %s          %.2f кДж          Залпов  %d     ·     В полёте  %d" % ["ОБЛОМКИ" if samples_mode else "3 ЭТАЖА" if floors==3 else "5 ЭТАЖЕЙ",mode,ENERGIES[power]/1000,launched,flights.size()]
	var samples := []
	var active := 0
	for k in 3:
		var b := models[k]
		var card: Label = cards[k]
		var x := camera.unproject_position(b.position).x
		if samples_mode:
			x = camera.unproject_position(SAMPLE_CENTER+SAMPLE_ROW*(k-1)).x
		card.position = Vector2(x-207,73)
		card.size.x = 414
		card.add_theme_color_override("font_color",Color(TINTS[k]))
		card.text = "%s   ·   %.1f т    |    Плит %d / %d" % [b.profile.name,b.stock/1000,b.decks.size(),floors]
		if samples_mode:
			card.text = "%s    |    Сколов %d" % [b.profile.name,b.debris.splits]
			if k==2:
				card.text = "Сталь    |    Вмятин %d    Пробоев %d" % [b.bends,b.debris.splits]
		if drop_height>0:
			card.text = "%s ↓ %s   |   Расколы %d   Изгибы %d" % [models[(k+offset_material)%3].profile.name,
				b.profile.name,b.clashes.splits,b.clashes.folds]
			card.add_theme_font_size_override("font_size",17)
		else:
			card.add_theme_font_size_override("font_size",20)
		if ground_mode:
			card.text = "%s   |   Расколы %d   Изгибы %d" % [b.profile.name,b.clashes.splits,b.clashes.folds]
		elif not samples_mode and b.debris.parked.size()>0:
			card.text = "%s    |    Обломков %d    Тел %d" % [b.profile.name,b.debris.parked.size(),b.pile.body_count()]
		active += b.debris.active.size()
		samples.append({"group_rest":b.pile.rest.retired,"jitter":b.pile.rest.jitter_retired,
			"linked":b.pile.rest.linked,"wake_checks":b.pile.checked,"hits":b.hits,"lost":b.deck_losses,"peak":b.peak,"contacts":b.contacts,
			"ground":b.clashes.landings,"bodies":b.pile.body_count(),"parked":b.debris.parked.size(),"pairs":b.clashes.pairs,"contact_splits":b.clashes.splits,"folds":b.clashes.folds,"bends":b.bends,"splits":b.debris.splits,"dust":b.dust,"balance":b.balance(),"causes":b.history.map(func(entry):return entry.cause)})
	var target := get_viewport().get_final_transform()*camera.unproject_position(home.walls[0].to_global(Vector3(3,0.66,Home.Slab.D)))
	info.text = "%s      ·      Движущихся обломков  %d     ·     Ударов обломков   %d  /  %d  /  %d" % [
		message if message!="" else "Три независимые конструкции",active,models[0].clashes.pairs,models[1].clashes.pairs,models[2].clashes.pairs]
	helper.text = "3 / 5   этажи     1 / 2   энергия     D / B   верх / низ     M   плиты     C / V   блоки     G   сброс     T   грунт · "+NAMES[soil]
	if samples_mode:
		info.text = "%s      ·      Движущихся обломков  %d" % [message if message!="" else "Плиты 4,8 × 2 × 0,24 м",active]
		helper.text = "1 / 2   энергия      ЛКМ   удар по выбранной плите      ПКМ   осмотр      M   новые плиты      H   к домам"
		bottom.text = "Камень и бетон крошатся. У стали остаются местные вмятины и пробоины."
	if drop_height>0:
		header.text = "FABRIC     /     ПАДЕНИЕ С %.0f М          %s          В движении  %d" % [drop_height,mode,active]
		info.text = "Удары между обломками     %d   /   %d   /   %d       ·       %s" % [
			models[0].clashes.pairs,models[1].clashes.pairs,models[2].clashes.pairs,message if message!="" else "ЛКМ   повторное попадание"]
		helper.text = "1 / 2   сброс с 5 / 12 м      C   один материал      V   разные материалы      M   плиты      H   дома"
		bottom.text = "Выбрано для следующего сброса    %d м     ·     Слева от стрелки указан материал падающего блока" % (5 if power==0 else 12)
	if ground_mode:
		header.text = "FABRIC     /     %s     /     %.0f М           %s          В движении  %d" % [NAMES[dropped_on].to_upper(),drop_height,mode,active]
		info.text = "Удары о грунт с повреждением    %d   /   %d   /   %d       ·       %s" % [
			models[0].clashes.landings,models[1].clashes.landings,models[2].clashes.landings,message]
		helper.text = "T   сменить грунт      1 / 2   высота      G   сбросить      ЛКМ   выстрел      H   дома"
		bottom.text = "Следующий сброс    %s   ·   %d м      |      Выбранный грунт действует и для домов" % [NAMES[soil],5 if power==0 else 12]
	status = JSON.stringify({"deferred":budget.deferred,"overruns":budget.overrun_steps,"soil":SOILS[soil],"ground_mode":ground_mode,"drop_height":drop_height,"samples_mode":samples_mode,"samples":samples,"local_hits":local_hits,"shots":shots,"launched":launched,"flights":flights.size(),"stage":stage,"auto":auto,"active":active,
		"busy":_busy(),"floors":floors,"power":power,"top":top,"target":[target.x,target.y]})
