extends RefCounted

# One authoritative Item Graph + construct. Only detached scalar projections
# cross the wire, and the server chooses the part from the caller's own bag.
const Factory = preload("res://scripts/items/services/item_domain_factory.gd")
const Definition = preload("res://scripts/items/domain/item_definition.gd")
const Item = preload("res://scripts/items/domain/item_instance.gd")
const Bag = preload("res://scripts/containers/container_state.gd")
const Relations = preload("res://scripts/items/domain/item_relations.gd")
const Aggregate = preload("res://scripts/construction/domain/construct_aggregate.gd")
const Part = preload("res://scripts/construction/contracts/construction_part_record.gd")
const Store = preload("res://scripts/construction/authoritative/construction_construct_store.gd")
const ConstructMutation = preload("res://scripts/construction/item_graph/construction_construct_mutation.gd")
const ItemMutation = preload("res://scripts/construction/item_graph/construction_item_mutation.gd")
const ItemProjection = preload("res://scripts/construction/item_graph/construction_item_projection.gd")
const Plan = preload("res://scripts/construction/item_graph/construction_item_transaction_plan.gd")
const Bridge = preload("res://scripts/construction/authoritative/construction_m0_transaction_bridge.gd")
const Authority = preload("res://scripts/construction/authoritative/authoritative_construction_item_graph_adapter.gd")

const SITE := "construct/duo/outpost"
const ROOT_ID := "item/00000000-0000-4000-8000-000000000000"

var _domain := {}
var _authority := Authority.new()
var _bags := {}
var _receipts := {}
var _ready := false


func setup(players: Array) -> bool:
	if not _domain.is_empty() or players.is_empty():
		return false
	_domain = Factory.create()
	for kind in ["construct_root", "panel"]:
		_domain.items.register_definition(Definition.new({
			"id": kind, "display_name": kind, "max_stack": 1,
			"unit_mass_kg": 5.0, "external_volume_l": 4.0, "tags": ["construction_part"],
		}))
	for p in players:
		if not p is String or p.is_empty() or _bags.has(p):
			return false
		var bag_id := "container/duo/%d" % _bags.size()
		var bag := Bag.new({
			"container_id": bag_id, "owner_kind": "ACTOR", "owner_id": p,
			"storage_mode": Bag.STORAGE_SLOTS, "slot_count": 2,
			"maximum_mass_kg": 20.0, "maximum_volume_l": 20.0,
		})
		if not _domain.containers.add_container(bag):
			return false
		for slot in range(2):
			var id := "item/00000000-0000-4000-8000-%012d" % (_bags.size() * 2 + slot + 1)
			var item := Item.new({
				"instance_id": id, "definition_id": "panel", "display_name": "Panel",
				"quantity": 1, "relation": Relations.container(bag_id, slot),
			})
			if not _domain.items.add_item(item):
				return false
			bag.item_ids.append(id)
			bag.slot_assignments[slot] = id
		_bags[p] = bag_id
	var root := Item.new({
		"instance_id": ROOT_ID, "definition_id": "construct_root",
		"display_name": "Outpost", "quantity": 1, "relation": Relations.world(Transform3D.IDENTITY),
		"components": {"construction_root": {
			"schema": "planet_simulator.construction_root_component.v1", "construct_id": SITE}},
	})
	var aggregate := Aggregate.new()
	if not _domain.items.add_item(root) or not aggregate.setup(SITE, ROOT_ID).success:
		return false
	var store := Store.new()
	var create := ConstructMutation.create(ConstructMutation.OP_CREATE, SITE, {}, aggregate.export_snapshot())
	if not store.apply_mutation(create).success:
		return false
	var bridge := Bridge.new()
	var path := "res://artifacts/duo-world-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()]
	if not bridge.setup(ProjectSettings.globalize_path(path)).success:
		return false
	var result := _authority.setup(_domain.items, _domain.containers, _domain.validator,
			_domain.mass, _domain.operations, store, bridge, "authority/duo", 1, 0, 0, 0, {SITE: 1})
	_ready = result.success
	return _ready


func snapshot(p: String) -> Dictionary:
	if not _ready or not _bags.has(p):
		return {}
	var ids: Array = _domain.containers.get_container(_bags[p]).item_ids.duplicate()
	var site := _authority.get_construct_snapshot(SITE)
	var attached := []
	for part in site.parts:
		attached.append(part.item_instance_id)
	return {"count": ids.size(), "item_ids": ids, "parts": attached.size(),
		"revision": site.state_revision, "attached_ids": attached}


func build(p: String, op_id: String) -> Dictionary:
	if not _ready or not _bags.has(p) or op_id.strip_edges().is_empty() or op_id.length() > 128:
		return {"ok": false, "error": "INVALID_REQUEST"}
	if _receipts.has(op_id):
		var previous: Dictionary = _receipts[op_id]
		if previous.player != p:
			return {"ok": false, "error": "OPERATION_OWNER_MISMATCH"}
		return {"ok": true, "replay": true, "item_id": previous.item_id, "revision": previous.revision}
	var bag = _domain.containers.get_container(_bags[p])
	if bag.owner_id != p or bag.item_ids.is_empty():
		return {"ok": false, "error": "NO_PANEL"}
	var id: String = bag.item_ids[0]
	var before := _authority.get_item_projection(id)
	if before.get("relation", {}).get("container_id") != bag.container_id:
		return {"ok": false, "error": "INVALID_MEMBERSHIP"}
	var old := _authority.get_construct_snapshot(SITE)
	var next := Aggregate.new()
	if not next.load_snapshot(old).success:
		return {"ok": false, "error": "INVALID_SITE"}
	var index: int = old.parts.size()
	var part_id := "part/duo/panel-%d" % index
	var part := Part.create(part_id, id, "PANEL", "wall", 5.0, [float(index), 0.0, 0.0])
	var token := op_id.sha256_text()
	var operation := "operation/duo/" + token
	if not next.add_part(operation, next.state_revision, part).success:
		return {"ok": false, "error": "PART_REJECTED"}
	var after := before.duplicate(true)
	after.relation = ItemProjection.attachment_relation(SITE, ROOT_ID, part_id)
	after.revision += 1
	var move := ItemMutation.create(ItemMutation.OP_UPDATE, ItemMutation.PURPOSE_ATTACH_PART, id, before, after)
	var update := ConstructMutation.create(ConstructMutation.OP_UPDATE, SITE, old, next.export_snapshot())
	var plan := Plan.create("plan/duo/" + token, operation, Plan.COMMAND_ADVANCE_STAGE, update, [move])
	var result := _authority.apply_plan(plan)
	if not result.success:
		return {"ok": false, "error": result.error_code}
	_receipts[op_id] = {"player": p, "item_id": id, "revision": next.state_revision}
	return {"ok": true, "replay": false, "item_id": id, "revision": next.state_revision}
