extends "res://scripts/runtime/networked_gameplay/m4/earth_chests.gd"

const Sockets = preload("res://scripts/research/vehicles/earth_sockets.gd")
const GridSight = preload("res://scripts/world/earth/earth_grip_support.gd")


func _car_for(vehicle: String):
	for car in Station.Movement.earth_vehicles:
		if "host" in car and car.rig.vehicle == vehicle and (car.regions == null or car.regions.owns_car(car)):
			return car
	return null


func _grid_access(actor: String, vehicle: String, slot: String, context: Dictionary, installing: bool) -> String:
	if not Sockets.SLOTS.has(slot) or not _validate_authority_context(context).success:
		return "GRID_INVALID_TARGET"
	var car = _car_for(vehicle)
	if car == null:
		return "GRID_NOT_LOCAL"
	var rig = car.rig
	if car.driver != "" or absf(rig.state.s) > .01 or absf(rig.state.side) > .01:
		return "GRID_PARK_REQUIRED"
	var owner: String = _mounts.get("grid/"+vehicle,{}).get("owner","")
	if owner != "" and owner != actor:
		return "GRID_ACCESS_DENIED"
	var at: Transform3D = rig.pose(rig.state)
	var center: Vector3 = at * Sockets.SLOTS[slot][0]
	var feet := _context_vector(context,"player_position")
	var eye := _context_vector(context,"interaction_origin")
	if feet.distance_to(center) > 4.0 or not GridSight.clear_segment(eye,center):
		return "GRID_OUT_OF_REACH"
	if not installing:
		return ""
	var size: Vector3 = Sockets.SLOTS[slot][1]
	var box := at * AABB(Sockets.SLOTS[slot][0]-size*.5,size)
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


func _grid_edit(actor: String, command: String, data: Dictionary, ctx: Dictionary) -> Dictionary:
	var mid := str(data.get("mount_id",""))
	var root := mid.get_base_dir()
	var vehicle := root.trim_prefix("grid/")
	var slot := mid.get_file()
	if mid != "grid/"+vehicle+"/"+slot or vehicle not in ["earth/buggy/1","earth/buggy/2"]:
		return _failure("GRID_INVALID_TARGET")
	var install := command == "item.mount"
	var error := _grid_access(actor,vehicle,slot,ctx,install)
	if error != "":
		return _failure(error)
	var revision := int(_mounts.get(root,{}).get("revision",0))
	if data.get("grid_revision") != revision:
		return _failure("GRID_STALE")
	var id := Sockets.part_id(vehicle,slot)
	var cid := Sockets.BOX+vehicle.get_file()
	if install:
		if _mounts.has(mid) or _items.has(id) or (slot=="chest" and _containers.has(cid)):
			return _failure("GRID_OCCUPIED")
		var source := str(data.get("item_id",""))
		var material: Dictionary = _items.get(source,{})
		if material.get("definition_id") != Sockets.MATERIAL or not _owned_item(actor,source).success:
			return _failure("GRID_MATERIAL_REQUIRED")
		if material.quantity == 1:
			_remove_from_source(source,material.location)
			_items.erase(source)
		else:
			material.quantity -= 1
		_items[id] = {"item_id":id,"quantity":1,"mounted":true,
			"definition_id":Station.DEFINITION if slot=="chest" else Sockets.MATERIAL,
			"location":{"kind":"MOUNT","mount_id":mid,"owner_player_id":actor}}
		_mounts[mid] = {"mount_id":mid,"item_id":id,"socket_id":slot}
		if slot=="chest":
			_containers[cid] = {"container_id":cid,"owner_item_id":id,"capacity":Station.CAPACITY,"slots":[]}
	else:
		if _mounts.get(mid,{}).get("item_id") != id:
			return _failure("MOUNT_EMPTY")
		if slot=="chest" and (not _containers[cid].slots.is_empty() or cid in _open_containers.values()):
			return _failure("GRID_EMPTY_AND_CLOSE_CHEST")
		var stack := ""
		for candidate in _inventories[actor].inventory:
			if _items[candidate].definition_id == Sockets.MATERIAL:
				stack = candidate
				break
		if stack != "":
			_items[stack].quantity += 1
		else:
			var index := _first_free_inventory_slot(actor)
			if index < 0:
				return _failure("CONTAINER_FULL")
			stack = "item/player/%s/recovered/%s/%d" % [actor,vehicle.get_file(),revision]
			if _items.has(stack):
				return _failure("GRID_ID_CONFLICT")
			_items[stack] = {"item_id":stack,"definition_id":Sockets.MATERIAL,"mounted":false,"quantity":1,
				"location":{"kind":"INVENTORY","player_id":actor,"slot_index":index}}
			_add_to_inventory(actor,stack)
		if slot=="chest":
			_containers.erase(cid)
		_mounts.erase(mid)
		_items.erase(id)
	_mounts[root] = {"mount_id":root,"item_id":"","owner":actor,"revision":revision+1}
	return _success({"vehicle":vehicle,"slot":slot,"grid_revision":revision+1})


func _vehicle_storage(actor: String, command: String, payload: Dictionary, ctx: Dictionary) -> Dictionary:
	var cid := str(payload.get("container_id",""))
	if not _containers.has(cid):
		return _failure("CONTAINER_NOT_FOUND")
	var error := _grid_access(actor,"earth/buggy/"+cid.get_file(),"chest",ctx,false)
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
	var result := _chest_transfer(actor,command,cid,payload,ctx)
	if result.success:
		var kg := 0.0
		for id in _containers[cid].slots:
			kg += Sockets.cargo_kg(_items[id])
		var root := Sockets.PREFIX+cid.get_file()
		_mounts[root+"/chest"]["cargo_g"] = roundi(kg*1000.0)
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
		items[item.item_id] = item
	for box in snapshot.containers:
		if str(box.container_id).begins_with(Sockets.BOX):
			boxes[box.container_id] = box
	for index: String in ["1","2"]:
		var vehicle := "earth/buggy/"+index
		var root := "grid/"+vehicle
		if not sockets.has(root):
			continue
		var header: Dictionary = sockets[root]
		var rev = header.get("revision")
		var owner = header.get("owner")
		if not owner is String or owner.is_empty() or not snapshot.inventories.has(owner) or header.item_id != "":
			return false
		if typeof(rev) not in [TYPE_FLOAT,TYPE_INT] or not is_finite(rev) or rev < 1 or rev != int(rev):
			return false
		sockets.erase(root)
		for slot in Sockets.SLOTS:
			var mid := root+"/"+str(slot)
			if not sockets.has(mid):
				continue
			var id := Sockets.part_id(vehicle,slot)
			if sockets[mid].get("socket_id") != slot or sockets[mid].item_id != id or not items.has(id):
				return false
			var part: Dictionary = items[id]
			if part.location.get("owner_player_id") != owner or part.quantity != 1:
				return false
			if slot == "chest":
				var cid := Sockets.BOX+index
				if boxes.get(cid,{}).get("owner_item_id") != id or part.definition_id != Station.DEFINITION:
					return false
				var kg := 0.0
				for stored in boxes[cid].slots:
					kg += Sockets.cargo_kg(items[stored])
				var saved = sockets[mid].get("cargo_g",0)
				if typeof(saved) not in [TYPE_FLOAT,TYPE_INT] or saved != roundi(kg*1000.0):
					return false
				boxes.erase(cid)
			elif part.definition_id != Sockets.MATERIAL:
				return false
			sockets.erase(mid)
	return sockets.is_empty() and boxes.is_empty()
