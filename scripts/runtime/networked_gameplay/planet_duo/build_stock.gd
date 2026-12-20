extends "res://scripts/runtime/networked_gameplay/planet_duo/relay_workshop.gd"

const Rules = preload("res://scripts/runtime/networked_gameplay/planet_duo/build_rules.gd")
const MATERIALS := 36


func setup(players: Array, items_per_player: int = 1) -> bool:
	if not super.setup(players, items_per_player):
		return false
	# Keep the starting crates off the shared wall sockets at the two piers.
	for entry in loose.values():
		if entry.anchor.x == -5.0 or entry.anchor.x == 23.0:
			entry.anchor.x += 1.7 * signf(9.0-entry.anchor.x)
			entry.anchor.y += 0.28 * signf(entry.anchor.y)
	for p in players:
		for i in range(START, MATERIALS):
			bags[p].scrap.append(_raw())
	return true


func projections(store: Dictionary, ship_x: float) -> Array:
	var rows := super.projections(store, ship_x)
	if is_same(store, walls):
		for row in rows:
			row.plan = walls[row.id].plan
			row.kind = row.plan.piece
	return rows


# The single-panel shortcut in R5 does not carry a grid address.
func _apply(p: String, kind: String, pos: Vector2, deck: bool, ship_x: float,
		partner: String, distance: float) -> Dictionary:
	if kind in ["build", "remove"]:
		return _result(false, "Укажите деталь")
	return super._apply(p,kind,pos,deck,ship_x,partner,distance)


func construct(p: String, kind: String, op: String, spec: Dictionary, pos: Vector2,
		deck: bool, ship_x: float, bodies: Array) -> Dictionary:
	if not bags.has(p) or op.is_empty() or not pos.is_finite() or kind not in ["build", "remove"]:
		return _result(false, "Недопустимая команда")
	if receipts.has(op):
		var prior: Dictionary = receipts[op]
		if prior.p != p or prior.kind != kind or prior.get("spec") != spec:
			return _result(false, "Команда уже использована")
		var copy: Dictionary = prior.result.duplicate()
		copy.replay = true
		return copy
	var result := _construct(p, kind, spec, pos, deck, ship_x, bodies)
	receipts[op] = {"p":p, "kind":kind, "spec":spec.duplicate(true), "result":result}
	if result.ok:
		public_revision += 1
		bags[p].change += 1
	return result


func _construct(p: String, kind: String, spec: Dictionary, pos: Vector2,
		deck: bool, ship_x: float, bodies: Array) -> Dictionary:
	var rows := projections(walls, ship_x)
	var b: Dictionary = bags[p]
	if kind == "remove":
		var id = spec.get("id")
		if not id is int or not walls.has(id):
			return _result(false, "Наведите на деталь")
		var row: Dictionary = walls[id]
		if row.deck != deck or pos.distance_to(_world(row, ship_x)) > Rules.REACH:
			return _result(false, "Подойдите к детали")
		if not Rules.can_remove(row.plan, rows, id):
			return _result(false, "Сначала снимите крышу")
		b.kit.append(row.item)
		walls.erase(id)
		return _result(true, "Комплект возвращён", id)
	var problem := Rules.check(spec, rows, pos, deck, ship_x, bodies)
	if problem != "":
		return _result(false, problem)
	# Craft and install as one mutation, only after all spatial checks.
	if b.kit.is_empty():
		var craft := _apply(p, "craft", pos, deck, ship_x, "", INF)
		if not craft.ok:
			return craft
	var item: Dictionary = b.kit.pop_back()
	_place(walls, item, Rules.centre(spec, ship_x), deck, ship_x)
	walls[item.id].plan = spec.duplicate()
	return _result(true, "Установлено · " + Rules.LABELS[Rules.PARTS.find(spec.piece)], item.id)


func audit() -> bool:
	if not super.audit():
		return false
	var rows := projections(walls, 0)
	var occupied := {}
	for row in rows:
		var plan: Dictionary = row.plan
		if not Rules.valid(plan) or Rules.centre(plan, 0) != row.pos or plan.deck != row.deck:
			return false
		if plan.piece == "roof" and not Rules.supported(plan, rows):
			return false
		var key := [plan.deck, Rules.anchor(plan), "edge" if Rules.upright(plan) else plan.piece]
		if occupied.has(key):
			return false
		occupied[key] = true
	return true
