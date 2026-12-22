extends RefCounted

# An independently addressable warehouse page. Indivisible constructs never
# straddle pages. The spatial lease fences the entire district above this layer.
const Codec = preload("res://scripts/runtime/networked_gameplay/spatial_lab/earth_outpost.gd")
const Store = preload("res://scripts/construction/authoritative/construction_construct_store.gd")
const Mutation = preload("res://scripts/construction/item_graph/construction_construct_mutation.gd")
const Part = preload("res://scripts/construction/contracts/construction_part_record.gd")
const Bond = preload("res://scripts/construction/contracts/construction_bond_record.gd")
const Snapshot = preload("res://scripts/construction/contracts/construct_snapshot.gd")
const OFFSETS := [[0,0,0], [-1,1,0], [1,1,0], [0,1,-1], [0,2,0]]
const ROLES := ["foundation", "wall", "wall", "wall", "roof"]

class Warehouse extends "res://scripts/runtime/networked_gameplay/m4/canonical_multiplayer_item_graph_service.gd":
	func initialize(prefix: String) -> void:
		setup("district/" + prefix, 1)
		_items.clear()
		_mounts.clear()
		_containers.clear()
		for actor in ["a", "b"]:
			ensure_player(actor)

	func place(id: String, kind: String, position: Vector3) -> void:
		_items[id] = _world_item(id, "item/" + kind, 1, position)

static func seed(key: String, page: String) -> Dictionary:
	var graph := Warehouse.new()
	var store := Store.new()
	var prefix := "%s/%s" % [key, page]
	graph.initialize(prefix)
	for n in 10:
		var path := "%s/%d" % [prefix, n]
		var center := Vector3((int(key.left(1))-2)*12 + (n%2)*5 - 2, 0, int(page)*25 + floori(n/2.0)*5)
		var parts := []
		var bonds := []
		for i in 5:
			var id := "%s/%d" % [path, i]
			var offset: Array = OFFSETS[i]
			graph.place("item/" + id, ROLES[i], center + Vector3(offset[0], offset[1], offset[2]))
			parts.append(Part.create("part/" + id, "item/" + id, "PANEL", ROLES[i], 25.0, offset))
			if i > 0:
				bonds.append(Bond.create("bond/" + id, "part/" + path + ("/1" if i == 4 else "/0"),
					"part/" + id, "WELD", 500.0, "DEGRADED" if i == 4 else "INTACT"))
		for i in 10:
			graph.place("item/" + path + "/ore%d" % i, "ore", center + Vector3(-0.9+0.2*i, 0.4, 1.5))
		var building := Snapshot.create("construct/" + path, "item/" + path + "/0", 1,
			"DAMAGED", parts, bonds, {"position": [center.x, center.y, center.z]})
		var applied := store.apply_mutation(Mutation.create(Mutation.OP_CREATE, building.construct_id, {}, building))
		if not applied.success:
			return applied
	return package_page(graph, store, prefix)

static func package_page(graph: Warehouse, store: RefCounted, prefix: String) -> Dictionary:
	var state := {"prefix": prefix, "items": graph.export_durable_state(), "structures": store.to_dict()}
	if state.items.is_empty():
		return {"error": "DISTRICT_SNAPSHOT"}
	return {"success": true, "blob": Codec.pack(state)}

# Both clients independently decode the full page received over ENet.
static func inspect_page(blob: String, prefix: String) -> Dictionary:
	var state := Codec.unpack(blob)
	if state.get("prefix") != prefix or not Store.new().load_dict(state.structures).success:
		return {"error": "DISTRICT_STORE"}
	var graph := Warehouse.new()
	if not graph.restore_durable_state(state.items).success:
		return {"error": "DISTRICT_GRAPH"}
	var items := {}
	var builds := {}
	var bound := {}
	for item in state.items.snapshot.items:
		if items.has(item.item_id) or item.quantity != 1 or not item.item_id.begins_with("item/" + prefix + "/"):
			return {"error": "DISTRICT_ID"}
		items[item.item_id] = item.location.get("player_id", item.location.kind)
	for building in state.structures.constructs:
		if building.parts.size() != 5 or building.bonds.size() != 4 or building.root_item_instance_id != building.parts[0].item_instance_id:
			return {"error": "DISTRICT_STRUCTURE"}
		for part in building.parts:
			if bound.has(part.item_instance_id) or items.get(part.item_instance_id) != "WORLD":
				return {"error": "DISTRICT_PART"}
			bound[part.item_instance_id] = true
		builds[building.construct_id] = [building.state_revision, building.build_state, building.bonds[3].state]
	return {"success": true, "items": items, "buildings": builds, "digest": blob.sha256_text()}

# Pickup into the actor's page-local stock and repair form one proposal.
# Neither detached domain can publish independently if the other rejects.
static func repair(blob: String, prefix: String, actor: String, operation: String, index: int) -> Dictionary:
	var state := Codec.unpack(blob)
	var graph := Warehouse.new()
	var store := Store.new()
	if state.get("prefix") != prefix or not graph.restore_durable_state(state.items).success or not store.load_dict(state.structures).success:
		return {"error": "DISTRICT_RESTORE"}
	var path := "%s/%d" % [prefix, index]
	var id := "construct/" + path
	var before := store.get_snapshot(id)
	if before.is_empty() or before.build_state != "DAMAGED":
		return {"reject": "ALREADY_REPAIRED"}
	var pickup := graph.execute(actor, 1, operation, "item.pickup", {"item_id": "item/" + path + "/ore0"})
	if not pickup.success:
		return {"reject": pickup.error_code}
	var bonds: Array = before.bonds.duplicate(true)
	bonds[3].state = "INTACT"
	var after := Snapshot.create(id, before.root_item_instance_id, int(before.state_revision)+1,
		"OPERATIONAL", before.parts, bonds, before.compiled_facets)
	var result := store.apply_mutation(Mutation.create(Mutation.OP_UPDATE, id, before, after))
	if not result.success:
		return {"error": result.error_code}
	return package_page(graph, store, prefix)
