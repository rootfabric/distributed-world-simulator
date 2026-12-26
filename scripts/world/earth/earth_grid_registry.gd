extends RefCounted
## Read-only Earth projection. Never allocate inventory or change a physics owner.
const Station = preload("res://scripts/world/earth/earth_station.gd")
const Assembly = preload("res://scripts/construction/workshop/assembly.gd")
const Rig = preload("res://scripts/research/vehicles/earth_kart.gd")
const NAMES := {"panel":"Панель корпуса","beam":"Балка корпуса","core":"Рама","battery":"Аккумулятор","seat":"Сиденье","column":"Руль",
	"back":"Спинка","nose":"Капот","wheel":"Колёса","motor":"Двигатели","bumper":"Бамперы",
	"block":"Блок","chest":"Сундук","table":"Стол","sign":"Знак","post":"Стойка","tape":"Лента"}
const SLOTS := {"chest":"Багажник","left":"Слева","right":"Справа","front":"Капот"}
var records := {}
var fallback := Assembly.new()


func _grid(id: String, title: String, owner := "", revision := 0, pose := Transform3D.IDENTITY) -> Dictionary:
	return {"id":id,"title":title,"owner":owner,"revision":revision,"pose":pose,
		"boxes":[],"members":[],"box_members":[],"parts":{},"status":"","kg":-1.0}


func _part(row: Dictionary, id: String, label: String, boxes: Array, kg := -1.0,
		status := "", slot := "", owner := "") -> void:
	if boxes.is_empty():
		return
	var bounds: AABB = boxes[0]
	for box: AABB in boxes:
		bounds = bounds.merge(box)
		row.box_members.append(row.members.size())
		row.boxes.append(box)
	row.members.append({"id":id,"label":label,"bounds":bounds,"slot":slot,"kg":kg,
		"status":status,"owner":owner})
	row.parts[label] = row.parts.get(label,0)+1


func _publish(row: Dictionary) -> void:
	if row.boxes.is_empty():
		return
	var bounds: AABB = row.boxes[0]
	for box: AABB in row.boxes:
		bounds = bounds.merge(box)
	row.bounds = bounds
	records[row.id] = row


# The building surface list may contain thousands of faces. Resolve just the
# selected one instead of allocating a second copy of the complete building.
static func member(row: Dictionary, index: int) -> Dictionary:
	if not row.members.is_empty():
		return row.members[index]
	return {"id":str(index+1),"label":"Поверхность","bounds":row.boxes[index],
		"slot":"","kg":-1.0,"status":"","owner":""}


static func member_count(row: Dictionary) -> int:
	return row.members.size() if not row.members.is_empty() else row.boxes.size()


func _device(model, index: int, motion: Dictionary) -> String:
	if index == model.battery:
		if model.pack_failed:
			return "Неисправен"
		return "Заряд %.0f %%" % (100.0*motion.q/model.PACK_J)
	if model.motors.has(index):
		if model.failed_motors.has(index):
			return "Неисправен"
		return "Номинал %.1f кВт" % (model.parts[index].load/1000.0)
	if model.wheels.has(index):
		return "Шина цела" if model.layers.records[index].pressure > 0 else "Прокол"
	return ""


func vehicle(rig, pose: Transform3D, motion: Dictionary, driver := "", passenger := "") -> void:
	# Keep both picking and outlining in chassis space. A world-space AABB
	# would select empty space beside a diagonal vehicle.
	var row := _grid(rig.vehicle,"Багги",rig.grid_owner,rig.grid_revision,pose)
	row.rig = rig
	row["grid_name"] = rig.get("grid_name") if rig.get("grid_name") else ""
	row["enabled"] = rig.get("grid_enabled") != false
	row["driver"] = driver
	row["passenger"] = passenger
	row.motion = motion
	row.parked = driver.is_empty() and passenger.is_empty() and absf(motion.get("s",0)) <= .01 and absf(motion.get("side",0)) <= .01
	var model = rig.model
	row.kg = 0.0
	for i in model.parts.size():
		if model.owner[i] != 0 or rig.missing.has(Rig.Sockets.module_key(model.parts[i].key)):
			continue
		var p: Dictionary = model.parts[i]
		var kind: String = p.key.get_slice("_",0)
		var label: String = NAMES.get(kind,NAMES.get(p.style,kind))
		_part(row,p.key,label,[AABB(p.center-p.size*0.5,p.size)],p.kg,_device(model,i,motion))
		row.members.back()["device"] = kind in ["battery","motor","wheel","seat","column"]
		if kind == "column":
			row.members.back().status = "Рулевое управление" if row.enabled else "Отключено"
		if kind == "seat":
			row.members.back().status = "Свободно" if driver == "" else "Водитель "+driver
		row.kg += p.kg
	for slot in rig.mounts:
		var mount: Dictionary = rig.mounts[slot]
		var shape := AABB(mount.at-mount.size*0.5,mount.size)
		var label: String = "Пассажирское кресло" if mount.kind == "seat" else NAMES.get(mount.kind,mount.kind)
		_part(row,mount.id,label,[shape],mount.kg,
			SLOTS.get(slot,slot),slot,mount.owner)
		row.kg += mount.kg
		if mount.kind == "seat":
			row.members.back()["device"] = true
			row.members.back().status = "Свободно" if passenger == "" else "Пассажир "+passenger
		if mount.kind == "chest":
			row.members.back().container_id = mount.container_id
			records.erase(mount.id)
	row.status = ("Привод доступен" if rig.usable() else "Движение недоступно") if row.enabled else "Питание отключено"
	if rig.missing.has("battery"):
		row.status = "Аккумулятор снят"
	elif model.owner[model.battery] == 0:
		if motion.q <= 0.01:
			row.status = "Батарея разряжена"
		row.status += "   •   Заряд %.0f %%" % (100.0*motion.q/model.PACK_J)
	_publish(row)


func station(source, containers: Array) -> void:
	var row := _grid("earth/station","Станция")
	for key in source.fixtures:
		var fixture: Dictionary = source.fixtures[key]
		if not fixture.node.visible:
			continue
		var boxes := []
		for box in fixture.boxes:
			boxes.append(Station.Movement.solid_box(box))
		_part(row,key,NAMES.get(key.get_slice("/",0),key),boxes)
	_publish(row)
	for box in containers:
		if not box.container_id.begins_with(Station.PREFIX):
			continue
		var index := int(box.container_id.get_file())-1
		if index < 0 or index >= Station.CHESTS.size():
			continue
		var size := Station.chest_size(index)
		var shape := AABB(Station.chest_position(index)-size*0.5,size)
		var chest := _grid(box.owner_item_id,"Сундук",box.get("owner",""))
		chest["grid_name"] = box.get("grid_name","")
		chest.revision = box.get("grid_revision",0)
		chest.status = "Вместимость %d ячеек" % box.get("capacity",Station.capacity_for(box.container_id))
		_part(chest,box.owner_item_id,"Контейнер",[shape])
		chest.members.back().container_id = box.container_id
		_publish(chest)


func construction(model, id: int) -> void:
	if id < 0:
		var site: Dictionary = model.surfaces.sites[id]
		var building := _grid("earth/site/%d" % -id,site.title)
		building.boxes = site.boxes + site.tilted
		building.parts["Поверхности"] = building.boxes.size()
		_publish(building)
	elif id > 0:
		var info: Dictionary = model.grid_info(id)
		if info.is_empty():
			return
		var row := _grid(info.id,"Мастерская",info.owner,info.revision)
		row["grid_name"] = info.get("grid_name","")
		row["enabled"] = info.get("enabled",true)
		row["workshop_id"] = id
		for uid in info.members:
			var part: Dictionary = model.get_part(uid)
			var label: String = Assembly.Parts.LABELS.get(part.k,"Секция" if part.k=="section" else part.k)
			_part(row,str(uid),label,model.shapes[uid],-1.0,"Повреждения" if part.get("damage",{}) else "")
			if part.k in ["switch","lamp"]:
				row.members.back()["device"] = true
				if not row.members.back().status:
					row.members.back().status = "Включено" if row.enabled else "Отключено"
		_publish(row)


func nearest(eye: Vector3, end: Vector3, feet: Vector3) -> Dictionary:
	var result := {}
	for row in records.values():
		var inv: Transform3D = row.pose.affine_inverse()
		var origin := inv*eye
		var limit := inv*end
		if row.bounds.intersects_segment(origin,limit) == null:
			continue
		for i in row.boxes.size():
			var hit = row.boxes[i].intersects_segment(origin,limit)
			if hit == null or origin.distance_squared_to(hit) >= origin.distance_squared_to(limit):
				continue
			limit = hit
			end = row.pose*hit
			result = {}
			if feet.distance_to(end) <= Assembly.REACH:
				result = row.duplicate()
				result.aim = i if row.box_members.is_empty() else row.box_members[i]
				result.hit = hit
				result.feet = feet
				if row.has("rig"):
					var box: AABB = row.boxes[i]
					var relative: Vector3 = (hit-box.get_center())/box.size
					var axis := relative.abs().max_axis_index()
					result.face = (axis+1)*signi(roundi(relative[axis]*2))
	return result


func seated(app, feet: Vector3) -> Dictionary:
	records.clear()
	var fleet = app._kart_view
	if fleet == null or not fleet.mine:
		return {}
	var view = fleet.selected() if "views" in fleet else fleet
	var inv: Transform3D = app._range.global_transform.affine_inverse()
	vehicle(view.rig,inv*view.global_transform*Rig.pose(view.shown),view.shown,view.driver,view.passenger if "passenger" in view else "")
	var target: Dictionary = records.get(view.rig.vehicle,{})
	if target:
		target.feet = feet
		target["seated"] = true
		if "riding" in view and view.riding:
			for mount in view.rig.mounts.values():
				if mount.kind == "seat":
					target["passenger_part"] = mount.id
					break
	return target


func inspect(app, camera: Camera3D, feet: Vector3, fitting := {}) -> Dictionary:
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
				vehicle(view.rig,inv*view.global_transform*Rig.pose(view.shown),view.shown,view.driver,view.passenger if "passenger" in view else "")
				# Let the crosshair hit the empty socket even if the ray
				# would pass through the gap left by the removed wheel.
				if fitting.get("kind") == "module" and view.rig.missing.has(fitting.key) and fitting.id == Rig.Sockets.module_id(view.rig.vehicle,fitting.key):
					var row: Dictionary = records[view.rig.vehicle]
					for part in view.rig.model.parts:
						if Rig.Sockets.module_key(part.key) == fitting.key:
							_part(row,part.key,"Крепление",[AABB(part.center-part.size*.5,part.size)],0.0)
					_publish(row)
	var end: Vector3 = hit.at-tr.basis.z*0.001 if hit.id != 0 else tr.origin-tr.basis.z*reach
	return nearest(tr.origin,end,feet)
