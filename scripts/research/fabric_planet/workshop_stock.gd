extends "res://scripts/research/fabric_planet/depot_stock.gd"

const Parts = preload("res://scripts/research/fabric_planet/workshop_parts.gd")
const Hinge = preload("res://scripts/research/fabric_planet/hinge.gd")
var timber := Parts.new()
var sockets := {}


func setup(players: Array, items_per_player: int = 1) -> bool:
	for p in players:
		timber.hands[p] = []
	return super.setup(players, items_per_player)


func _contained_items() -> Array:
	var result := super._contained_items()
	for s in sockets.values():
		result.append_array(s.items)
	return result


func _carried_kg(p: String) -> float:
	var kg := super._carried_kg(p)
	for piece in timber.hands[p]:
		kg += piece.mass
	return kg


func personal_workshop(p: String) -> Dictionary:
	var ready := 0
	var kg := 0.0
	for piece in timber.hands[p]:
		kg += piece.mass
		if piece.length >= 1.18:
			ready += 1
	return {"ready":ready, "wood_kg":kg, "pieces":timber.hands[p].size()}


func audit() -> bool:
	var attached := []
	for id in walls:
		if (not walls[id].deck and walls[id].plan.piece in ["door","wall"]) != sockets.has(id):
			return false
	for id in sockets:
		var s: Dictionary = sockets[id]
		if not walls.has(id) or (s.hinge != null) != (walls[id].plan.piece == "door" and not s.part.is_empty()):
			return false
		if not s.part.is_empty():
			attached.append(s.part)
		elif not s.items.is_empty():
			return false
	return timber.audit(attached) and super.audit()


func report(s: Dictionary) -> Dictionary:
	var out := {"revision":s.revision, "wood":s.part.get("wood","")}
	if s.part.is_empty():
		return out
	var h: Hinge = s.hinge
	if h != null:
		out.merge({"kg":s.part.mass,"angle":h.angle,"speed":h.speed,"stop":h.stop,"locked":h.locked})
	else:
		out.merge(Parts.assembly([{"mass":s.part.mass,"x":0.5},
			{"mass":s.items.size() * Physics.unit_kg(),"x":s.x}], s.fixed))
		out.merge({"fixed":s.fixed, "units":s.items.size(), "x":s.x})
	return out


func projections(store: Dictionary, ship_x: float) -> Array:
	var rows := super.projections(store, ship_x)
	if is_same(store, walls):
		for row in rows:
			if sockets.has(row.id):
				row.joint = report(sockets[row.id])
	return rows


func _construct(p: String, kind: String, spec: Dictionary, pos: Vector2,
		deck: bool, ship_x: float, bodies: Array) -> Dictionary:
	if kind == "build" and spec.has("work"):
		return _work(p, spec, pos, deck, ship_x, bodies)
	var id = spec.get("id")
	if kind == "remove":
		if spec.has("socket") or (id is int and sockets.has(id)):
			if not id is int or not sockets.has(id) or not spec.get("socket") is int or (
					spec.socket != sockets[id].revision):
				return _result(false, "Крепление изменилось")
			if not sockets[id].part.is_empty():
				return _result(false, "Сначала снимите доску")
	elif Rules.valid(spec) and _intersects_leaf(_edges(spec)):
		return _result(false, "Здесь створка")
	var result := super._construct(p, kind, spec, pos, deck, ship_x, bodies)
	if result.ok:
		if kind == "remove":
			sockets.erase(id)
		elif not deck and not spec.has("task") and spec.piece in ["door","wall"]:
			var s := {"part":{}, "items":[], "hinge":null, "fixed":true, "x":0.25}
			_touch(s)
			sockets[result.id] = s
	return result


func _work(p: String, spec: Dictionary, pos: Vector2, deck: bool, ship_x: float, bodies: Array) -> Dictionary:
	if spec.work in ["pine","oak"]:
		if spec.size() != 1 or deck or pos.distance_to(Parts.BENCH) > DISTANCE:
			return _result(false, "Подойдите к верстаку на западе")
		if not timber.saw(p, spec.work):
			return _result(false, "Партия закончилась")
		return _result(true, "Распил · 0,80 + 1,19 м · пропил 1 см")
	var id = spec.get("id")
	if spec.size() != 3 or not id is int or not sockets.has(id) or not spec.get("rev") is int:
		return _result(false, "Нет крепления")
	var s: Dictionary = sockets[id]
	if spec.rev != s.revision or deck or pos.distance_to(walls[id].anchor) > DISTANCE:
		return _result(false, "Проверьте крепление и расстояние")
	var action = spec.work
	if action == "mount":
		if not s.part.is_empty():
			return _result(false, "Уже занято")
		var hand: Array = timber.hands[p]
		for i in range(hand.size()-1,-1,-1):
			if not is_equal_approx(hand[i].length, 1.19):
				continue
			if walls[id].plan.piece == "door":
				var h := Hinge.new(walls[id].anchor, walls[id].plan.turn, hand[i])
				if h.obstructed(0, obstacles(id, bodies, ship_x)):
					return _result(false, "Освободите проём")
				s.hinge = h
			elif _intersects_leaf(_shelf_edges(walls[id].plan)):
				return _result(false, "Здесь створка")
			s.part = hand.pop_at(i)
			_touch(s)
			return _result(true, "Закреплено", id)
		return _result(false, "Нужна доска 1,19 м")
	if s.part.is_empty():
		return _result(false, "Сначала установите доску")
	if action == "detach":
		if not s.items.is_empty() or (s.hinge != null and (s.hinge.locked or s.hinge.speed != 0)):
			return _result(false, "Освободите крепление")
		timber.hands[p].append(s.part)
		s.part = {}
		s.hinge = null
		s.fixed = true
		s.x = 0.25
	elif s.hinge != null:
		var h: Hinge = s.hinge
		if action in ["push","pull"]:
			if not h.push(p, pos, action == "pull"):
				return _result(false, "Проверьте упор и подойдите к ручке")
			# Concurrent efforts refer to the same installation.
			return _result(true, "Усилие на ручке", id)
		if action != "lock" or h.speed != 0 or pos.distance_to(h.point(Hinge.GRIP,h.angle)) > 2.5:
			return _result(false, "Стопор доступен у неподвижной ручки")
		h.locked = not h.locked
		h.pushes.clear()
	else:
		var scrap: Array = bags[p].scrap
		match action:
			"push":
				if scrap.is_empty():
					return _result(false, "Нет груза")
				s.items.append(scrap.pop_back())
			"pull":
				if s.items.is_empty():
					return _result(false, "Полка пуста")
				scrap.append(s.items.pop_back())
			"lock":
				s.fixed = not s.fixed
			"shift":
				s.x = 0.75 if s.x == 0.25 else (1.095 if s.x == 0.75 else 0.25)
			_:
				return _result(false, "Нет такой операции")
	_touch(s)
	return _result(true, "Готово", id)


func _intersects_leaf(edges: Array) -> bool:
	for socket in sockets.values():
		var h: Hinge = socket.hinge
		if h != null and h.obstructed(h.angle,edges):
			return true
	return false


func _shelf_edges(plan: Dictionary) -> Array:
	var u := Vector2.RIGHT.rotated(plan.turn * PI/2)
	var centre := Rules.centre(plan,0) + u.rotated(PI/2)*0.23
	return [[centre-u*0.60, centre+u*0.60, 0.16]]


func _edges(plan: Dictionary) -> Array:
	if plan.piece == "floor" and not plan.deck:
		# Reserve a common footprint for both liners, including tilt after
		# failure. A liner switch must never grow through an existing leaf.
		var turn: float = plan.turn * PI/2
		var centre := Rules.centre(plan,0) + BIN_OFFSET.rotated(turn)
		var u := Vector2.RIGHT.rotated(turn)
		var v := u.rotated(PI/2)
		var a := centre - 0.35*u - 0.35*v
		var b := a + 0.86*u
		var c := b + 0.70*v
		var d := a + 0.70*v
		return [[a,b,0.0],[b,c,0.0],[c,d,0.0],[d,a,0.0]]
	if plan.deck or not Rules.upright(plan):
		return []
	var result := []
	for box in Rules.boxes(plan,0):
		if box.position.y >= 2.14:
			continue
		var centre := Vector2(box.get_center().x,box.get_center().z)
		var half := Vector2(box.size.x,0) * 0.5 if plan.turn % 2 == 0 else Vector2(0,box.size.z) * 0.5
		result.append([centre - half, centre + half, 0.08])
	return result


func obstacles(id: int, bodies: Array, ship_x: float) -> Array:
	var result := []
	for pos in bodies:
		result.append([pos, Rules.RADIUS])
	for row in loose.values():
		result.append([_world(row,ship_x), 0.24])
	for key in walls:
		if key == id:
			continue
		result.append_array(_edges(walls[key].plan))
		if sockets.has(key) and not sockets[key].part.is_empty():
			if sockets[key].hinge == null:
				result.append_array(_shelf_edges(walls[key].plan))
				continue
			var other: Hinge = sockets[key].hinge
			result.append([other.pivot, other.point(other.width,other.angle), Hinge.HALF_DEPTH])
	return result


func advance_hinges(dt: float, bodies: Array, ship_x: float) -> void:
	for id in sockets:
		var s: Dictionary = sockets[id]
		var h: Hinge = s.hinge
		if h == null or (h.speed == 0 and h.pushes.is_empty()):
			continue
		var before := report(s)
		h.tick(dt, obstacles(id, bodies, ship_x))
		if before != report(s):
			public_revision += 1


func blocked(pos: Vector2) -> bool:
	for s in sockets.values():
		var h: Hinge = s.hinge
		if h != null and h.touches(pos, Rules.RADIUS, h.angle):
			return true
	return false
