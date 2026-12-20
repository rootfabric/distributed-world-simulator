extends "res://scripts/runtime/networked_gameplay/planet_duo/relay_stock.gd"

# Materials live in the session. Two unique raw parts form a kit. Installation,
# removal, hand-off and dropping preserve both source IDs and the kit ID.
const START := 6
const RANGE_M := 1.55
var bags := {}
var loose := {}
var walls := {}
var receipts := {}
var serial := 0
var units := 0
var placement_order := 0


func setup(players: Array, items_per_player: int = 1) -> bool:
	if not super.setup(players, items_per_player):
		return false
	for p in players:
		bags[p] = {"scrap": [], "kit": [], "change": 0}
		for i in START:
			bags[p].scrap.append(_raw())
	for x in [-9.8, -5.0, 23.0, 27.8]:
		for z in [-2.0, 2.0]:
			_place(loose, _raw(), Vector2(x,z), false, 0.0)
	return true


func _raw() -> Dictionary:
	serial += 1
	units += 1
	return {"id": serial, "kind": "scrap", "parts": PackedInt32Array([units])}


func cargo_for(p: String) -> String:
	return STAGES[_steps[p]]


func bag_count(p: String) -> int:
	return _bags[p].item_ids.size() + bags[p].scrap.size() + bags[p].kit.size()


func rev_for(p: String) -> int:
	return _round * STAGES.size() + _steps[p]


func cell_for(p: String) -> int:
	return _cells[p]


func snapshot(p: String) -> Dictionary:
	var state := super.snapshot(p)
	if not state.is_empty():
		var b: Dictionary = bags[p]
		# Send compact, detached manifests. A kit retains both original unit IDs.
		var pieces := PackedInt32Array()
		var kits := []
		for piece in b.scrap:
			pieces.append(piece.id)
		for kit in b.kit:
			kits.append(Vector3i(kit.id,kit.parts[0],kit.parts[1]))
		state.materials = pieces
		state.bundles = kits
		state.change = b.change
	return state


func _place(store: Dictionary, item: Dictionary, pos: Vector2, deck: bool, ship_x: float) -> void:
	placement_order += 1
	store[item.id] = {"item":item, "order":placement_order, "deck":deck, "anchor":pos - Vector2(ship_x if deck else 0.0,0)}


func _world(entry: Dictionary, ship_x: float) -> Vector2:
	return entry.anchor + Vector2(ship_x if entry.deck else 0.0, 0)


func _closest(store: Dictionary, pos: Vector2, ship_x: float, reach: float) -> int:
	var picked := 0
	for id in store:
		var distance := pos.distance_to(_world(store[id], ship_x))
		if distance <= reach:
			picked = id
			reach = distance
	return picked


func projections(store: Dictionary, ship_x: float) -> Array:
	var rows := []
	for entry in store.values():
		rows.append({"id":entry.item.id, "kind":"wall" if store == walls else entry.item.kind,
			"pos":_world(entry,ship_x), "deck":entry.deck})
	return rows


func _result(ok: bool, label: String, id := 0) -> Dictionary:
	return {"ok":ok, "notice":label, "id":id, "replay":false}


func act(p: String, kind: String, op: String, pos: Vector2, deck: bool, ship_x: float,
		partner: String = "", distance: float = INF) -> Dictionary:
	if not bags.has(p) or not pos.is_finite() or op.is_empty() or op.length() > 96:
		return _result(false,"Недопустимая команда")
	if receipts.has(op):
		var prior: Dictionary = receipts[op]
		if prior.p != p or prior.kind != kind or prior.partner != partner:
			return _result(false,"Команда уже использована")
		var copy: Dictionary = prior.result.duplicate()
		copy.replay = true
		return copy
	var result := _apply(p,kind,pos,deck,ship_x,partner,distance)
	receipts[op] = {"p":p,"partner":partner,"kind":kind,"result":result.duplicate()}
	if result.ok:
		if kind in ["handle", "build", "remove"]:
			public_revision += 1
		bags[p].change += 1
	return result


func _apply(p: String, kind: String, pos: Vector2, deck: bool, ship_x: float,
		partner: String, distance: float) -> Dictionary:
	var b: Dictionary = bags[p]
	var preferred: Array = b.kit if not b.kit.is_empty() else b.scrap
	var item: Dictionary
	match kind:
		"craft":
			if b.scrap.size() < 2:
				return _result(false,"Нужно два материала")
			var parts: PackedInt32Array = b.scrap.pop_back().parts.duplicate()
			parts.append_array(b.scrap.pop_back().parts)
			serial += 1
			b.kit.append({"id":serial, "kind":"kit", "parts":parts})
			return _result(true,"Собран комплект",serial)
		"give":
			if not bags.has(partner) or p == partner or not is_finite(distance) or distance > 3.0:
				return _result(false,"Подойдите к напарнику")
			if preferred.is_empty():
				return _result(false,"Рюкзак пуст")
			item = preferred.pop_back()
			bags[partner][item.kind].append(item)
			bags[partner].change += 1
			return _result(true,"Передано " + partner,item.id)
		"handle":
			var id := _closest(loose,pos,ship_x,RANGE_M)
			if id > 0:
				item = loose[id].item
				b[item.kind].append(item)
				loose.erase(id)
				return _result(true,"Предмет поднят",id)
			if preferred.is_empty():
				return _result(false,"Нечего положить")
			item = preferred.pop_back()
			_place(loose,item,pos,deck,ship_x)
			return _result(true,"Предмет на земле" if not deck else "Груз на борту",item.id)
		"build":
			if b.kit.is_empty():
				return _result(false,"Сначала соберите комплект · C")
			var site := Vector2(pos.x, clampf(pos.y-0.85,-2.2,2.2))
			if _closest(walls,site,ship_x,1.0) != 0:
				return _result(false,"Место занято")
			item = b.kit.pop_back()
			_place(walls,item,site,deck,ship_x)
			return _result(true,"Панель установлена",item.id)
		"remove":
			var id := _closest(walls,pos,ship_x,RANGE_M)
			if id == 0:
				return _result(false,"Подойдите к панели")
			b.kit.append(walls[id].item)
			walls.erase(id)
			return _result(true,"Комплект возвращён",id)
	return _result(false,"Нет такого действия")


func _contained_items() -> Array:
	return []


func audit() -> bool:
	if not super.audit():
		return false
	var seen := {}
	var used := {}
	var all_items := _contained_items()
	for b in bags.values():
		all_items.append_array(b.scrap)
		all_items.append_array(b.kit)
	for store in [walls,loose]:
		for row in store.values():
			all_items.append(row.item)
	for item in all_items:
		if used.has(item.id) or item.parts.size() != (2 if item.kind == "kit" else 1):
			return false
		used[item.id] = true
		for token in item.parts:
			if seen.has(token) or token < 1 or token > units:
				return false
			seen[token] = true
	return seen.size() == units
