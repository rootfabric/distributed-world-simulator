extends Node3D
## C5. Владелец экземпляров между потерей корпуса и подбором.
const Model = preload("cargo_model.gd")
const Geo = preload("lamp_body.gd")
const BATCH := 3
const BUNDLES := 12
const PIECES := 6
const LIMIT := 25 + 3*BUNDLES + PIECES # Весь запас крупных вещей стенда и три вида мелочи.
const LAYER := 2
const RAIL := Vector2(2.35,1.48)
signal changed

var pending := []
var drops := {}
var debris := []
var total := 0
var released := 0
var taken := 0
var kg := 0.0
var tick := 0
var serial := 0
var blocked := 0
var settled := false
var peak_batch := 0
var active := 0
var bag: Array
var origin := Vector3.ZERO
var stable := {}
var templates := {}
var query := PhysicsShapeQueryParameters3D.new()
var probe := BoxShape3D.new()


func start(crate, inventory: Array) -> void:
	bag = inventory
	var model: Model = crate.model
	total = model.data.units
	kg = model.data.kg-Model.TARE
	var frame: Transform3D = crate.body.transform
	origin = frame.origin
	# Сначала забираем группы целиком. Ни у одного ID не остаётся второго владельца.
	var groups := model.items
	model.items = Model.inventory([0,0,0,0,0,0,0],0)
	model.data = model.compile_load(model.counts(),model.size_index)
	model.revisions += 1
	for k in Model.NAMES.size():
		var ids: PackedInt32Array = groups[k]
		if ids.is_empty():
			continue
		var count := 1 if k < Model.BULK else ceili(float(ids.size())/BUNDLES)
		for offset in range(0,ids.size(),count):
			pending.append([k,ids.slice(offset,offset+count)])
	var lid_angle: float = crate.lid.rotation.x
	crate.display(false)
	crate.remove_child(crate.body)
	crate.body.free()
	query.shape = probe
	query.collision_mask = LAYER
	_rails()
	_shatter(frame,model.data.extent,lid_angle)
	active = PIECES
	set_physics_process(true)


func _rails() -> void:
	# Глобальная гравитация симулятора равна нулю. Поле только для осколков.
	var field := Area3D.new()
	field.collision_layer = 0
	field.collision_mask = LAYER
	field.gravity_space_override = Area3D.SPACE_OVERRIDE_REPLACE
	field.gravity = 9.81
	var domain := CollisionShape3D.new()
	domain.shape = BoxShape3D.new()
	domain.shape.size = Vector3(8,12,8)
	field.add_child(domain)
	add_child(field)
	var edges := StaticBody3D.new()
	edges.collision_layer = LAYER
	add_child(edges)
	for signum in [-1,1]:
		for axis in [0,2]:
			var p := Vector3(0,3,0)
			p[axis] = signum*((RAIL.x if axis==0 else RAIL.y)+0.05)
			var size := Vector3(0.10,6,3.2) if axis==0 else Vector3(5,6,0.10)
			var col := CollisionShape3D.new()
			col.shape = BoxShape3D.new()
			col.shape.size = size
			col.position = p
			edges.add_child(col)
			p.y = 0.02
			size.y = 0.04
			Geo.block(edges,p,size,"547686")


func _body(frame: Transform3D, size: Vector3, mass_kg: float, velocity: Vector3, spin: Vector3) -> RigidBody3D:
	var body := RigidBody3D.new()
	body.transform = frame
	body.mass = mass_kg
	body.linear_velocity = velocity
	body.angular_velocity = spin
	body.angular_damp = 2.1
	body.linear_damp = 0.55
	body.max_contacts_reported = 8
	body.collision_layer = LAYER
	body.collision_mask = LAYER | 1
	var col := CollisionShape3D.new()
	col.shape = BoxShape3D.new()
	col.shape.size = size
	body.add_child(col)
	stable[body] = [frame,0]
	add_child(body)
	return body


func _park(body: RigidBody3D) -> int:
	if body.freeze:
		return 0
	var state: Array = stable[body]
	var anchor: Transform3D = state[0]
	var pose := body.transform
	if tick>=120:
		body.linear_damp = 18.0
		body.angular_damp = 38.0
	var drift := anchor.origin.distance_to(pose.origin)
	var rotation := anchor.basis.get_rotation_quaternion().angle_to(body.quaternion)
	var size: Vector3 = body.get_child(0).shape.size
	var y_axis := Vector3(pose.basis.x.y,pose.basis.y.y,pose.basis.z.y)
	var support := y_axis.abs().dot(size)*0.5
	var on_floor := pose.origin.y<=support+0.002
	if on_floor and tick>=150 and size.length()<0.14:
		# Дрожь ориентации мелочи на месте не должна держать весь ящик активным.
		rotation = 0.0
	if drift>(0.036 if tick>=150 else 0.024) or rotation>(0.36 if tick>=150 else 0.22):
		stable[body] = [pose,0]
		return 1
	state[1] += 6
	if state[1]<30 or (not on_floor and body.get_contact_count()==0 and not body.sleeping):
		return 1
	# Godot допускает заглубление на контакте. Убираем его при фиксации.
	pose.origin.y = maxf(pose.origin.y,support)
	body.freeze = true
	body.linear_velocity = Vector3.ZERO
	body.angular_velocity = Vector3.ZERO
	body.transform = pose
	return 0


func _shatter(frame: Transform3D, extent: Vector3, lid_angle: float) -> void:
	for axis in 3:
		for side in [-1,1]:
			var size := extent
			size[axis] = 0.032
			var local := Transform3D.IDENTITY
			local.origin[axis] = side*(extent[axis]+size[axis])*0.5
			if axis==1 and side==1 and lid_angle!=0:
				local.basis = Basis(Vector3.RIGHT,lid_angle)
				local.origin = Vector3(0,extent.y,-extent.z)*0.5+local.basis*Vector3(0,0.016,extent.z*0.5)
			var pose := frame*local
			pose.origin.y += 0.04
			var velocity: Vector3 = frame.basis[axis]*side*2.3 + Vector3.UP*1.6
			if axis==1:
				velocity = Vector3(1.65*side,2.9 if side==1 else 0.5,-1.6*side)
			var spin: Vector3 = Vector3(3.1,2.2,-4.7)*side
			var body := _body(pose,size,Model.TARE/PIECES,velocity,spin)
			debris.append(body)
			Geo.block(body,Vector3.ZERO,size,"b87348" if side==1 else "9f5b35")
			var across := (axis+1)%3
			for edge in [-1,1]:
				var rib := size*1.012
				rib[across] = 0.049
				rib[axis] += 0.003
				var at := Vector3.ZERO
				at[across] = edge*(size[across]*0.5-0.06)
				Geo.block(body,at,rib,"2b404c" if axis!=1 else "58dcb6")


func _visual(kind: int,size: Vector3) -> Node3D:
	var key := str(kind)+str(size)
	if templates.has(key) and is_instance_valid(templates[key]):
		return templates[key].duplicate()
	var visual := Node3D.new()
	templates[key] = visual
	if kind==3:
		Geo.block(visual,Vector3(-0.02,0,0),Vector3(0.26,0.034,0.035),"da8d50")
		Geo.block(visual,Vector3(0.12,0,0),Vector3(0.06,0.10,0.05),"c9deec")
	elif kind==6:
		for side in [-1,1]:
			Geo.block(visual,Vector3(0,0,side*size.z*0.24),Vector3(size.x,size.y*0.86,size.z*0.42),"e5c076")
		Geo.block(visual,Vector3.ZERO,Vector3(size.x*0.32,size.y,size.z),"8f5930")
	else:
		Geo.block(visual,Vector3.ZERO,size,Model.COLORS[kind])
		if kind in [1,2,5]:
			Geo.block(visual,Vector3.ZERO,Vector3(size.x*0.26,size.y*1.04,size.z*1.04),"253649")
	return visual


func _release() -> bool:
	var entry: Array = pending.front()
	var k: int = entry[0]
	var n: int = entry[1].size()
	var size := Vector3(Model.DIM[k])*0.01
	if n>1:
		size *= pow(float(n),1.0/3.0)
	# Автопоиск свободного места в зоне выброса. Ранее созданные тела
	# учитываются запросом к миру. Крупные предметы выпускаем по одному.
	var angle := (serial+blocked)*2.39996323
	var dir := Vector3(cos(angle),0,sin(angle))
	var p := origin + dir*(0.22 if blocked==0 else 0.65)
	p.y = maxf(p.y,0.34)+0.08
	probe.size = size + Vector3.ONE*0.012
	for level in 6:
		query.transform = Transform3D(Basis.IDENTITY,p)
		if get_world_3d().direct_space_state.intersect_shape(query,1).is_empty():
			var speed := 1.25+0.22*((serial*5)%9)
			var velocity: Vector3 = dir*speed+Vector3.UP*(1.2+0.27*(serial%5))
			var body := _body(query.transform,size,Model.KG[k]*n,velocity,Vector3(dir.z,0.8,-dir.x)*4.3)
			body.add_child(_visual(k,size))
			drops[body] = pending.pop_front()
			released += n
			serial += 1
			blocked = 0
			return true
		p.y += 0.15
	blocked += 1
	return false


func _physics_process(_delta: float) -> void:
	tick += 1
	var made := 0
	if tick>=6:
		for slot in BATCH:
			if pending.is_empty():
				break
			var large: bool = pending.front()[0] < Model.BULK
			if not _release():
				break
			made += 1
			if large:
				break
	peak_batch = maxi(peak_batch,made)
	if tick%6 != 0 and not (made and pending.is_empty()):
		return
	active = 0
	for body in debris:
		active += _park(body)
	for body in drops:
		active += _park(body)
	settled = active==0 and pending.is_empty()
	if settled:
		set_physics_process(false)
	changed.emit()


func pickup(body: RigidBody3D, all := false) -> bool:
	if not pending.is_empty() or not drops.has(body):
		return false
	var entry: Array = drops[body]
	bag[entry[0]].append_array(entry[1])
	taken += entry[1].size()
	drops.erase(body)
	stable.erase(body)
	# Подобранная вещь могла служить опорой для соседней.
	for other in (debris if all else stable.keys()):
		if other.freeze and other.position.distance_to(body.position)<1.15:
			other.freeze = false
			other.sleeping = false
			stable[other] = [other.transform,0]
			active += 1
			settled = false
			set_physics_process(true)
	if not body.freeze:
		active = maxi(0,active-1)
	body.free()
	return true


func gather() -> void:
	for body in drops.keys():
		pickup(body,true)
	changed.emit()
