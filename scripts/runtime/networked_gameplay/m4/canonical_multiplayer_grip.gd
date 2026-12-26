extends "res://scripts/runtime/networked_gameplay/m4/earth_grid_mounts.gd"

const Grips = preload("res://scripts/characters/grip_profiles.gd")
const Materials = preload("res://scripts/world/earth/earth_item_materials.gd")
const ItemPhysics = preload("res://scripts/world/earth/earth_fabric_compiler.gd")
const Support = preload("res://scripts/world/earth/earth_grip_support.gd")


# M3 has the current voxel window. Its trusted spatial context travels to
# the M4 owner with the command, separately from all client payload fields.
func _earth_grip_context(actor: String, command: String, payload: Dictionary, context: Dictionary) -> Dictionary:
	var external_drop: bool = command == "item.drop" and payload.get("source") == "external"
	var packing: bool = (command == "item.pickup" and payload.get("pack_chest") == true
		and _items.get(payload.get("item_id"),{}).get("definition_id") == Station.DEFINITION)
	var naming := command == "item.mount" and str(payload.get("mount_id","")).begins_with(STATION_GRID_PREFIX)
	if _earth_pack() and (naming or packing or external_drop or command in ["container.open", "container.strike", "inventory.move_slot"]):
		var cid := str(payload.get("container_id", ""))
		if naming:
			cid = Station.PREFIX + str(payload.mount_id).get_base_dir().get_file()
		elif packing:
			cid = Station.PREFIX + str(payload.get("item_id","")).get_file()
		if (cid.begins_with(Station.PREFIX) and _containers.has(cid) and _items[_containers[cid].owner_item_id].location.kind == "WORLD"
				and Support.Movement.earth_floor != null
				and _validate_authority_context(context).success):
			var chest: Dictionary = _items[_containers[cid].owner_item_id]
			var center := PlayableStateCodec.transform_from_dto(chest.transform).origin
			var eye := _context_vector(context, "interaction_origin")
			if eye.distance_to(center) <= SANDBOX_INTERACTION_RANGE_M:
				context = context.duplicate()
				_check_sight(context,eye,center,cid,chest.item_id)
		if not external_drop or context.get("terrain_blocked", false):
			return context
	if Support.Movement.earth_floor == null or command not in ["item.pickup", "item.drop", "grip.throw", "grip.give"]:
		return context
	var item: Dictionary = _items.get(str(payload.get("item_id", "")), {})
	var key := Materials.key(item) if _earth_pack() and command in ["item.pickup", "item.drop"] else Grips.kind(item)
	if key.is_empty() or not _validate_authority_context(context).success:
		return context
	var bounds := Materials.bounds(key)
	var origin := _context_vector(context, "interaction_origin")
	var resolved := context.duplicate()
	var soil = Support.soil_at(origin.x)
	if soil == null:
		resolved["terrain_blocked"] = true
		return resolved
	if command == "grip.give":
		if context.has("recipient_position"):
			var delta := _context_vector(context,"recipient_position") - _context_vector(context,"player_position")
			if delta.is_finite() and delta.length() <= Grips.PASS_RANGE:
				resolved["terrain_blocked"] = not Support.clear_segment(origin,origin+delta)
		return resolved
	var pose: Transform3D
	if command == "item.pickup":
		if item.location.kind != "WORLD":
			return context
		pose = PlayableStateCodec.transform_from_dto(item.transform)
		if Support.Moon.contains(pose.origin.x) != Support.Moon.contains(origin.x):
			resolved["terrain_blocked"] = true
			return resolved
		var distance: float
		if soil.rigid_items:
			var id := str(payload.item_id)
			if not soil.item_poses.has(id):
				resolved["terrain_blocked"] = true
				return resolved
			pose = soil.item_poses[id]
			# M4 validates a ray in actor-local metres. Keep the actual
			# body-fixed target for the terrain and rigid-body sweep.
			var local_pose := pose
			var relative := Support.relative_target(origin,pose.origin)
			distance = relative.length()
			local_pose.origin = origin + relative
			resolved["physical_target"] = PlayableStateCodec.create_transform_dto(local_pose)
		else:
			pose.origin.y = Support.center_y(pose, bounds)
			distance = origin.distance_to(pose.origin)
		var pickup_range := SANDBOX_PICKUP_RANGE_M if Materials.SIMPLE.has(key) else 3.7
		if distance <= pickup_range:
			# The sweep radius (25 mm) exceeds a resting shovel shaft radius.
			# Approach its upper surface so a tabletop is not an occluder.
			var contact := pose.origin
			if key == "shovel" and soil.rigid_items:
				contact.y += 0.018
			_check_sight(resolved,origin,contact,payload.item_id,payload.item_id)
			# On coarse collision triangles the shaft centre can sit inside
			# the analytic height field while a hand grip is exposed. Test the
			# actual grip points in body metres with the same visibility rules.
			if key == "shovel" and soil.rigid_items and resolved.terrain_blocked:
				var p := pose.origin
				var axes: Basis = soil.map.basis(p.x,p.z)
				var center: Vector3 = soil.map.point(p.x,p.y,p.z)
				for grip in Grips.PROFILES.shovel.hands.values():
					var offset: Vector3 = pose.basis * Vector3(grip[0]) + Vector3.UP * float(grip[3])
					contact = soil.map.inverse(center + axes * offset)
					if Support.relative_target(origin,contact).length() > pickup_range:
						continue
					_check_sight(resolved,origin,contact,payload.item_id,payload.item_id)
					if not resolved.terrain_blocked:
						break
	else:
		var reach: float = Grips.PROFILES[key].range if command == "grip.throw" else SANDBOX_DROP_DISTANCE_M
		var dynamic: bool = soil.rigid_items
		if dynamic and command == "grip.throw":
			reach = 0.55
		var landing := _server_world_transform(context, reach, bounds.y * 0.5)
		if not landing.success:
			return context
		pose = PlayableStateCodec.transform_from_dto(landing.details.transform)
		pose.origin.y = origin.y
		# Keep the open lid and the line of sight to its contents clear.
		# Drop beside the player even if the item came from the backpack.
		var opened: String = _open_containers.get(actor,"")
		if dynamic and command == "item.drop" and (external_drop or opened.begins_with(Station.PREFIX)):
			var forward := (pose.origin-origin).normalized()
			var side := forward.cross(Vector3.UP)
			for sign_x in [-1,1]:
				var point: Vector3 = origin + forward*0.4 + side*sign_x*0.88
				if Support.clear_segment(origin,Support.release_pose(origin,Transform3D(pose.basis,point)).origin):
					pose.origin = point
					break
		if dynamic:
			pose = Support.release_pose(origin,pose)
		resolved["terrain_blocked"] = not Support.clear_segment(origin, pose.origin)
		if dynamic:
			resolved["physical_release"] = Support.release_dto(pose)
			return resolved
		pose.origin.y = Support.center_y(pose, bounds, true)
		if not is_finite(pose.origin.y):
			resolved["terrain_blocked"] = true
			return resolved
	resolved["terrain_y"] = pose.origin.y
	return resolved


# The worker cannot raycast. Identify exactly which target M3 tested, so
# the fallback sphere at an old release pose cannot occlude it a second time.
func _check_sight(context: Dictionary, eye: Vector3, point: Vector3, exclude: String, id: String) -> void:
	var soil = Support.soil_at(eye.x)
	var clear := Support.clear_segment(eye,point,exclude)
	context["terrain_blocked"] = not clear
	if clear and soil.rigid_items and soil.item_line_clear.is_valid():
		context["earth_clear_id"] = id


func setup(owner: String, epoch: int, options: Dictionary = {}) -> Dictionary:
	var result := super.setup(owner, epoch, options)
	if not result.success or not _sandbox_mode or not options.get("grip_fixtures", false):
		return result
	# Replace the old sandbox crate and test mount only on Earth.
	# The standalone avatar lab has no physical table supports.
	if OS.get_environment("DWS_EARTH_MVP") == "1":
		_items.clear()
		_containers.clear()
		_mounts.clear()
		if options.get("station_fixtures", false):
			_seed_station()
	var fixture_x := {"lamp": -5.0, "shovel": -4.0, "crate": -6.0}
	var offset := Vector3.ZERO
	var station := OS.get_environment("DWS_EARTH_TEST_START").split(",")
	if OS.get_environment("DWS_EARTH_MVP") == "1" and station.size() == 3:
		offset = Vector3(float(station[0])+5.0, float(station[1]), float(station[2]))
	for key in fixture_x:
		var profile: Dictionary = Grips.PROFILES[key]
		var id: String = profile.definition + "/1"
		_items[id] = _world_item(id, profile.definition, 1, offset + Vector3(fixture_x[key], profile.bounds.y / 2.0, -1.8))
	_note_r31bp1_state_change()
	return _success({"snapshot": create_snapshot()})

# The region receives all portable identities, including stowed ones.
func earth_carried_ids(actor: String) -> Array:
	# Derived directly from M4. The target receives references, never a second inventory.
	var ids: Array = []
	for id in _inventories.get(actor, {}).get("inventory", []):
		if not Grips.kind(_items.get(id, {})).is_empty():
			ids.append(id)
	return ids


# M4 alone adds/removes world bodies. The transform is a release point,
# not the moving target used to judge pickup distance.
func earth_world_items(lunar := false) -> Dictionary:
	var items := {}
	# Static station chests do not have a simulated portable body.
	var cargo := {}
	for container in _containers.values():
		var owner: Dictionary = _items.get(container.owner_item_id, {})
		if owner.get("location", {}).get("kind") == "WORLD" and not Materials.key(owner).is_empty():
			cargo = ItemPhysics.cargo_masses(_items, _containers)
			break
	for id in _items:
		var item: Dictionary = _items[id]
		var key := Materials.key(item) if _earth_pack() else Grips.kind(item)
		if not key.is_empty() and item.location.kind == "WORLD":
			var pose := PlayableStateCodec.transform_from_dto(item.transform)
			if Support.Moon.contains(pose.origin.x) != lunar:
				continue
			items[id] = {"key":key, "at":pose,
				"launch":int(item.get("launch_ms",0))}
			var extra: float = cargo.get(id, 0.0)
			if item.get("quantity", 1) > 1:
				extra += ItemPhysics.measure(item).kg * (1.0 - 1.0 / float(item.quantity))
			if extra > 0.0:
				items[id]["extra_kg"] = extra
	return items


# Keep the vertical interval from each world release to its first support
# resident. Each focus includes a page of lookahead in the fall direction.
func add_earth_item_focus(points: Array) -> void:
	var soil = Support.Movement.earth_floor
	for id in _items:
		var item: Dictionary = _items[id]
		var key := Materials.key(item) if _earth_pack() else Grips.kind(item)
		if key.is_empty() or item.location.kind != "WORLD":
			continue
		var anchor := PlayableStateCodec.transform_from_dto(item.transform)
		var p := anchor.origin
		if Support.Moon.contains(p.x):
			continue
		if soil.rigid_items:
			if soil.item_poses.has(id):
				p = soil.item_poses[id].origin
			points.append(soil.map.point(p.x,p.y,p.z))
			continue
		var support := Support.center_y(anchor,Materials.bounds(key))
		var up: Vector3 = soil.map.basis(p.x,p.z).y
		var top: Vector3 = soil.map.point(p.x,p.y,p.z)
		for offset in range(0,ceili(maxf(0.0,p.y-support)),soil.Field.CHUNK):
			points.append(top-up*offset)
		points.append(top-up*(p.y-support))


func earth_hand_ids(actor: String) -> Array:
	if not _earth_pack():
		return earth_carried_ids(actor)
	var id := _selected_id(actor)
	return [] if Grips.kind(_items.get(id, {})).is_empty() else [id]

func _hands_busy(actor: String) -> bool:
	if _earth_pack():
		return not earth_hand_ids(actor).is_empty()
	for id in _inventories[actor].inventory:
		if not Grips.kind(_items[id]).is_empty():
			return true
	return false

func _contact_damage(actor: String, id: String, context: Dictionary) -> Dictionary:
	# Only the local server can bind a probe contact to this operation.
	# A client-supplied field in the item command never authorizes damage.
	if not context.get("earth_contact",false):
		return _failure("EARTH_CONTACT_REQUIRED")
	var amount := int(context.get("earth_probe_damage",0))
	if amount == 0:
		if not earth_pick_selected(actor):
			return _failure("EARTH_CONTACT_REQUIRED")
		amount = 1
	elif actor != preload("res://scripts/world/earth/earth_probe.gd").ADMIN or amount not in [1,3] or not earth_hand_ids(actor).is_empty():
		return _failure("EARTH_CONTACT_REQUIRED")
	if id.begins_with(Station.PREFIX) and _containers.has(id):
		var target: Dictionary = _items[_containers[id].owner_item_id]
		if target.location.kind != "WORLD":
			return _failure("INVALID_STRIKE_TARGET")
		return _strike_chest(id,target,amount)
	var item: Dictionary = _items.get(id, {})
	var key := Materials.key(item)
	if key.is_empty() or item.location.kind != "WORLD" or item.get("mounted",false):
		return _failure("INVALID_STRIKE_TARGET")
	var recipes := preload("res://scripts/world/earth/earth_fabric_compiler.gd").RECIPES
	var material: String = Materials.SIMPLE[key].material if Materials.SIMPLE.has(key) else recipes[key].material
	var hits := int(item.get("damage_hits",0)) + amount
	# A broken lens disables the whole lamp even if the aluminium shell survives.
	var strength := 1 if key == "lamp" else int(Materials.STRENGTH[material])
	var left := maxi(0,strength-hits)
	if left > 0:
		item["damage_hits"] = hits
	else:
		if _containers.has(CARGO + id):
			var pose := PlayableStateCodec.transform_from_dto(item.transform)
			var soil = Support.soil_at(pose.origin.x)
			if soil != null:
				pose = soil.item_poses.get(id, pose)
			var slots: Array = _containers[CARGO + id].slots
			for index in slots.size():
				var child: Dictionary = _items[slots[index]]
				child.location = {"kind":"WORLD"}
				child["transform"] = PlayableStateCodec.create_transform_dto(pose.translated(Vector3.UP * (index + 1) * 0.5))
			_containers.erase(CARGO + id)
		if _mounts.has(item.get("mount_id","")):
			var mounted: String = _mounts[item.mount_id].item_id
			if not mounted.is_empty():
				var release: Dictionary = _items[mounted]
				release.location = {"kind":"WORLD"}
				release.mounted = false
				release["transform"] = item.transform
			_mounts.erase(item.mount_id)
		if item.definition_id == MINING_TOOL_DEFINITION_ID:
			var owner := id.trim_prefix("item/player/").trim_suffix("/p5-mining-tool")
			if _inventories.has(owner):
				_inventories[owner]["pick_destroyed"] = true
		_items.erase(id)
	return _success({"item_id":id,"hits_left":left})


func _execute(actor: String, command: String, payload: Dictionary, context: Dictionary) -> Dictionary:
	if _earth_pack():
		var cid := str(payload.get("container_id","")).strip_edges()
		if command == "item.mount" and str(payload.get("mount_id","")).begins_with(STATION_GRID_PREFIX):
			return _station_name(actor,payload,context)
		if command in ["item.mount","item.detach"] and str(payload.get("mount_id","")).strip_edges().begins_with(Sockets.PREFIX):
			return _grid_edit(actor,command,payload,context)
		var requested: Dictionary = _items.get(str(payload.get("item_id","")),{})
		if command == "item.pickup" and requested.get("definition_id") == Station.DEFINITION:
			return _pack_station_chest(actor,payload,context)
		if command == "inventory.move_slot":
			if payload.has("organize") and payload.get("source") == "player":
				return _organize(actor, "", str(payload.organize))
			if payload.get("source") in ["player","hotbar"] and payload.get("target") in ["player","hotbar"]:
				if payload.has("portion"):
					return _move_chest_slot(actor, "", payload)
				return _move_slot(actor,payload)
		if command != "container.close" and (cid.begins_with(Sockets.BOX) or _mounted_chest(cid)):
			return _vehicle_storage(actor,command,payload,context)
		if str(payload.get("target_container_id","")).strip_edges().begins_with(Sockets.BOX):
			return _failure("STATION_SLOT_REQUIRED")
		if command == "item.strike":
			return _contact_damage(actor,str(payload.get("item_id","")),context)
		if cid.begins_with(CARGO) and command in ["container.open","inventory.move_slot","item.drop"]:
			return _cargo_action(actor, command, payload, context)
		var station_id := str(payload.get("container_id", "")).strip_edges().begins_with(Station.PREFIX)
		if (command == "item.drop" and payload.get("source") == "external") or command == "container.strike" or (command == "container.open" and station_id) or (command == "inventory.move_slot" and
				(payload.get("source") == "external" or payload.get("target") == "external")):
			return _chest_action(actor, command, payload, context)
		# No legacy transfer or stack path may bypass the external slot checks.
		for field in ["item_id", "source_item_id", "target_item_id"]:
			var row: Dictionary = _items.get(str(payload.get(field, "")).strip_edges(), {})
			var storage := str(row.get("location", {}).get("container_id", ""))
			if row.get("definition_id") == Station.DEFINITION or storage.begins_with(Station.PREFIX) or storage.begins_with(CARGO) or storage.begins_with(Sockets.BOX) or str(row.get("location",{}).get("mount_id","")).begins_with(Sockets.PREFIX):
				return _failure("STATION_SLOT_REQUIRED")
		if command in ["item.move_to_container","item.transfer"] and (cid.begins_with(CARGO) or str(payload.get("target_container_id","")).strip_edges().begins_with(CARGO)):
			return _failure("STATION_SLOT_REQUIRED")
		if (command == "item.move_to_container" and station_id) or (command == "item.transfer" and
				str(payload.get("target_container_id", "")).strip_edges().begins_with(Station.PREFIX)):
			return _failure("STATION_SLOT_REQUIRED")
		# Tools and seats keep their individual IDs across transfers.
		if command in ["item.stack", "item.transfer"]:
			var equipment := [MINING_TOOL_DEFINITION_ID,"item/tool/axe",Sockets.WRENCH,Sockets.SEAT]
			var target := str(payload.get("target_item_id", "")).strip_edges()
			if Sockets.module_part(_items.get(target,{}).get("definition_id","")):
				return _failure("EQUIPMENT_ITEM_MUST_BE_SINGLETON")
			if _items.get(target, {}).get("definition_id") in equipment:
				var source := str(payload.get("source_item_id" if command == "item.stack" else "item_id", ""))
				if _items.get(source, {}).get("definition_id") in equipment:
					return _failure("EQUIPMENT_ITEM_MUST_BE_SINGLETON")
		if command == "item.drop" and (payload.has("source") or payload.has("from_index")):
			if (typeof(payload.get("source")) != TYPE_STRING
					or not _valid_slot(payload.source, payload.get("from_index"))
					or _occupant(actor, payload.source, int(payload.from_index)) != payload.get("item_id")):
				return _failure("INVENTORY_SLOT_CHANGED")
		if command == "inventory.move_slot":
			return _failure("INVALID_SLOT_REQUEST")
		if command == "inventory.select_hotbar" and not _valid_slot("hotbar", payload.get("selected_hotbar_index")):
			return _failure("INVALID_HOTBAR_INDEX")
	for field in ["source_item_id", "target_item_id"]:
		var other := str(payload.get(field, "")).strip_edges().to_lower()
		if not Grips.kind(_items.get(other, {})).is_empty():
			return _failure("GRIP_SINGLETON_REQUIRED")
	var id := str(payload.get("item_id", ""))
	var item: Dictionary = _items.get(id, {})
	var key := Grips.kind(item)
	if key.is_empty():
		if _earth_pack() and command in ["item.pickup", "item.drop"] and context.get("terrain_blocked", false):
			return _failure("ITEM_INTERACTION_OCCLUDED")
		return super._execute(actor, command, payload, context)
	if not _sandbox_mode or not _validate_authority_context(context).success:
		return _failure("GRIP_AUTHORITY_REQUIRED")
	if command == "item.pickup":
		if item.location.kind != "WORLD":
			return _failure("ITEM_ALREADY_CLAIMED")
		if not _earth_pack() and _hands_busy(actor):
			return _failure("GRIP_HANDS_BUSY")
		if Grips.flight_fraction(item) < 1.0:
			return _failure("GRIP_IN_FLIGHT")
		if context.get("terrain_blocked", false):
			return _failure("ITEM_INTERACTION_OCCLUDED")
		var spatial := _validate_world_item_interaction(item, context, 3.7)
		if not spatial.success:
			return spatial
		# Only spatially validated pickups can leave WORLD. Prefer a free
		# shortcut, then fall back to storage without displacing any item.
		var slot := _free_key(actor) if _earth_pack() else -1
		var picked := _transfer_to_hotbar_slot(actor, id, 1, slot) if slot >= 0 else _pickup(actor, id, context)
		if picked.success and slot >= 0:
			_select_hotbar(actor, slot)
		if picked.success:
			item.erase("launch_ms")
		return picked
	var access := _owned_item(actor, id)
	if not access.success:
		return access
	if _earth_pack() and command in ["grip.give", "grip.toggle", "grip.throw"] and id != _selected_id(actor):
		return _failure("GRIP_NOT_SELECTED")
	match command:
		"grip.give":
			return _give(actor, item, payload, context)
		"grip.toggle":
			if key != "lamp":
				return _failure("GRIP_NOT_A_LAMP")
			item["lit"] = not item.get("lit", false)
		"item.drop", "grip.throw":
			if command == "item.drop" and payload.get("quantity", -1) != -1 and payload.quantity != 1:
				return _failure("INVALID_SPLIT_QUANTITY")
			var profile: Dictionary = Grips.PROFILES[key]
			var distance: float = profile.range if command == "grip.throw" else SANDBOX_DROP_DISTANCE_M
			var landing := _server_world_transform(context, distance, profile.bounds.y / 2.0)
			if not landing.success:
				return landing
			if context.get("terrain_blocked", false):
				return _failure("ITEM_INTERACTION_OCCLUDED")
			if context.has("physical_release"):
				landing.details.transform = context.physical_release
			elif context.has("terrain_y"):
				var pose := PlayableStateCodec.transform_from_dto(landing.details.transform)
				pose.origin.y = context.terrain_y
				landing.details.transform = PlayableStateCodec.create_transform_dto(pose)
			_remove_from_inventory(actor, id)
			item.location = {"kind": "WORLD"}
			item["transform"] = landing.details.transform
			if command == "grip.throw":
				item["launch_ms"] = Grips.now_ms()
		_:
			return _failure("GRIP_SINGLETON_REQUIRED")
	return _success({"item_id": id, "action": command})

func _give(actor: String, item: Dictionary, payload: Dictionary, context: Dictionary) -> Dictionary:
	var recipient: String = context.get("recipient", "")
	if (recipient.is_empty() or recipient == actor or recipient != payload.get("recipient")
			or not _inventories.has(recipient) or not context.has("recipient_position")):
		return _failure("GRIP_RECIPIENT_UNAVAILABLE")
	var origin := _context_vector(context, "player_position")
	var target := _context_vector(context, "recipient_position")
	var delta := target - origin
	if not delta.is_finite() or delta.length() > Grips.PASS_RANGE:
		return _failure("GRIP_RECIPIENT_TOO_FAR")
	if delta.length() > 0.25 and delta.normalized().dot(_context_vector(context, "view_direction")) < 0.5:
		return _failure("GRIP_RECIPIENT_NOT_FACING")
	var eye := _context_vector(context, "interaction_origin")
	if context.get("terrain_blocked", false) or _has_world_item_occluder("", eye, eye + delta):
		return _failure("ITEM_INTERACTION_OCCLUDED")
	if _hands_busy(recipient):
		return _failure("GRIP_HANDS_BUSY")
	if _earth_pack():
		var key := _free_key(recipient)
		if key < 0:
			return _failure("HOTBAR_FULL")
		_remove_from_inventory(actor, item.item_id)
		item.location = {"kind": "INVENTORY", "player_id": recipient}
		_add_to_inventory(recipient, item.item_id)
		_write_slot(recipient, "hotbar", key, item.item_id)
		_select_hotbar(recipient, key)
		return _success({"item_id": item.item_id, "recipient": recipient})
	var slot := _first_free_inventory_slot(recipient)
	if slot < 0:
		return _failure("CONTAINER_FULL")
	_remove_from_inventory(actor, item.item_id)
	item.location = {"kind": "INVENTORY", "player_id": recipient, "slot_index": slot}
	_add_to_inventory(recipient, item.item_id)
	return _success({"item_id": item.item_id, "recipient": recipient})

func validate_durable_state(value: Dictionary) -> Dictionary:
	var result := super.validate_durable_state(value)
	if not result.success:
		return result
	var pack: bool = value.snapshot.get("playable_sandbox", false) and OS.get_environment("DWS_EARTH_MVP") == "1"
	if pack:
		if not _valid_vehicle_mounts(value.snapshot):
			return _failure("INVALID_VEHICLE_MOUNT")
		if not _valid_chests(value.snapshot):
			return _failure("INVALID_EARTH_CHEST")
		var valid := _validate_pack_slots(value.snapshot)
		if not valid.success:
			return valid
	var hands := {}
	for item in value.snapshot.items:
		var key := Grips.kind(item)
		if key.is_empty():
			continue
		var storage := str(item.location.get("container_id", ""))
		if pack and item.location.kind == "CONTAINER" and (storage.begins_with(Station.PREFIX) or storage.begins_with(Sockets.BOX) or storage.begins_with(CARGO)):
			if item.quantity != 1 or item.has("launch_ms") or item.has("lit"):
				return _failure("INVALID_STORED_GRIP")
			continue
		if (item.quantity != 1 or item.location.kind not in ["WORLD", "INVENTORY"]
				or typeof(item.get("lit", false)) != TYPE_BOOL or (key != "lamp" and item.has("lit"))):
			return _failure("INVALID_GRIP_ITEM")
		if item.location.kind == "INVENTORY":
			var owner: String = item.location.player_id
			if (not pack and hands.has(owner)) or item.has("launch_ms"):
				return _failure("INVALID_GRIP_MEMBERSHIP")
			hands[owner] = true
		elif (typeof(item.get("launch_ms", 0)) not in [TYPE_FLOAT, TYPE_INT]
				or not PlayableStateCodec.validate_transform_dto(item.get("transform", {})).success):
			return _failure("INVALID_GRIP_WORLD")
	return result
