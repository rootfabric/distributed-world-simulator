extends RefCounted
## Integer M4 units: one millilitre of wood or one cell of the hill.
const Catalog = preload("res://scripts/research/surface_cave/material_catalog.gd")
const Parts = preload("res://scripts/research/fabric_planet/workshop_parts.gd")
const WOOD := "item/harvest/wood/"
const MINERAL := "item/harvest/mineral/"
const NAMES := {"oak":"Дуб", "pine":"Сосна", "legacy":"Древесина"}


static func mineral(id: String) -> String:
	return MINERAL + id.trim_prefix("matter/")


static func material(definition: String) -> String:
	return "matter/" + definition.trim_prefix(MINERAL)


static func is_batch(definition: String) -> bool:
	if definition.begins_with(WOOD):
		return NAMES.has(definition.trim_prefix(WOOD))
	return definition.begins_with(MINERAL) and Catalog.TYPES.has(material(definition))


# Stack operations also apply to the unmounted starter supplies. They are
# not harvest receipts and never enter the wood/mineral balance.
static func stackable(definition: String) -> bool:
	return is_batch(definition) or definition in ["item/beacon","item/mount-base","item/ore"]


static func label(definition: String) -> String:
	if definition.begins_with(WOOD):
		return NAMES.get(definition.trim_prefix(WOOD), "")
	return Catalog.TYPES.get(material(definition), {}).get("label", "")


static func density(species: String) -> float:
	return 500.0 if species == "legacy" else Parts.STOCK[species][0]


static func recipes() -> Dictionary:
	var rows := {}
	for species in NAMES:
		rows[WOOD + species] = {"shape":"box", "size":Vector3(0.65,0.19,0.25),
			"kg":density(species) / 1000000.0, "litres":0.001, "material":"wood",
			"color":Color("925529") if species == "oak" else Color("d29b59")}
	for id in Catalog.TYPES:
		var row: Dictionary = Catalog.TYPES[id]
		var tint: Color = row.tint
		tint.a = 1.0
		rows[mineral(id)] = {"shape":"sphere", "size":Vector3.ONE * 0.32,
			"kg":row.density_kg_m3 / 64.0, "litres":1000.0 / 64.0,
			"material":"stone", "color":tint}
	return rows


static func balance(graph, actor: String, prefix: String) -> Dictionary:
	var result := {}
	for id in graph._inventories[actor].inventory:
		var item: Dictionary = graph._items[id]
		var key: String = item.definition_id
		if key.begins_with(prefix) and is_batch(key):
			result[key] = result.get(key, 0) + int(item.quantity)
	return result


# Only called by the terrain/timber authority. No client command accepts a delta.
static func apply_receipt(graph, actor: String, receipt: Dictionary) -> bool:
	if not graph._inventories.has(actor):
		return false
	var inv: Dictionary = graph._inventories[actor]
	var field: String = "harvest_" + receipt.source
	if inv.get(field, "") == receipt.op:
		return true
	var owned := balance(graph, actor, "item/harvest/")
	var ids := {}
	for key in receipt.delta:
		var amount = receipt.delta[key]
		if not is_batch(key) or not amount is int or owned.get(key, 0) + amount < 0:
			return false
		if not owned.has(key) and amount > 0:
			ids[key] = "item/batch/" + receipt.op + "/" + str(ids.size())
			if graph._items.has(ids[key]):
				return false
	for key in receipt.delta:
		var remaining: int = receipt.delta[key]
		for id in inv.inventory.duplicate():
			if remaining == 0:
				break
			var item: Dictionary = graph._items[id]
			if item.definition_id != key:
				continue
			var change := maxi(remaining, -int(item.quantity))
			item.quantity += change
			remaining -= change
			if item.quantity == 0:
				graph._remove_from_inventory(actor,id)
				graph._items.erase(id)
		if remaining > 0:
			var slot: int = graph._first_free_inventory_slot(actor)
			var id: String = ids[key]
			graph._items[id] = {"item_id":id,"definition_id":key,"quantity":remaining,
				"location":{"kind":"INVENTORY","player_id":actor,"slot_index":slot},"mounted":false}
			graph._add_to_inventory(actor,id)
	inv[field] = receipt.op
	graph._revision += 1
	graph._tick += 1
	return true


static func stage(outbox: Dictionary, actor: String, source: String, delta: Dictionary) -> void:
	for id in delta.keys():
		if delta[id] == 0:
			delta.erase(id)
	if not delta.is_empty():
		outbox[actor] = {"source":source, "op":Crypto.new().generate_random_bytes(12).hex_encode(), "delta":delta}
