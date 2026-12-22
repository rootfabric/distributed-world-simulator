extends RefCounted

# One server session. A player's last numeric ID is always their energy cell.
# The other IDs belong to ballast which stays in that player's bag.
const Factory = preload("res://scripts/items/services/item_domain_factory.gd")
const Definition = preload("res://scripts/items/domain/item_definition.gd")
const Item = preload("res://scripts/items/domain/item_instance.gd")
const Bag = preload("res://scripts/containers/container_state.gd")
const Relations = preload("res://scripts/items/domain/item_relations.gd")

const ITEM_FORMAT := "item/00000000-0000-4000-8001-%012d"
const STAGES := ["SOURCE", "HELD", "SECURED", "HELD", "DELIVERED"]

var _domain := {}
var _source := Bag.new({"container_id": "container/relay/station-a"})
var _beacon := Bag.new({"container_id": "container/relay/station-b"})
var _rack := Bag.new({"container_id": "container/relay/ship-rack"})
var _bags := {}
var _cells := {}
var _steps := {}
var _cache := {}
var _receipts := {}
var _per_player := 0
var _round := 0
var public_revision := 0


func setup(players: Array, items_per_player: int = 1) -> bool:
	if not _domain.is_empty() or players.is_empty() or players.size() > 100:
		return false
	if items_per_player < 1 or items_per_player > 500:
		return false
	var roster := {}
	for p in players:
		if not p is String or p.strip_edges().is_empty() or roster.has(p):
			return false
		roster[p] = true
	_domain = Factory.create()
	for kind in ["energy_cell", "ballast"]:
		_domain.items.register_definition(Definition.new({
			"id": kind, "display_name": kind, "max_stack": 1,
			"unit_mass_kg": 1.0, "external_volume_l": 1.0,
		}))
	for store in [_source, _rack, _beacon]:
		if not _domain.containers.add_container(store):
			return false
	for p in players:
		var first := _bags.size() * items_per_player + 1
		var bag := Bag.new({"container_id": "container/relay/bag-%d" % first,
				"owner_kind": "ACTOR", "owner_id": p})
		if not _domain.containers.add_container(bag):
			return false
		_bags[p] = bag
		_cells[p] = first + items_per_player - 1
		_steps[p] = 0
		for id in range(first, first + items_per_player):
			var store := _source if id == _cells[p] else bag
			var kind := "energy_cell" if id == _cells[p] else "ballast"
			var item := Item.new({"instance_id": ITEM_FORMAT % id, "definition_id": kind,
					"display_name": kind, "relation": Relations.container(store.container_id)})
			if not _domain.items.add_item(item):
				return false
			store.item_ids.append(item.instance_id)
	_per_player = items_per_player
	return true


func snapshot(p: String) -> Dictionary:
	if _per_player == 0 or not _bags.has(p):
		return {}
	var bag: Bag = _bags[p]
	if not _cache.has(p) or _cache[p].revision != bag.revision:
		var handles := PackedInt32Array()
		for full_id in bag.item_ids:
			handles.append(int(full_id.right(12)))
		_cache[p] = {"revision": bag.revision, "ids": handles}
	var ids: PackedInt32Array = _cache[p].ids
	var step: int = _steps[p]
	return {"ids": ids.duplicate(), "count": ids.size(), "cell_id": _cells[p],
			"cargo": STAGES[step], "revision": _round * STAGES.size() + step}


func _location(p: String, step: int) -> Bag:
	match STAGES[step]:
		"SOURCE": return _source
		"HELD": return _bags[p]
		"SECURED": return _rack
		_: return _beacon


func _reject(error: String) -> Dictionary:
	return {"ok": false, "replay": false, "error": error}


# The caller authenticates p and checks position and ship phase. Operation
# IDs are session-wide, so a retry can never advance a later HELD or trip.
func advance(p: String, expected: String, op: String) -> Dictionary:
	if _per_player == 0 or not _bags.has(p) or op.strip_edges().is_empty() or op.length() > 128:
		return _reject("INVALID_REQUEST")
	if _receipts.has(op):
		var receipt: Dictionary = _receipts[op]
		if receipt.player != p or receipt.expected != expected:
			return _reject("OPERATION_CONFLICT")
		return {"ok": true, "replay": true}
	var step: int = _steps[p]
	if step == STAGES.size() - 1 or STAGES[step] != expected:
		return _reject("INVALID_STAGE")
	var cell = _domain.items.get_item(ITEM_FORMAT % _cells[p])
	if cell == null or cell.relation.get("container_id") != _location(p, step).container_id:
		return _reject("INVALID_MEMBERSHIP")
	var destination := Relations.container(_location(p, step + 1).container_id)
	var result: Dictionary = _domain.transfer.move_item(cell.instance_id, destination,
			"operation/relay/" + op.sha256_text(), cell.revision)
	if not result.success:
		return _reject(result.error_code)
	_steps[p] = step + 1
	public_revision += 1
	_receipts[op] = {"player": p, "expected": expected}
	return {"ok": true, "replay": false}


func next_round() -> bool:
	if _per_player == 0:
		return false
	for p in _steps:
		if _steps[p] != STAGES.size() - 1:
			return false
	# The ship reverses course. Cells stay in their actual station container.
	var previous := _source
	_source = _beacon
	_beacon = previous
	_round += 1
	public_revision += 1
	for p in _steps:
		_steps[p] = 0
	return true


# Cold path. Validate the packed projection and each individual item's
# assigned location as well as the graph's internal membership invariants.
func audit() -> bool:
	if _per_player == 0 or _domain.items.items.size() != _per_player * _bags.size():
		return false
	if not _domain.validator.validate_graph().success:
		return false
	var id := 0
	for p in _bags:
		var bag: Bag = _bags[p]
		var step: int = _steps[p]
		if bag.owner_id != p or step < 0 or step >= STAGES.size():
			return false
		var state := snapshot(p)
		var location := _location(p, step)
		if state.cell_id != id + _per_player or state.count != _per_player - 1 + int(location == bag):
			return false
		if bag.item_ids.size() != state.count:
			return false
		for slot in range(_per_player):
			id += 1
			var key := ITEM_FORMAT % id
			var item = _domain.items.get_item(key)
			if item == null or item.instance_id != key or item.quantity != 1:
				return false
			var store := location if id == state.cell_id else bag
			var kind := "energy_cell" if id == state.cell_id else "ballast"
			if item.definition_id != kind or item.relation.get("container_id") != store.container_id:
				return false
			if store == bag and (state.ids[slot] != id or bag.item_ids[slot] != key):
				return false
	return true
