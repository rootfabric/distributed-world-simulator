extends "res://scripts/runtime/networked_gameplay/m4/earth_backpack.gd"

const Station = preload("res://scripts/world/earth/earth_station.gd")
const Profiles = preload("res://scripts/characters/grip_profiles.gd")


const STATION_GRID_PREFIX := "grid/" + Station.DEFINITION + "/"


func _valid_grid_name(value, stored := false) -> bool:
	if not value is String or value.length() > 48 or value.strip_edges().is_empty():
		return false
	if stored and value != value.strip_edges():
		return false
	for i in value.length():
		var c: int = value.unicode_at(i)
		if c < 32 or (c >= 127 and c <= 159) or (c >= 0x2028 and c <= 0x202e) or (c >= 0x2066 and c <= 0x2069):
			return false
	return true


func _station_name(actor: String, data: Dictionary, context: Dictionary) -> Dictionary:
	var mid := str(data.mount_id)
	var id := mid.get_base_dir().trim_prefix("grid/")
	var cid := Station.PREFIX + id.get_file()
	if mid != "grid/"+id+"/settings" or _containers.get(cid,{}).get("owner_item_id") != id:
		return _failure("GRID_INVALID_TARGET")
	if data.size() != 3 or not data.has("grid_name") or not data.has("grid_revision"):
		return _failure("GRID_INVALID_SETTINGS")
	if not _valid_grid_name(data.grid_name):
		return _failure("GRID_INVALID_NAME")
	return _chest_action(actor,"grid.rename",{"container_id":cid,"grid_name":data.grid_name.strip_edges(),
		"grid_revision":data.grid_revision},context)


func earth_shovel_selected(actor: String) -> bool:
	return Profiles.kind(_items.get(_selected_id(actor), {})) == "shovel"


func _seed_station() -> void:
	var offsets := {"shovel": Vector3(-0.23, 0, 0.23), "lamp": Vector3(0.7, 0, 0.21),
		"crate": Vector3(0.18, 0, -0.22)}
	for i in Station.TABLES.size():
		for key in offsets:
			var profile: Dictionary = Profiles.PROFILES[key]
			var id := "%s/%d" % [profile.definition, i + 2]
			var p: Vector3 = Station.TABLES[i] + offsets[key]
			p.y = Station.TABLE.y + profile.bounds.y * 0.5 + 0.005
			_items[id] = _world_item(id, profile.definition, 1, p)
	var loads := [["lamp", "crate"], [], ["shovel", "lamp", "crate"], []]
	for i in Station.CHESTS.size():
		var cid := Station.container_id(i)
		var owner := Station.DEFINITION + "/" + str(i + 1)
		_items[owner] = _world_item(owner, Station.DEFINITION, 1, Station.chest_position(i))
		_items[owner]["hits_left"] = Station.HITS
		var slots := []
		_containers[cid] = {"container_id": cid, "owner_item_id": owner,
			"capacity": Station.CAPACITY, "slots": slots}
		for key in loads[i]:
			var definition: String = Profiles.PROFILES[key].definition
			var id := "%s/%d" % [definition, i + 4]
			_items[id] = {"item_id": id, "definition_id": definition, "quantity": 1, "mounted": false,
				"location": {"kind": "CONTAINER", "container_id": cid, "slot_index": slots.size()}}
			slots.append(id)


func earth_station_mask() -> int:
	var mask := 0
	for i in Station.CHESTS.size():
		var box: Dictionary = _containers.get(Station.container_id(i), {})
		if not box.is_empty() and _items[box.owner_item_id].location.kind == "WORLD":
			mask |= 1 << i
	return mask


func _pack_station_chest(actor: String, payload: Dictionary, context: Dictionary) -> Dictionary:
	var id := str(payload.get("item_id", ""))
	var cid := Station.PREFIX + id.get_file()
	if payload.get("pack_chest") != true or _containers.get(cid, {}).get("owner_item_id") != id:
		return _failure("STATION_SLOT_REQUIRED")
	var chest: Dictionary = _items[id]
	if chest.location.kind != "WORLD":
		return _failure("CHEST_CHANGED")
	if context.get("terrain_blocked", false):
		return _failure("ITEM_INTERACTION_OCCLUDED")
	var spatial := _validate_world_item_interaction(chest, context, SANDBOX_INTERACTION_RANGE_M)
	if not spatial.success:
		return spatial
	if cid in _open_containers.values():
		return _failure("CHEST_IN_USE")
	var index := _first_free_inventory_slot(actor)
	if index < 0:
		return _failure("CONTAINER_FULL")
	# Only the owner's location changes. The same container and all slot rows survive.
	chest.erase("transform")
	chest["grid_owner"] = actor
	chest.location = {"kind": "INVENTORY", "player_id": actor, "slot_index": index}
	_add_to_inventory(actor, id)
	return _success({"item_id": id, "container_id": cid, "target_slot_index": index})


func _chest_action(actor: String, action: String, payload: Dictionary, context: Dictionary) -> Dictionary:
	var cid := str(payload.get("container_id", ""))
	if not _containers.has(cid) or not cid.begins_with(Station.PREFIX):
		return _failure("CONTAINER_NOT_FOUND")
	var chest: Dictionary = _items[_containers[cid].owner_item_id]
	if chest.location.kind != "WORLD":
		return _failure("CONTAINER_NOT_FOUND")
	if context.get("terrain_blocked", false):
		return _failure("ITEM_INTERACTION_OCCLUDED")
	var spatial := _validate_world_item_interaction(chest, context, 3.3 if action == "container.strike" else SANDBOX_INTERACTION_RANGE_M)
	if not spatial.success:
		return spatial
	match action:
		"grid.rename":
			var revision := int(chest.get("grid_revision",0))
			if payload.grid_revision != revision:
				return _failure("GRID_STALE")
			chest["grid_name"] = payload.grid_name
			chest["grid_revision"] = revision+1
			return _success({"item_id":chest.item_id,"grid_name":chest.grid_name,"grid_revision":revision+1})
		"container.open":
			return _open_container(actor, cid, context)
		"container.strike":
			if not earth_pick_selected(actor):
				return _failure("PICK_REQUIRED")
			if payload.get("hits_left") != chest.hits_left:
				return _failure("CHEST_CHANGED")
			return _strike_chest(cid, chest)
	if _open_containers.get(actor) != cid:
		return _failure("EXTERNAL_CONTAINER_NOT_OPEN")
	return _chest_transfer(actor,action,cid,payload,context)


func _chest_transfer(actor: String, action: String, cid: String, payload: Dictionary, context: Dictionary) -> Dictionary:
	if action == "item.drop":
		var id := str(payload.get("item_id", ""))
		var index = payload.get("from_index")
		if (typeof(index) not in [TYPE_FLOAT, TYPE_INT] or not is_finite(index)
				or index < 0 or index >= Station.CAPACITY or index != int(index)
				or id.is_empty() or _container_slot_occupant(cid, int(index)) != id):
			return _failure("INVENTORY_SLOT_CHANGED")
		if payload.get("quantity", -1) != -1:
			return _failure("INVALID_SPLIT_QUANTITY")
		var landing := _server_world_transform(context, SANDBOX_DROP_DISTANCE_M, 0.35)
		if not landing.success:
			return landing
		var item: Dictionary = _items[id]
		_remove_from_source(id, item.location)
		item.location = {"kind": "WORLD"}
		item["transform"] = context.get("physical_release", landing.details.transform)
		return _success({"item_id": id, "container_id": cid})
	return _move_chest_slot(actor, cid, payload)


func _move_chest_slot(actor: String, cid: String, payload: Dictionary) -> Dictionary:
	var inv: Dictionary = _containers[cid]
	var id := str(payload.get("item_id", ""))
	if id.is_empty() or not _items.has(id):
		return _failure("ITEM_NOT_FOUND")
	if _items[id].definition_id == Station.DEFINITION:
		return _failure("CHEST_NESTING_FORBIDDEN")
	var src := str(payload.get("source", ""))
	var dst := str(payload.get("target", ""))
	for end in [[src, payload.get("from_index"), id], [dst, payload.get("to_index"), ""]]:
		var index = end[1]
		if end[0] == "external":
			if typeof(index) not in [TYPE_FLOAT, TYPE_INT] or not is_finite(index) or index < 0 or index >= inv.capacity or index != int(index):
				return _failure("INVALID_SLOT_INDEX")
			if _container_slot_occupant(cid, index) != end[2]:
				return _failure("INVENTORY_SLOT_CHANGED")
		elif not _valid_slot(end[0], index) or _occupant(actor, end[0], index) != end[2]:
			return _failure("INVENTORY_SLOT_CHANGED")
	if payload.get("expected") != "":
		return _failure("TARGET_SLOT_OCCUPIED")
	var item: Dictionary = _items[id]
	var to := int(payload.to_index)
	if dst == "external":
		var moved := _transfer_to_container_slot(actor, id, item.quantity, cid, to)
		if moved.success:
			item.erase("lit")
		return moved
	if dst == "player":
		return _transfer_to_inventory_slot(actor, id, item.quantity, to)
	# P1 hotbar assignment normally accepts only WORLD or INVENTORY.
	_remove_from_source(id, item.location)
	item.location = {"kind": "INVENTORY", "player_id": actor}
	_add_to_inventory(actor, id)
	_write_slot(actor, "hotbar", to, id)
	return _success({"item_id": id})


func _strike_chest(cid: String, chest: Dictionary, amount := 1) -> Dictionary:
	if chest.location.kind != "WORLD":
		return _failure("CHEST_CHANGED")
	chest.hits_left = maxi(0,chest.hits_left-amount)
	if chest.hits_left > 0:
		return _success({"container_id": cid, "hits_left": chest.hits_left})
	var center := PlayableStateCodec.transform_from_dto(chest.transform).origin
	var slots: Array = _containers[cid].slots
	# Stage distinct releases in this same M4 revision. Only committed WORLD
	# rows create FABRIC bodies. The original IDs, quantities and ledger survive.
	for i in slots.size():
		var item: Dictionary = _items[slots[i]]
		var p := center + Vector3((i % 2 - 0.5) * 0.64, 0.12 + 0.42 * floori(i / 2.0), 0)
		var basis := Basis(Vector3.UP, PI * 0.5) if Profiles.kind(item) == "shovel" else Basis.IDENTITY
		if Profiles.kind(item).is_empty():
			p.y = 0.22
			p.z += (floori(i / 2.0) - 1) * 0.52
		item.location = {"kind": "WORLD"}
		item["transform"] = PlayableStateCodec.create_transform_dto(Transform3D(basis, p))
	for actor in _open_containers.keys():
		if _open_containers[actor] == cid:
			_open_containers.erase(actor)
	_containers.erase(cid)
	_items.erase(chest.item_id)
	return _success({"container_id": cid, "hits_left": 0, "released": slots})


func _valid_chest_owner(chest: Dictionary, cid: String, buggy: bool) -> bool:
	if chest.has("grid_name") or chest.has("grid_revision"):
		var revision = chest.get("grid_revision")
		if (not _valid_grid_name(chest.get("grid_name"),true) or typeof(revision) not in [TYPE_INT,TYPE_FLOAT]
				or not is_finite(revision) or revision < 1 or revision != int(revision)):
			return false
	var suffix := cid.get_file()
	if buggy:
		if suffix not in ["1", "2"] or cid != "container/earth/buggy/" + suffix:
			return false
		if chest.item_id != Station.DEFINITION + "/buggy/" + suffix + "/chest":
			return false
	else:
		if (suffix.to_int() < 1 or suffix.to_int() > Station.CHESTS.size()
				or cid != Station.container_id(suffix.to_int() - 1)
				or chest.item_id != Station.DEFINITION + "/" + suffix):
			return false
		if chest.get("hits_left") != 1 and chest.get("hits_left") != Station.HITS:
			return false
	var location: Dictionary = chest.location
	if location.kind == "WORLD":
		return not buggy and chest.has("transform") and not chest.get("mounted", false)
	if location.kind not in ["MOUNT", "INVENTORY"] or chest.has("transform"):
		return false
	var mounted: bool = location.kind == "MOUNT"
	if mounted != chest.get("mounted", false):
		return false
	if mounted and not str(location.get("mount_id", "")).begins_with("grid/earth/buggy/"):
		return false
	var owner = location.get("owner_player_id" if mounted else "player_id")
	# Legacy vehicle fixtures predate grid_owner.
	return owner is String and not owner.is_empty() and chest.get("grid_owner", owner if buggy and mounted else "") == owner


func _valid_chests(snapshot: Dictionary) -> bool:
	var rows := {}
	for item in snapshot.items:
		rows[item.item_id] = item
	var owners := {}
	for box in snapshot.containers:
		var buggy := str(box.container_id).begins_with("container/earth/buggy/")
		if not buggy and not str(box.container_id).begins_with(Station.PREFIX):
			continue
		var chest: Dictionary = rows.get(box.get("owner_item_id", ""), {})
		if chest.get("definition_id") != Station.DEFINITION or chest.quantity != 1:
			return false
		if owners.has(chest.item_id) or box.capacity != Station.CAPACITY:
			return false
		if not _valid_chest_owner(chest, box.container_id, buggy):
			return false
		owners[chest.item_id] = true
		var used := {}
		for id in box.slots:
			if not rows.has(id) or rows[id].definition_id == Station.DEFINITION:
				return false
			var index = rows[id].location.get("slot_index")
			if typeof(index) not in [TYPE_FLOAT, TYPE_INT] or index < 0 or index >= box.capacity or int(index) != index or used.has(int(index)):
				return false
			used[int(index)] = true
	for item in snapshot.items:
		if item.definition_id == Station.DEFINITION and not owners.has(item.item_id):
			return false
	return true
