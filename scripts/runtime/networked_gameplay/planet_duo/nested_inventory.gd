extends RefCounted

# The gateway owns the Item Graph for one session. On the wire panels use
# contiguous integer handles, while the registry keeps their full identities.
const Factory = preload("res://scripts/items/services/item_domain_factory.gd")
const Definition = preload("res://scripts/items/domain/item_definition.gd")
const Item = preload("res://scripts/items/domain/item_instance.gd")
const Bag = preload("res://scripts/containers/container_state.gd")
const Relations = preload("res://scripts/items/domain/item_relations.gd")
const Aggregate = preload("res://scripts/construction/domain/construct_aggregate.gd")
const Part = preload("res://scripts/construction/contracts/construction_part_record.gd")

const SITE := "construct/nested/outpost"
const WALL_LIMIT := 4
const ITEM_FORMAT := "item/00000000-0000-4000-8000-%012d"

var _domain := {}
var _wall := Aggregate.new()
var _bags := {}
var _cache := {}
var _receipts := {}
var _panels := PackedInt32Array()
var _total := 0


func setup(players: Array, per_player: int) -> bool:
	if not _domain.is_empty() or players.is_empty() or players.size() > 100:
		return false
	if per_player < 1 or per_player > 500:
		return false
	var roster := {}
	for p in players:
		if not p is String or p.strip_edges().is_empty() or roster.has(p):
			return false
		roster[p] = true
	_domain = Factory.create()
	for kind in ["construct_root", "panel"]:
		_domain.items.register_definition(Definition.new({
			"id": kind, "display_name": kind, "max_stack": 1, "unit_mass_kg": 5.0,
			"external_volume_l": 4.0, "tags": ["construction_part"],
		}))
	var root := Item.new({
		"instance_id": ITEM_FORMAT % 0, "definition_id": "construct_root",
		"display_name": "Wall", "relation": Relations.world(Transform3D.IDENTITY),
		"components": {"construction_root": {
			"schema": "planet_simulator.construction_root_component.v1", "construct_id": SITE}},
	})
	if not _domain.items.add_item(root) or not _wall.setup(SITE, root.instance_id).success:
		return false
	var id := 0
	for p in players:
		var bag := Bag.new({"container_id": "container/nested/%d" % _bags.size(),
				"owner_kind": "ACTOR", "owner_id": p, "storage_mode": Bag.STORAGE_BULK})
		if not _domain.containers.add_container(bag):
			return false
		var relation := Relations.container(bag.container_id)
		for _slot in range(per_player):
			id += 1
			var panel := Item.new({"instance_id": ITEM_FORMAT % id, "definition_id": "panel",
					"display_name": "Panel", "relation": relation})
			if not _domain.items.add_item(panel):
				return false
			bag.item_ids.append(panel.instance_id)
		_bags[p] = bag
	_total = id
	return true


func _ids(p: String) -> PackedInt32Array:
	var bag: Bag = _bags[p]
	if not _cache.has(p) or _cache[p].revision != bag.revision:
		var ids := PackedInt32Array()
		for full_id in bag.item_ids:
			ids.append(int(full_id.right(12)))
		_cache[p] = {"revision": bag.revision, "ids": ids}
	return _cache[p].ids


func snapshot(p: String) -> Dictionary:
	if _total == 0 or not _bags.has(p):
		return {}
	var ids := _ids(p)
	return {"count": ids.size(), "ids": ids.duplicate(), "revision": _bags[p].revision}


func attached() -> PackedInt32Array:
	return _panels.duplicate()


func give(p: String, target: String, operation: String) -> Dictionary:
	if target == p or not _bags.has(target):
		return _reject("INVALID_TARGET")
	return _move(p, target, operation)


func build(p: String, operation: String) -> Dictionary:
	return _move(p, "", operation)


func _reject(code: String) -> Dictionary:
	return {"ok": false, "replay": false, "item": 0, "error": code}


func _move(p: String, target: String, operation: String) -> Dictionary:
	if _total == 0 or not _bags.has(p) or operation.strip_edges().is_empty() or operation.length() > 128:
		return _reject("INVALID_REQUEST")
	if _receipts.has(operation):
		var receipt: Dictionary = _receipts[operation]
		if receipt.sender != p or receipt.target != target:
			return _reject("OPERATION_CONFLICT")
		return {"ok": true, "replay": true, "item": receipt.item}
	var bag: Bag = _bags[p]
	if bag.item_ids.is_empty():
		return _reject("EMPTY_INVENTORY")
	var item = _domain.items.get_item(bag.item_ids.back())
	if item == null or item.relation.get("container_id") != bag.container_id:
		return _reject("INVALID_MEMBERSHIP")
	var id := int(item.instance_id.right(12))
	var op := "operation/nested/" + operation.sha256_text()
	var relation: Dictionary
	var candidate: Aggregate
	if target.is_empty():
		if _panels.size() >= WALL_LIMIT:
			return _reject("WALL_FULL")
		# Stage the geometry first. Publish it only after Item Graph commits.
		candidate = Aggregate.new()
		if not candidate.load_snapshot(_wall.export_snapshot()).success:
			return _reject("INVALID_SITE")
		var slot := _panels.size()
		var part_id := "part/nested/panel-%d" % slot
		var part := Part.create(part_id, item.instance_id, "PANEL", "wall", 5.0,
				[float(slot), 0.0, 0.0])
		if not candidate.add_part(op, candidate.state_revision, part).success:
			return _reject("PART_REJECTED")
		relation = Relations.attachment(SITE, _wall.root_item_instance_id, part_id)
	else:
		relation = Relations.container(_bags[target].container_id)
	var result: Dictionary = _domain.transfer.move_item(item.instance_id, relation, op, item.revision)
	if not result.success:
		return _reject(result.error_code)
	if candidate != null:
		_wall = candidate
		_panels.append(id)
	_receipts[operation] = {"sender": p, "target": target, "item": id}
	return {"ok": true, "replay": false, "item": id}


# Cold path only. Check every identity, including the packed projections,
# rather than assuming that matching counts imply conservation.
func audit() -> bool:
	if _total == 0 or _domain.items.items.size() != _total + 1:
		return false
	if not _domain.validator.validate_graph().success:
		return false
	var seen := PackedByteArray()
	seen.resize(_total + 1)
	var count := 0
	for p in _bags:
		var bag: Bag = _bags[p]
		var ids := _ids(p)
		if bag.owner_id != p or ids.size() != bag.item_ids.size():
			return false
		for i in range(ids.size()):
			var id := ids[i]
			if id < 1 or id > _total or seen[id] or bag.item_ids[i] != ITEM_FORMAT % id:
				return false
			var panel = _domain.items.get_item(bag.item_ids[i])
			if panel.instance_id != bag.item_ids[i] or panel.quantity != 1 or panel.definition_id != "panel":
				return false
			seen[id] = 1
			count += 1
	var parts: Array = _wall.export_snapshot().parts
	if parts.size() != _panels.size() or parts.size() > WALL_LIMIT:
		return false
	for i in range(parts.size()):
		var id := _panels[i]
		if id < 1 or id > _total or seen[id] or parts[i].item_instance_id != ITEM_FORMAT % id:
			return false
		var item = _domain.items.get_item(parts[i].item_instance_id)
		if item == null or item.instance_id != parts[i].item_instance_id or item.quantity != 1 or item.definition_id != "panel":
			return false
		if item.relation != Relations.attachment(SITE, _wall.root_item_instance_id, parts[i].part_id):
			return false
		seen[id] = 1
		count += 1
	return count == _total
