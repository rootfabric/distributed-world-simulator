extends "res://scripts/runtime/networked_gameplay/planet_duo/build_stock.gd"

const Physics = preload("res://scripts/research/fabric_planet/depot_model.gd")
const DISTANCE := 3.0
const BIN_OFFSET := Vector2(0.47,-0.48)
const BATCH := 5
const BOX_LIMIT := 80
const BARREL_LIMIT := 200
var physics := Physics.new()
var platforms := {}
var contacts := {}
var revision := 0


func setup(players: Array, items_per_player: int = 1) -> bool:
	return physics.setup() and super.setup(players, items_per_player)


func _touch(s: Dictionary) -> void:
	revision += 1
	s.revision = revision


func _contained_items() -> Array:
	var result := []
	for s in platforms.values():
		result.append_array(s.items)
		if not s.brace.is_empty():
			result.append(s.brace)
	return result


func audit() -> bool:
	if not super.audit():
		return false
	for id in walls:
		if (walls[id].plan.piece == "floor") != platforms.has(id):
			return false
	for id in platforms:
		var s: Dictionary = platforms[id]
		if not walls.has(id) or s.container not in ["box","barrel"] or (
				s.damage < 0 or s.damage > Physics.FAILURE_TICKS):
			return false
		if s.litres < 0 or s.litres > BARREL_LIMIT or s.items.size() > BOX_LIMIT:
			return false
		if (s.container == "box" and s.litres != 0) or (s.container == "barrel" and not s.items.is_empty()):
			return false
		if not s.brace.is_empty() and s.brace.kind != "kit":
			return false
		for item in s.items:
			if item.kind != "scrap":
				return false
	return true


func projections(store: Dictionary, ship_x: float) -> Array:
	var rows := super.projections(store, ship_x)
	if is_same(store, walls):
		for row in rows:
			if platforms.has(row.id):
				row.depot = platforms[row.id].report.duplicate()
	return rows


# Only the committed owner of each player contributes. Coordinates of a
# passenger belong to the ship transform of their own committed step.
func sample(routes: Dictionary, peers: Dictionary) -> void:
	contacts.clear()
	for p in routes:
		if peers.has(p):
			var r: Dictionary = routes[p]
			var deck: bool = r.owner == "C"
			var pos: Vector2 = r.state.pos - Vector2(r.state.ship_x if deck else 0.0, 0)
			contacts[p] = [deck, Rules.tile(pos)]


func _carried_kg(p: String) -> float:
	return Physics.carried_kg(bags[p], snapshot(p).count)


func _external(id: int) -> Vector2:
	var w: Dictionary = walls[id]
	var key := [w.deck, w.plan.cell]
	var kg := Vector2.ZERO
	for p in contacts:
		if contacts[p] == key:
			kg.x += Physics.PERSON_KG + _carried_kg(p)
	for row in loose.values():
		if row.deck == w.deck and Rules.tile(row.anchor) == w.plan.cell:
			kg.y += Physics.item_kg(row.item)
	return kg


func advance_platforms() -> Array:
	var failures := []
	for id in platforms:
		var s: Dictionary = platforms[id]
		var kg := _external(id)
		var before: int = s.breaks
		var previous: Dictionary = s.report
		s.report = physics.step(s, kg.x, kg.y)
		if s.breaks != before:
			_touch(s)
			s.report.revision = s.revision
			failures.append(id)
		# Item revision fences player commands. Publication also advances on
		# passive physical changes, including the very last tick of damage.
		if previous != s.report:
			public_revision += 1
	return failures


func _empty(s: Dictionary) -> bool:
	return s.items.is_empty() and s.litres == 0


func _construct(p: String, kind: String, spec: Dictionary, pos: Vector2,
		deck: bool, ship_x: float, bodies: Array) -> Dictionary:
	if kind == "build" and spec.has("task"):
		return _operate(p, spec, pos, deck, ship_x)
	var id = spec.get("id")
	if kind == "remove" and spec.has("revision") and (not id is int or not platforms.has(id)):
		return _result(false, "Помост уже снят")
	if kind == "remove" and id is int and platforms.has(id):
		var s: Dictionary = platforms[id]
		if not spec.get("revision") is int or spec.revision != s.revision:
			return _result(false, "Помост изменился")
		if s.damage > 0 or not _empty(s) or not _external(id).is_zero_approx():
			return _result(false, "Освободите и почините помост")
	var result := super._construct(p, kind, spec, pos, deck, ship_x, bodies)
	if not result.ok:
		return result
	id = result.id
	if kind == "remove" and platforms.has(id):
		var brace: Dictionary = platforms[id].brace
		if not brace.is_empty():
			bags[p].kit.append(brace)
		platforms.erase(id)
		revision += 1
	elif kind == "build" and spec.piece == "floor":
		var fresh := {"container":"box","items":[], "litres":0,"brace":{},
			"damage":0,"breaks":0,"repairs":0,"report":{}}
		_touch(fresh)
		platforms[id] = fresh
	return result


func _operate(p: String, spec: Dictionary, pos: Vector2, deck: bool, ship_x: float) -> Dictionary:
	if spec.size() != 3 or not spec.get("id") is int or not platforms.has(spec.id) or (
			not spec.get("revision") is int or not spec.task is String):
		return _result(false, "Выберите помост")
	var id: int = spec.id
	var s: Dictionary = platforms[id]
	if spec.revision != s.revision:
		return _result(false, "Помост изменился")
	if walls[id].deck != deck or pos.distance_to(_world(walls[id], ship_x)) > DISTANCE:
		return _result(false, "Подойдите к помосту")
	var b: Dictionary = bags[p]
	match spec.task:
		"switch":
			if not _empty(s) or s.damage >= Physics.FAILURE_TICKS:
				return _result(false, "Нужен пустой целый контейнер")
			s.container = "barrel" if s.container == "box" else "box"
		"put":
			if s.damage >= Physics.FAILURE_TICKS:
				return _result(false, "Помост сломан")
			if s.container == "barrel":
				if s.litres >= BARREL_LIMIT:
					return _result(false, "Бочка полна")
				s.litres += 10
			else:
				var n := mini(BATCH, mini(b.scrap.size(), BOX_LIMIT - s.items.size()))
				if n == 0:
					return _result(false, "Нет материалов или места")
				for i in n:
					s.items.append(b.scrap.pop_back())
		"take":
			if _empty(s):
				return _result(false, "Уже пусто")
			if s.container == "barrel":
				s.litres -= 10
			else:
				for i in mini(BATCH, s.items.size()):
					b.scrap.append(s.items.pop_back())
		"brace":
			if not s.brace.is_empty():
				return _result(false, "Уже усилен")
			if b.kit.is_empty() and not _apply(p, "craft", pos, deck, ship_x, "", INF).ok:
				return _result(false, "Нужен комплект или два материала")
			s.brace = b.kit.pop_back()
		"repair":
			if s.damage == 0:
				return _result(false, "Помост исправен")
			if not _empty(s) or not _external(id).is_zero_approx():
				return _result(false, "Разгрузите помост и сойдите с него")
			s.damage = 0
			s.repairs += 1
		_:
			return _result(false, "Неизвестная операция")
	_touch(s)
	return _result(true, "Помост №%d" % id, id)
