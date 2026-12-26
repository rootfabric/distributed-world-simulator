extends "res://scripts/runtime/networked_gameplay/m4/earth_chests.gd"

const Sockets = preload("res://scripts/research/vehicles/earth_sockets.gd")
const GRID_REACH_M := 4.0
const GridSight = preload("res://scripts/world/earth/earth_grip_support.gd")


# _add_to_inventory re-enters ensure_player before appending membership.
var _issuing_kit := {}


# Issue the kit once, including on first join from a pre-kit Earth save.
# Transferring, mounting or losing an item must not reissue it on reconnect.
func ensure_player(logical_player_id: String) -> void:
	super.ensure_player(logical_player_id)
	var actor := logical_player_id.strip_edges().to_lower()
	if not _earth_pack() or not _inventories.has(actor):
		return
	if _issuing_kit.has(actor):
		return
	_issuing_kit[actor] = true
	_issue_kit(actor,"grid_kit_issued",[Sockets.WRENCH,Sockets.SEAT])
	_issue_kit(actor,"hull_kit_issued",[Sockets.PANEL,Sockets.BEAM])
	_issuing_kit.erase(actor)


func _issue_kit(actor: String, flag: String, definitions: Array) -> void:
	if _inventories[actor].get(flag,false):
		return
	_note_r31bp1_state_change()
	_inventories[actor][flag] = true
	for definition in definitions:
		var id := "item/player/%s/%s" % [actor,definition.get_file()]
		if _items.has(id):
			continue
		var slot := _first_free_inventory_slot(actor)
		if slot < 0:
			_inventories[actor].erase(flag)
			return
		_items[id] = {"item_id":id,"definition_id":definition,"quantity":1,"mounted":false,
			"location":{"kind":"INVENTORY","player_id":actor,"slot_index":slot}}
		_add_to_inventory(actor,id)


func _car_for(vehicle: String):
	for car in Station.Movement.earth_vehicles:
		if "host" in car and car.rig.vehicle == vehicle and (car.regions == null or car.regions.owns_car(car)):
			return car
	return null


# Compare in chassis coordinates to avoid granting access in the empty
# corners of a rotated world AABB. The terminal never supplies a contact.
func _visible_part(at: Transform3D, feet: Vector3, eye: Vector3, center: Vector3, size: Vector3) -> bool:
	var half := size*.5
	var nearest := feet.clamp(center-half,center+half)
	if feet.distance_squared_to(nearest) > GRID_REACH_M*GRID_REACH_M:
		return false
	var face := eye.clamp(center-half,center+half)
	return GridSight.clear_segment(at*eye,at*face)


func _grid_contact(rig, at: Transform3D, feet: Vector3, eye: Vector3) -> bool:
	var local_feet := at.inverse()*feet
	var local_eye := at.inverse()*eye
	for index in rig.model.parts.size():
		if not rig.part_installed(rig.model.parts[index].key):
			continue
		var part: Dictionary = rig.model.parts[index]
		if _visible_part(at,local_feet,local_eye,part.center,part.size):
			return true
	# Read authoritative M4 rows even before the next physics projection.
	var root: String = "grid/"+rig.vehicle
	for mid: String in _mounts:
		if mid.get_base_dir() != root:
			continue
		var part := _shape(_mounts[mid])
		if _visible_part(at,local_feet,local_eye,part.at,part.size):
			return true
	return false


func _grid_access(actor: String, vehicle: String, shape: Dictionary, context: Dictionary, command: String) -> String:
	var settings := command == "grid.settings"
	if (shape.is_empty() and not settings) or not _validate_authority_context(context).success:
		return "GRID_INVALID_TARGET"
	var car = _car_for(vehicle)
	if car == null:
		return "GRID_NOT_LOCAL"
	var rig = car.rig
	var owner: String = _mounts.get("grid/"+vehicle,{}).get("owner","")
	if owner != "" and owner != actor:
		return "GRID_ACCESS_DENIED"
	# A seated owner may cut the power while moving. The server owns the seat.
	if settings and car.driver == actor:
		return ""
	if car.driver != "" or car.passenger != "" or absf(rig.state.s) > .01 or absf(rig.state.side) > .01:
		return "GRID_PARK_REQUIRED"
	var at: Transform3D = rig.pose(rig.state)
	var feet := _context_vector(context,"player_position")
	var eye := _context_vector(context,"interaction_origin")
	if settings or command in ["container.open","inventory.move_slot","item.drop"]:
		return "" if _grid_contact(rig,at,feet,eye) else "GRID_OUT_OF_REACH"
	var center: Vector3 = at * Vector3(shape.at)
	if feet.distance_to(center) > GRID_REACH_M or not GridSight.clear_segment(eye,center):
		return "GRID_OUT_OF_REACH"
	if command != "item.mount":
		return ""
	var size: Vector3 = shape.size
	var box := at * AABB(Vector3(shape.at)-size*.5,size)
	for obstacle in Station.Movement.nearby_solids(box):
		if box.intersects(Station.Movement.solid_box(obstacle)):
			return "GRID_OBSTRUCTED"
	var soil = Station.Movement.earth_floor
	for group in [soil.item_obstacles,soil.timber_obstacles]:
		for obstacle in group:
			if box.intersects(Station.Movement.solid_box(obstacle)):
				return "GRID_OBSTRUCTED"
	for other in Station.Movement.earth_vehicles:
		if other != car:
			var obstacles: Array[AABB] = []
			other.append_walking_boxes(box,obstacles,"")
			if not obstacles.is_empty():
				return "GRID_OBSTRUCTED"
	if car.host != null:
		for who in car.host._peer_to_player.values():
			var pos: Dictionary = car.host._service.get_player(who).get("position",{})
			if pos and box.intersects(AABB(Vector3(pos.x-.25,pos.y,pos.z-.25),Vector3(.5,1.78,.5))):
				return "GRID_OBSTRUCTED"
	return ""


func _mounted_chest(cid: String) -> bool:
	var id = _containers.get(cid,{}).get("owner_item_id","")
	var location: Dictionary = _items.get(id,{}).get("location",{})
	return location.get("kind") == "MOUNT" and str(location.get("mount_id","")).begins_with(Sockets.PREFIX)


func _shape(row: Dictionary) -> Dictionary:
	var slot = row.get("socket_id","")
	if Sockets.SLOTS.has(slot):
		return {"at":Sockets.SLOTS[slot][0],"size":Sockets.SLOTS[slot][1]}
	if row.is_empty():
		return {}
	return {"at":Sockets.metres(row.at_mm),"size":Sockets.metres(row.size_mm)}


func _cargo_g(box: Dictionary, items: Dictionary, containers: Dictionary) -> int:
	# Portable crates retain their own slots inside a mounted chest.
	var pending: Array = box.slots.duplicate()
	var seen := {}
	var kg := 0.0
	while not pending.is_empty():
		var id: String = pending.pop_back()
		if seen.has(id) or not items.has(id):
			return -1
		seen[id] = true
		kg += Sockets.cargo_kg(items[id])
		if containers.has(CARGO + id):
			pending.append_array(containers[CARGO + id].slots)
	return roundi(kg*1000.0)


# Settings share the grid header and its revision with all placement commands.
# They never create an inventory item or a physical socket.
func _advance_grid(root: String, actor: String, revision: int) -> Dictionary:
	var header: Dictionary = _mounts.get(root,{"mount_id":root,"item_id":"","owner":actor})
	header["revision"] = revision+1
	_mounts[root] = header
	return header


func _vehicle_settings(actor: String, vehicle: String, revision: int, data: Dictionary, ctx: Dictionary) -> Dictionary:
	if data.size() != 3 or (data.has("grid_name") == data.has("grid_enabled")):
		return _failure("GRID_INVALID_SETTINGS")
	var error := _grid_access(actor,vehicle,{},ctx,"grid.settings")
	if error != "":
		return _failure(error)
	var field := "grid_name" if data.has("grid_name") else "grid_enabled"
	var value = data[field]
	if field == "grid_name":
		if not _valid_grid_name(value):
			return _failure("GRID_INVALID_NAME")
		value = value.strip_edges()
	elif not value is bool:
		return _failure("GRID_INVALID_SETTINGS")
	var header := _advance_grid("grid/"+vehicle,actor,revision)
	header[field] = value
	return _success({"vehicle":vehicle,"grid_revision":revision+1,field:value})


func _mount_kind(definition: String) -> String:
	match definition:
		Sockets.MATERIAL: return "block"
		Station.DEFINITION: return "chest"
		Sockets.SEAT: return "seat"
		Sockets.PANEL: return "panel"
		Sockets.BEAM: return "beam"
	return ""


func _valid_charge(value) -> bool:
	return typeof(value) in [TYPE_INT,TYPE_FLOAT] and value >= 0 and value <= preload("res://scripts/research/fabric_planet/ev_model.gd").PACK_J


func _stock_edit(actor: String, vehicle: String, slot: String, revision: int, command: String, data: Dictionary, ctx: Dictionary) -> Dictionary:
	var key := slot.trim_prefix("stock_")
	var root := "grid/"+vehicle
	var install := command == "item.mount"
	var missing: Dictionary = _mounts.get(root,{}).get("missing",{}).duplicate()
	if key.is_empty() or Sockets.module_key(key) != key or install != missing.has(key):
		return _failure("GRID_INVALID_TARGET")
	var car = _car_for(vehicle)
	if car == null:
		return _failure("GRID_NOT_LOCAL")
	var rig = car.rig
	if not rig.model.ids.has(key):
		return _failure("GRID_INVALID_TARGET")
	if not install and key == "seat" and car.driver != "":
		return _failure("GRID_SEAT_OCCUPIED")
	# The seat and its backrest form a single module. Check both volumes.
	for part in rig.model.parts:
		if Sockets.module_key(part.key) != key:
			continue
		if rig.model.owner[rig.model.ids[part.key]] != 0 or (not install and not rig.part_installed(part.key)):
			return _failure("GRID_INVALID_TARGET")
		var error := _grid_access(actor,vehicle,{"at":part.center,"size":part.size},ctx,command)
		if error:
			return _failure(error)
		if install:
			var body := AABB(part.center-part.size*.5,part.size).grow(-.000501)
			for mid: String in _mounts:
				if mid.get_base_dir() != root:
					continue
				var other := _shape(_mounts[mid])
				if body.intersects(AABB(other.at-other.size*.5,other.size)):
					return _failure("GRID_OBSTRUCTED")
	var id := Sockets.module_id(vehicle,key)
	var definition := Sockets.module_definition(key)
	var item: Dictionary = _items.get(id,{})
	var selected := _selected_id(actor)
	if install:
		if data.get("item_id") != id or selected != id or not _owned_item(actor,id).success or item.location.kind != "INVENTORY":
			return _failure("GRID_SELECT_PART")
		if item.definition_id != definition or item.quantity != 1 or (key == "battery" and not _valid_charge(item.get("charge_j"))):
			return _failure("GRID_MATERIAL_REQUIRED")
		_remove_from_source(id,item.location)
		_items.erase(id)
		missing.erase(key)
	else:
		if _items.get(selected,{}).get("definition_id") != Sockets.WRENCH or not _owned_item(actor,selected).success:
			return _failure("GRID_WRENCH_REQUIRED")
		if _items.has(id):
			return _failure("GRID_ID_CONFLICT")
		for mid: String in _mounts:
			if mid.get_base_dir() == root and Sockets.module_key(_mounts[mid].get("support","")) == key:
				return _failure("GRID_SUPPORT_IN_USE")
		var index := _first_free_inventory_slot(actor)
		if index < 0:
			return _failure("CONTAINER_FULL")
		item = {"item_id":id,"definition_id":definition,"quantity":1,"mounted":false,
			"location":{"kind":"INVENTORY","player_id":actor,"slot_index":index}}
		if key == "battery":
			item["charge_j"] = rig.state.q
		_items[id] = item
		_add_to_inventory(actor,id)
		missing[key] = true
	var header := _advance_grid(root,actor,revision)
	header["missing"] = missing
	if key == "battery":
		if install:
			header["battery_charge_j"] = item.charge_j
		else:
			header.erase("battery_charge_j")
	return _success({"vehicle":vehicle,"slot":slot,"grid_revision":revision+1})


func _grid_edit(actor: String, command: String, data: Dictionary, ctx: Dictionary) -> Dictionary:
	var mid := str(data.get("mount_id",""))
	var root := mid.get_base_dir()
	var vehicle := root.trim_prefix("grid/")
	var slot := mid.get_file()
	if mid != "grid/"+vehicle+"/"+slot or vehicle not in ["earth/buggy/1","earth/buggy/2"]:
		return _failure("GRID_INVALID_TARGET")
	var revision := int(_mounts.get(root,{}).get("revision",0))
	if data.get("grid_revision") != revision:
		return _failure("GRID_STALE")
	if slot == "settings":
		if command != "item.mount":
			return _failure("GRID_INVALID_SETTINGS")
		return _vehicle_settings(actor,vehicle,revision,data,ctx)
	if slot.begins_with("stock_"):
		return _stock_edit(actor,vehicle,slot,revision,command,data,ctx)
	var install := command == "item.mount"
	var row: Dictionary = _mounts.get(mid,{})
	var id := str(data.get("item_id","") if install else row.get("item_id",""))
	var item: Dictionary = _items.get(id,{})
	var shape := _shape(row)
	if install:
		if slot != "p"+str(revision+1) or not row.is_empty():
			return _failure("GRID_INVALID_TARGET")
		if id == "" or id != _selected_id(actor) or not _owned_item(actor,id).success or item.location.kind != "INVENTORY":
			return _failure("GRID_SELECT_PART")
		var kind := _mount_kind(item.definition_id)
		if kind.is_empty() or (kind == "seat" and item.quantity != 1):
			return _failure("GRID_MATERIAL_REQUIRED")
		var car = _car_for(vehicle)
		if car == null:
			return _failure("GRID_NOT_LOCAL")
		var mounts := {}
		for key: String in _mounts:
			if key.get_base_dir() == root:
				if kind == "seat" and _mounts[key].get("kind") == "seat":
					return _failure("GRID_SEAT_EXISTS")
				mounts[key.get_file()] = _shape(_mounts[key])
		shape = Sockets.placement({"model":car.rig.model,"mounts":mounts,"missing":_mounts.get(root,{}).get("missing",{})},kind,data)
		if shape.is_empty():
			return _failure("GRID_INVALID_TARGET")
		row = {"mount_id":mid,"socket_id":slot,"kind":kind,"support":data.support,
			"face":int(data.face),"turn":int(data.turn),"hit_mm":data.hit_mm.duplicate(),
			"at_mm":Sockets.mm(shape.at),"size_mm":Sockets.mm(shape.size)}
	elif item.is_empty():
		return _failure("MOUNT_EMPTY")
	elif item.definition_id == Sockets.SEAT:
		var car = _car_for(vehicle)
		if car != null and car.passenger != "":
			return _failure("GRID_SEAT_OCCUPIED")
	var error := _grid_access(actor,vehicle,shape,ctx,command)
	if error != "":
		return _failure(error)
	if not install:
		var tool := _selected_id(actor)
		if _items.get(tool,{}).get("definition_id") != Sockets.WRENCH or not _owned_item(actor,tool).success:
			return _failure("GRID_WRENCH_REQUIRED")
	if item.definition_id == Station.DEFINITION:
		var cid := ""
		for key in _containers:
			if _containers[key].get("owner_item_id") == id:
				cid = key
				break
		if cid == "" or item.quantity != 1 or item.get("grid_owner",actor) != actor:
			return _failure("GRID_ACCESS_DENIED")
		if cid in _open_containers.values():
			return _failure("GRID_CLOSE_CHEST")
		if install:
			row["container_id"] = cid
			row["cargo_g"] = _cargo_g(_containers[cid],_items,_containers)
	if install:
		if item.quantity > 1:
			id = Sockets.part_id(vehicle,slot)
			if _items.has(id):
				return _failure("GRID_ID_CONFLICT")
			item.quantity -= 1
			item = item.duplicate(true)
			item.item_id = id
			item.quantity = 1
			_items[id] = item
		else:
			_remove_from_source(id,item.location)
		item.location = {"kind":"MOUNT","mount_id":mid,"owner_player_id":actor}
		item.mounted = true
		row["item_id"] = id
		_mounts[mid] = row
	else:
		for key: String in _mounts:
			if key.get_base_dir() == root and _mounts[key].get("support") == slot:
				return _failure("GRID_SUPPORT_IN_USE")
		var index := _first_free_inventory_slot(actor)
		if index < 0:
			return _failure("CONTAINER_FULL")
		if item.definition_id == Station.DEFINITION:
			item["grid_owner"] = actor
		item.location = {"kind":"INVENTORY","player_id":actor,"slot_index":index}
		item.mounted = false
		_add_to_inventory(actor,id)
		_mounts.erase(mid)
	_advance_grid(root,actor,revision)
	return _success({"vehicle":vehicle,"slot":slot,"grid_revision":revision+1})


func _vehicle_storage(actor: String, command: String, payload: Dictionary, ctx: Dictionary) -> Dictionary:
	var cid := str(payload.get("container_id",""))
	if not _mounted_chest(cid):
		return _failure("CONTAINER_NOT_FOUND")
	var mid: String = _items[_containers[cid].owner_item_id].location.mount_id
	var root := mid.get_base_dir()
	var error := _grid_access(actor,root.trim_prefix("grid/"),_shape(_mounts[mid]),ctx,command)
	if error != "":
		return _failure(error)
	if command == "container.open":
		_open_containers[actor] = cid
		return _success({"container_id":cid,"spatially_validated":true})
	if command not in ["inventory.move_slot","item.drop"] or _open_containers.get(actor) != cid:
		return _failure("EXTERNAL_CONTAINER_NOT_OPEN")
	if (payload.get("source")=="external") == (payload.get("target")=="external"):
		return _failure("INVALID_SLOT")
	if command == "item.drop" and payload.get("source") != "external":
		return _failure("INVALID_SLOT")
	if command == "item.drop" and ctx.get("terrain_blocked",false):
		return _failure("ITEM_INTERACTION_OCCLUDED")
	var result := _chest_transfer(actor,command,cid,payload,ctx)
	if result.success:
		_mounts[mid]["cargo_g"] = _cargo_g(_containers[cid],_items,_containers)
		_mounts[root].revision += 1
	return result


func _valid_vehicle_mounts(snapshot: Dictionary) -> bool:
	var sockets := {}
	var items := {}
	var boxes := {}
	for row in snapshot.mounts:
		if str(row.mount_id).begins_with(Sockets.PREFIX):
			sockets[row.mount_id] = row
	for item in snapshot.items:
		var module := Sockets.module_part(item.definition_id)
		if module:
			if item.quantity != 1 or item.get("mounted",false) or (module == "battery" and not _valid_charge(item.get("charge_j"))):
				return false
			if item.item_id not in [Sockets.module_id("earth/buggy/1",module),Sockets.module_id("earth/buggy/2",module)]:
				return false
		items[item.item_id] = item
	for box in snapshot.containers:
		boxes[box.container_id] = box
	for index: String in ["1","2"]:
		var vehicle := "earth/buggy/"+index
		var root := "grid/"+vehicle
		var header: Dictionary = sockets.get(root,{})
		var missing = header.get("missing",{})
		if not missing is Dictionary:
			return false
		for key in missing:
			if not key is String or key == "" or Sockets.module_key(key) != key or not is_same(missing[key],true):
				return false
		for key: String in Sockets.Modules.NAMES:
			if items.has(Sockets.module_id(vehicle,key)) and not missing.has(key):
				return false
		if not sockets.has(root):
			continue
		var rev = header.get("revision")
		var owner = header.get("owner")
		if header.has("battery_charge_j") and (missing.has("battery") or not _valid_charge(header.battery_charge_j)):
			return false
		if not header.get("grid_enabled",true) is bool:
			return false
		if header.has("grid_name") and not _valid_grid_name(header.grid_name,true):
			return false
		if not owner is String or owner.is_empty() or not snapshot.inventories.has(owner) or header.item_id != "":
			return false
		if typeof(rev) not in [TYPE_FLOAT,TYPE_INT] or not is_finite(rev) or rev < 1 or rev != int(rev):
			return false
		sockets.erase(root)
		var order := []
		for key: String in sockets:
			if key.get_base_dir() == root:
				order.append(key.get_file())
		if order.size() > Sockets.MAX_MOUNTS:
			return false
		order.sort_custom(func(a,b): return _sequence(a) < _sequence(b))
		var mounts := {}
		var has_seat := false
		for slot: String in order:
			var mid := root+"/"+slot
			var row: Dictionary = sockets[mid]
			var id = row.item_id
			if row.get("socket_id") != slot or not items.has(id):
				return false
			var part: Dictionary = items[id]
			if part.location.get("owner_player_id") != owner or part.quantity != 1 or part.location.get("mount_id") != mid or part.get("mounted") != true:
				return false
			var legacy := Sockets.SLOTS.has(slot)
			var kind := _mount_kind(part.definition_id)
			var chest := kind == "chest"
			if kind.is_empty() or (kind == "seat" and (legacy or has_seat)):
				return false
			if kind == "seat":
				has_seat = true
			if legacy:
				if id != Sockets.part_id(vehicle,slot) or chest != (slot == "chest") or row.has("support"):
					return false
			else:
				var number := _sequence(slot)
				if number < 1 or number > rev or slot != "p"+str(number) or row.get("kind") != kind:
					return false
				if _reference_model == null:
					_reference_model = preload("res://scripts/research/vehicles/kart.gd").Chassis.new()
				var shape := Sockets.placement({"model":_reference_model,"mounts":mounts,"missing":missing},row.kind,row)
				if (shape.is_empty() or not Sockets.valid_mm(row.get("at_mm")) or not Sockets.valid_mm(row.get("size_mm"))
						or not shape.at.is_equal_approx(Sockets.metres(row.at_mm)) or not shape.size.is_equal_approx(Sockets.metres(row.size_mm))):
					return false
			if chest:
				var cid = Sockets.BOX+index if legacy else row.get("container_id")
				if boxes.get(cid,{}).get("owner_item_id") != id or row.get("cargo_g",0) != _cargo_g(boxes[cid],items,boxes):
					return false
			elif row.has("container_id") or row.has("cargo_g"):
				return false
			mounts[slot] = _shape(row)
			sockets.erase(mid)
	return sockets.is_empty()


var _reference_model


func _sequence(slot: String) -> int:
	return 0 if Sockets.SLOTS.has(slot) else slot.trim_prefix("p").to_int()
