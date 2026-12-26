extends "res://scripts/runtime/networked_gameplay/m4/canonical_multiplayer_item_graph_service_p5.gd"

# Keep P1's exclusive slots. The hotbar is a location within the owning
# inventory, never an additional stack or a separate persistent container.
func _earth_pack() -> bool:
	return _sandbox_mode and OS.get_environment("DWS_EARTH_MVP") == "1"

# Grow by pages. Leave a spare page for splits and pickups.
func _inventory_capacity(actor: String) -> int:
	if not _earth_pack():
		return PLAYER_INVENTORY_CAPACITY
	var inv: Dictionary = _inventories.get(actor, {})
	var count: int = inv.get("inventory", []).size()
	return maxi(int(inv.get("pack_capacity", 64)), (floori(count / 32.0) + 2) * 32)


func _add_to_inventory(actor: String, id: String) -> void:
	super._add_to_inventory(actor, id)
	if _earth_pack() and _inventory_capacity(actor) > 64:
		_inventories[actor]["pack_capacity"] = _inventory_capacity(actor)


func _seed_sandbox_player(actor: String) -> void:
	super._seed_sandbox_player(actor)
	if _earth_pack():
		# Let P1 assign starter materials ordinary backpack slots on join.
		_inventories[actor].hotbar.fill("")

func ensure_player(logical_player_id: String) -> void:
	var actor := logical_player_id.strip_edges().to_lower()
	var first := not _inventories.has(actor)
	super.ensure_player(logical_player_id)
	if first and _earth_pack() and _inventories.has(actor):
		# Only the first join creates equipment. Reconnects keep player choices.
		var shovel := "item/player/%s/shovel" % actor
		_items[shovel] = {"item_id":shovel, "definition_id":"item/grip/shovel", "quantity":1,
			"location":{"kind":"INVENTORY","player_id":actor}, "mounted":false}
		_add_to_inventory(actor, shovel)
		_write_slot(actor, "hotbar", 0, shovel)
		_write_slot(actor, "hotbar", 2, "item/player/%s/p5-mining-tool" % actor)
		_select_hotbar(actor, 0)

	if _earth_pack() and _inventories.has(actor) and (first or _items.has("item/player/%s/p5-mining-tool" % actor) or _inventories[actor].get("pick_destroyed",false)):
		_seed_axe(actor)


func _seed_axe(actor: String) -> void:
	var id := "item/player/%s/axe" % actor
	if _items.has(id) or _inventories[actor].get("axe_issued",false):
		return
	var slot := 1
	var area := "hotbar"
	if _occupant(actor,area,slot) != "":
		area = "player"
		slot = 0
		while slot < _inventory_capacity(actor) and _occupant(actor,area,slot) != "":
			slot += 1
		if slot == _inventory_capacity(actor):
			return
	_note_r31bp1_state_change()
	_inventories[actor]["axe_issued"] = true
	_items[id] = {"item_id":id,"definition_id":"item/tool/axe","quantity":1,
		"location":{"kind":"INVENTORY","player_id":actor},"mounted":false}
	_add_to_inventory(actor,id)
	_write_slot(actor,area,slot,id)


func earth_axe_selected(actor: String) -> bool:
	return _items.get(_selected_id(actor), {}).get("definition_id") == "item/tool/axe"


func earth_pick_selected(actor: String) -> bool:
	return _items.get(_selected_id(actor), {}).get("definition_id") == MINING_TOOL_DEFINITION_ID

# P5 equipment is only valid while the item belongs to its wearer.
# M4 calls this hook after all checks, before publishing a successful release.
func _remove_from_inventory(actor: String, id: String) -> void:
	if _earth_pack() and _items.has(id) and _items[id].get("equipment", {}).get("player_id") == actor:
		_items[id].erase("equipment")
	super._remove_from_inventory(actor, id)

func _selected_id(actor: String) -> String:
	var inventory: Dictionary = _inventories.get(actor, {})
	var bar: Array = inventory.get("hotbar", [])
	var index := int(inventory.get("selected_hotbar_index", 0))
	return bar[index] if index >= 0 and index < bar.size() else ""

func _free_key(actor: String) -> int:
	var inv: Dictionary = _inventories[actor]
	var bar: Array = inv.hotbar
	var index := int(inv.selected_hotbar_index)
	if index >= 0 and index < bar.size() and bar[index] == "":
		return index
	if bar.size() < _hotbar_size():
		# Missing trailing keys from a previous UI version are available too.
		return bar.size()
	return bar.find("")

func _valid_slot(kind: String, index: Variant) -> bool:
	if kind not in ["hotbar", "player"] or typeof(index) not in [TYPE_FLOAT, TYPE_INT]:
		return false
	var capacity := _hotbar_size() if kind == "hotbar" else 2147483647
	return is_finite(index) and index >= 0 and index < capacity and int(index) == index

func _occupant(actor: String, kind: String, index: int) -> String:
	if kind == "player":
		return _inventory_slot_occupant(actor, index)
	var bar: Array = _inventories[actor].hotbar
	return bar[index] if index >= 0 and index < bar.size() else ""

func _write_slot(actor: String, kind: String, index: int, id: String) -> void:
	if kind == "hotbar":
		var bar: Array = _inventories[actor].hotbar
		while bar.size() < _hotbar_size():
			bar.append("")
		bar[index] = id
		if not id.is_empty():
			_items[id].location.erase("slot_index")
	elif not id.is_empty():
		_items[id].location["slot_index"] = index

func _move_slot(actor: String, payload: Dictionary) -> Dictionary:
	# Compare both endpoints before writing either one. An unrelated update
	# (e.g. another player's pickup) does not invalidate a drag.
	for field in ["source", "target", "item_id", "expected"]:
		if typeof(payload.get(field)) != TYPE_STRING:
			return _failure("INVALID_SLOT_REQUEST")
	if not _valid_slot(payload.source, payload.get("from_index")) or not _valid_slot(payload.target, payload.get("to_index")):
		return _failure("INVALID_SLOT_INDEX")
	var id: String = payload.item_id
	var other: String = payload.expected
	if id.is_empty() or id == other or not _owned_item(actor, id).success:
		return _failure("PLAYER_PERMISSION_DENIED")
	if not other.is_empty() and not _owned_item(actor, other).success:
		return _failure("PLAYER_PERMISSION_DENIED")
	if payload.target == "player" and payload.to_index >= _inventory_capacity(actor):
		return _failure("INVALID_INVENTORY_SLOT")
	if (_occupant(actor, payload.source, int(payload.from_index)) != id
			or _occupant(actor, payload.target, int(payload.to_index)) != other):
		return _failure("INVENTORY_SLOT_CHANGED")
	_write_slot(actor, payload.source, int(payload.from_index), other)
	_write_slot(actor, payload.target, int(payload.to_index), id)
	return _success({"item_id": id, "displaced_item_id": other})

func _validate_pack_slots(snapshot: Dictionary) -> Dictionary:
	var rows := {}
	for item in snapshot.items:
		rows[item.item_id] = item
	for inv in snapshot.inventories.values():
		var occupied := {}
		for id in inv.inventory:
			var loc: Dictionary = rows[id].location
			if id in inv.hotbar:
				if loc.has("slot_index"):
					return _failure("DUPLICATE_EARTH_ITEM_SLOT")
				continue
			var index = loc.get("slot_index")
			if not _valid_slot("player", index) or index >= inv.get("pack_capacity", 64) or occupied.has(int(index)):
				return _failure("INVALID_EARTH_PACK_SLOT")
			occupied[int(index)] = true
	return _success()
