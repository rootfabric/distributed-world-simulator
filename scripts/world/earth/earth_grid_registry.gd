extends RefCounted
## Read-only Earth projection. Never allocate inventory or change a physics owner.
const Station = preload("res://scripts/world/earth/earth_station.gd")
const Assembly = preload("res://scripts/construction/workshop/assembly.gd")
const Rig = preload("res://scripts/research/vehicles/earth_kart.gd")
const NAMES := {"core":"Рама","battery":"Аккумулятор","seat":"Сиденье","column":"Руль",
	"back":"Спинка","nose":"Капот","wheel":"Колёса","motor":"Двигатели","bumper":"Бамперы",
	"cube":"Блок","lamp":"Лампа","table":"Верстак","board":"Стенд","section":"Секция"}
var records := {}
var fallback := Assembly.new()


func _add(id: String, title: String, boxes: Array, parts: Dictionary, status := "", kg := -1.0) -> void:
	if boxes.is_empty():
		return
	var bounds: AABB = boxes[0]
	for box: AABB in boxes:
		bounds = bounds.merge(box)
	records[id] = {"id":id,"title":title,"bounds":bounds,"boxes":boxes,"parts":parts,"status":status,"kg":kg}


func vehicle(rig, pose: Transform3D, motion: Dictionary) -> void:
	var boxes := []
	var parts := {}
	var kg := 0.0
	var model = rig.model
	for i in model.parts.size():
		if model.owner[i] != 0:
			continue
		var p: Dictionary = model.parts[i]
		var kind: String = p.key.get_slice("_",0)
		var label: String = NAMES.get(kind,NAMES.get(p.style,kind))
		parts[label] = parts.get(label,0)+1
		kg += p.kg
		boxes.append(pose*AABB(p.center-p.size*0.5,p.size))
	var state := "Привод доступен" if rig.usable() else "Движение недоступно"
	if model.owner[model.battery] == 0:
		if motion.q <= 0.01:
			state = "Батарея разряжена"
		state += "   •   Заряд %.0f %%" % (100.0*motion.q/model.PACK_J)
	_add(rig.vehicle,"Багги",boxes,parts,state,kg)


func station(source, containers: Array) -> void:
	var boxes := []
	var count := 0
	for fixture in source.fixtures.values():
		if fixture.node.visible:
			count += 1
			for box in fixture.boxes:
				boxes.append(Station.Movement.solid_box(box))
	_add("earth/station","Станция",boxes,{"Элементы":count})
	for box in containers:
		if not box.container_id.begins_with(Station.PREFIX):
			continue
		var index := int(box.container_id.get_file())-1
		if index < 0 or index >= Station.CHESTS.size():
			continue
		var shape := AABB(Station.chest_position(index)-Station.SIZE*0.5,Station.SIZE)
		_add(box.owner_item_id,"Сундук",[shape],{"Контейнер":1},"Вместимость %d ячеек" % Station.CAPACITY)


func construction(model, id: int) -> void:
	if id < 0:
		var site: Dictionary = model.surfaces.sites[id]
		var faces: Array = site.boxes + site.tilted
		_add("earth/site/%d" % -id,site.title,faces,{"Поверхности":faces.size()})
	elif id > 0:
		var ids: Array = model.connected_ids(id)
		var boxes := []
		var parts := {}
		for member in ids:
			boxes.append_array(model.shapes[member])
			var kind: String = model.get_part(member).k
			var label: String = NAMES.get(kind,kind)
			parts[label] = parts.get(label,0)+1
		if ids:
			_add("earth/workshop/%d" % ids.min(),"Мастерская",boxes,parts,"Ревизия %d" % model.revision)


func nearest(eye: Vector3, end: Vector3, feet: Vector3) -> Dictionary:
	var result := {}
	for row in records.values():
		if row.bounds.intersects_segment(eye,end) == null:
			continue
		for box: AABB in row.boxes:
			var hit = box.intersects_segment(eye,end)
			if hit != null and eye.distance_squared_to(hit) < eye.distance_squared_to(end):
				end = hit
				result = row if feet.distance_to(hit) <= Assembly.REACH else {}
	return result


func inspect(app, camera: Camera3D, feet: Vector3) -> Dictionary:
	records.clear()
	var inv: Transform3D = app._range.global_transform.affine_inverse()
	var tr := inv*camera.global_transform
	var model = app._workshop.model if app._workshop != null else fallback
	if model == fallback:
		fallback.surfaces.bind(app._buildings,true)
	var reach := Assembly.REACH+tr.origin.distance_to(feet)
	var hit: Dictionary = model.ray(tr.origin,-tr.basis.z,reach)
	construction(model,hit.id)
	station(app._range.station,app._grid_chests)
	var fleet = app._kart_view
	if fleet != null:
		for view in (fleet.views if "views" in fleet else [fleet]):
			if view.serial > 0:
				vehicle(view.rig,inv*view.global_transform*Rig.pose(view.shown),view.shown)
	var end: Vector3 = hit.at-tr.basis.z*0.001 if hit.id != 0 else tr.origin-tr.basis.z*reach
	return nearest(tr.origin,end,feet)
