extends "res://scripts/research/fabric_planet/workshop_stock.gd"

const Chest = preload("res://scripts/research/fabric_planet/portable_chest.gd")
const Lid = Chest.Lid
const Regions = preload("res://scripts/runtime/networked_gameplay/planet_duo/regions.gd")
const OFFSET := Vector2(0.47,-0.55)
var stands := {}
var carrying := {}


func _contained_items() -> Array:
	var result := super._contained_items()
	for box in stands.values() + carrying.values():
		result.append_array(box.parts())
	return result


func carried_chest(p: String) -> int:
	return carrying[p].body.id if carrying.has(p) else 0


func personal_workshop(p: String) -> Dictionary:
	var own := super.personal_workshop(p)
	own.packed_kg = carrying[p].load_at_base().kg if carrying.has(p) else 0.0
	return own


func _carried_kg(p: String) -> float:
	return super._carried_kg(p) + (carrying[p].load_at_base().kg if carrying.has(p) else 0.0)


func audit() -> bool:
	for p in carrying:
		if not bags.has(p) or carrying[p].lid == null or not carrying[p].lid.locked:
			return false
	for id in stands:
		if not platforms.has(id) or not _empty(platforms[id]) or platforms[id].container != "box":
			return false
		if stands[id].lid != null and stands[id].lid.angle > upper_stop(id):
			return false
		if not is_equal_approx(platforms[id].extra_kg,stands[id].load_at_base().kg):
			return false
	for box in stands.values() + carrying.values():
		if box.body.kind != "kit" or box.cargo.size() > Chest.CAPACITY:
			return false
		var lid: Lid = box.lid
		if lid != null and (lid.item.kind != "kit" or lid.angle < box.lower_stop() or (
				lid.angle > Lid.OPEN or (lid.locked and lid.angle != 0))):
			return false
	return super.audit()


func projections(store: Dictionary, ship_x: float) -> Array:
	var rows := super.projections(store,ship_x)
	if is_same(store,walls):
		for row in rows:
			if stands.has(row.id):
				row.chest = stands[row.id].report()
	return rows


# An adjacent shelf bracket can overhang the north or east corner of
# the stand in its own frame. The same test fences a late shelf mount.
func _overhang(id: int, wall: Dictionary) -> bool:
	var floor_plan: Dictionary = walls[id].plan
	if wall.deck != floor_plan.deck:
		return false
	var delta := Rules.anchor(wall) - Vector2i(floor_plan.cell)
	if delta not in [Rules.NORMALS[floor_plan.turn], Rules.NORMALS[(floor_plan.turn+1)%4]]:
		return false
	return Rules.NORMALS[wall.turn] == delta


func _ceiling(id: int) -> float:
	var base_y := 0.022 if platforms[id].damage >= Physics.FAILURE_TICKS else 0.105
	return Lid.ceiling(base_y)


func upper_stop(id: int) -> float:
	for key in sockets:
		if walls[key].plan.piece == "wall" and not sockets[key].part.is_empty() and (
				_overhang(id,walls[key].plan)):
			return _ceiling(id)
	return Lid.OPEN


func advance_platforms() -> Array:
	for id in stands:
		var box: Chest = stands[id]
		if box.lid == null or box.lid.stop in ["closed","prop","cargo"]:
			continue
		var before := box.report()
		box.lid.step_lid(Regions.STEP,box.lower_stop(),upper_stop(id))
		if before != box.report():
			public_revision += 1
	return super.advance_platforms()


func _construct(p: String, kind: String, spec: Dictionary, pos: Vector2,
		deck: bool, ship_x: float, bodies: Array) -> Dictionary:
	var id = spec.get("id")
	if kind == "build" and spec.has("chest"):
		return _chest_action(p,spec,pos,deck,ship_x)
	if id is int and stands.has(id):
		if kind == "remove" or (spec.has("task") and spec.task != "brace"):
			return _result(false,"Сначала снимите сундук")
	if spec.get("work") == "mount" and id is int and sockets.has(id) and walls[id].plan.piece == "wall":
		for key in stands:
			var box: Chest = stands[key]
			if _overhang(key,walls[id].plan) and ((box.lid != null and box.lid.angle > _ceiling(key)) or (
					box.lower_stop() > _ceiling(key))):
				return _result(false,"Полке мешает крышка или груз")
	return super._construct(p,kind,spec,pos,deck,ship_x,bodies)


func _kit(p: String, pos: Vector2, deck: bool, ship_x: float) -> Dictionary:
	if bags[p].kit.is_empty() and not _apply(p,"craft",pos,deck,ship_x,"",INF).ok:
		return {}
	return bags[p].kit.pop_back()


func _chest_action(p: String, spec: Dictionary, pos: Vector2, deck: bool, ship_x: float) -> Dictionary:
	var id = spec.get("id")
	if not id is int or not platforms.has(id) or not spec.chest is String or (
			not spec.get("revision") is int or spec.size() != (4 if spec.chest == "place" else 3)):
		return _result(false,"Нужно место на помосте")
	var s: Dictionary = platforms[id]
	if s.revision != spec.revision:
		return _result(false,"Помост или сундук изменился")
	var frame: Dictionary = walls[id]
	var at := _world(frame,ship_x) + OFFSET.rotated(frame.plan.turn*PI/2)
	if frame.deck != deck or pos.distance_to(at) > DISTANCE:
		return _result(false,"Подойдите к сундуку")
	var action: String = spec.chest
	var bag: Dictionary = bags[p]
	var box: Chest = stands.get(id)
	if action in ["make","place"]:
		if box != null or s.container != "box" or not _empty(s) or s.damage >= Physics.FAILURE_TICKS:
			return _result(false,"Нужен пустой целый помост с ящиком")
		if action == "place":
			if not carrying.has(p) or not spec.get("carried") is int or spec.carried != carried_chest(p):
				return _result(false,"Нет такого сундука в руках")
			stands[id] = carrying[p]
			carrying.erase(p)
		else:
			var body := _kit(p,pos,deck,ship_x)
			if body.is_empty():
				return _result(false,"Нужны два материала для корпуса")
			stands[id] = Chest.new(body)
	elif box == null:
		return _result(false,"Сундук снят")
	else:
		match action:
			"lid":
				if box.lid == null:
					if box.lower_stop() > 0:
						return _result(false,"Высокий груз мешает установке")
					var kit := _kit(p,pos,deck,ship_x)
					if kit.is_empty():
						return _result(false,"Нужны два материала для крышки")
					box.lid = Lid.new(kit,Physics.item_kg(kit))
				else:
					if box.lid.locked or box.lid.stop not in ["closed","prop","cargo"]:
						return _result(false,"Снимите засов и остановите крышку")
					bag.kit.append(box.lid.item)
					box.lid = null
			"put","tall","take":
				if not box.accessible():
					return _result(false,"Для доступа откройте крышку до 60°")
				if action == "take":
					if box.cargo.is_empty():
						return _result(false,"Сундук пуст")
					var part: Dictionary = box.cargo.pop_back()
					bag[part.kind].append(part)
				else:
					if box.cargo.size() >= Chest.CAPACITY:
						return _result(false,"Все места заняты")
					if action == "tall":
						var tall := _kit(p,pos,deck,ship_x)
						if tall.is_empty():
							return _result(false,"Нужен комплект")
						box.cargo.append(tall)
					else:
						if bag.scrap.is_empty():
							return _result(false,"Нет материала")
						box.cargo.append(bag.scrap.pop_back())
			"carry":
				if carrying.has(p) or box.lid == null or not box.lid.locked:
					return _result(false,"Нужен засов и свободные руки")
				carrying[p] = box
				stands.erase(id)
			"salvage":
				if box.lid != null or not box.cargo.is_empty():
					return _result(false,"Снимите крышку и выньте груз")
				bag.kit.append(box.body)
				stands.erase(id)
			_:
				if box.lid == null or not box.lid.control(action):
					return _result(false,"Проверьте угол, подпорку и засов")
	_touch(s)
	s.extra_kg = stands[id].load_at_base().kg if stands.has(id) else 0.0
	return _result(true,"Сундук · готово",id)
