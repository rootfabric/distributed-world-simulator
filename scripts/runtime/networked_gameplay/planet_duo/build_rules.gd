extends RefCounted

# Coordinates denote tile centres, in metres. A deck tile is always ship-local.
const PARTS := ["floor", "wall", "window", "door", "roof"]
const LABELS := ["Пол", "Стена", "Окно", "Проём", "Крыша"]
const NORMALS := [Vector2i.UP, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT]
const HEIGHT := 2.5
const RADIUS := 0.26
const REACH := 5.5
const NEEDS_SUPPORT := "Сначала установите стену"


static func tile(local: Vector2) -> Vector2i:
	return Vector2i((local / 2.0).floor()) * 2 + Vector2i.ONE


static func valid_site(cell: Vector2i, deck: bool) -> bool:
	var p := Vector2(cell)
	if tile(p) != cell:
		return false
	if deck:
		return absf(p.x) == 1 and absf(p.y) == 1
	var x := p.x if p.x < 9 else 18.0 - p.x
	return (x >= -11 and x <= -5 and p.y >= -9 and p.y <= -3) or (
		x in [-7.0, -5.0] and absf(p.y) == 1)


static func valid(plan: Dictionary) -> bool:
	return plan.size() == 4 and plan.get("piece") in PARTS and plan.get("cell") is Vector2i and (
		plan.get("turn") is int and plan.turn >= 0 and plan.turn < 4 and plan.get("deck") is bool
		and valid_site(plan.cell, plan.deck))


static func upright(plan: Dictionary) -> bool:
	return plan.piece not in ["floor", "roof"]


static func anchor(plan: Dictionary) -> Vector2i:
	return plan.cell + NORMALS[plan.turn] if upright(plan) else plan.cell


static func centre(plan: Dictionary, ship_x: float) -> Vector2:
	return Vector2(anchor(plan)) + Vector2(ship_x if plan.deck else 0.0, 0)


# Picking, preview, authoritative obstruction tests and rendered dimensions agree.
static func boxes(plan: Dictionary, ship_x: float) -> Array[AABB]:
	var pos := centre(plan, ship_x)
	var boxes_out: Array[AABB] = []
	var spans := []
	match plan.piece:
		"floor", "roof":
			var y := 0.0 if plan.piece == "floor" else HEIGHT
			return [AABB(Vector3(pos.x - 1, y, pos.y - 1), Vector3(2, 0.10, 2))]
		"wall":
			spans = [[0, 2, 0, HEIGHT]]
		"door":
			spans = [[-0.80, 0.40, 0, 2.14], [0.80, 0.40, 0, 2.14], [0, 2, 2.14, 0.36]]
		"window":
			spans = [[0, 2, 0, 1.05], [-0.84, 0.32, 1.05, 1.0], [0.84, 0.32, 1.05, 1.0], [0, 2, 2.05, 0.45]]
	for s in spans:
		var size := Vector3(s[1], s[3], 0.16)
		var at := Vector3(pos.x + s[0], s[2], pos.y)
		if plan.turn % 2 == 1:
			size = Vector3(0.16, s[3], s[1])
			at = Vector3(pos.x, s[2], pos.y + s[0])
		boxes_out.append(AABB(at - Vector3(size.x, 0, size.z) / 2, size))
	return boxes_out


static func barriers(rows: Array, ship_x: float) -> Array:
	var result := []
	for row in rows:
		if not upright(row.plan):
			continue
		for box in boxes(row.plan, ship_x):
			if box.position.y < 1.88:
				result.append(Rect2(Vector2(box.position.x, box.position.z),
					Vector2(box.size.x, box.size.z)).grow(RADIUS))
	return result


static func blocked(rects: Array, pos: Vector2) -> bool:
	for rect in rects:
		if rect.has_point(pos):
			return true
	return false


static func supported(plan: Dictionary, rows: Array, skip := -1) -> bool:
	for row in rows:
		var wall: Dictionary = row.plan
		if row.id != skip and wall.deck == plan.deck and upright(wall):
			var delta := anchor(wall) - Vector2i(plan.cell)
			if absi(delta.x) + absi(delta.y) == 1:
				return true
	return false


static func check(plan: Dictionary, rows: Array, player: Vector2, deck: bool, ship_x: float, bodies: Array) -> String:
	if not valid(plan) or plan.deck != deck:
		return "Вне площадки"
	if player.distance_to(centre(plan, ship_x)) > REACH:
		return "Подойдите ближе"
	for row in rows:
		var built: Dictionary = row.plan
		if built.deck == deck and anchor(built) == anchor(plan) and (
			upright(plan) or built.piece == plan.piece):
			return "Место занято"
	if plan.piece == "roof" and not supported(plan, rows):
		return NEEDS_SUPPORT
	var rects := barriers([{"plan":plan}], ship_x)
	for body in bodies:
		if blocked(rects, body):
			return "Здесь стоит игрок"
	return ""


static func can_remove(plan: Dictionary, rows: Array, id: int) -> bool:
	if upright(plan):
		for row in rows:
			if row.plan.piece == "roof" and not supported(row.plan, rows, id):
				return false
	return true


static func pick(rows: Array, ship_x: float, origin: Vector3, ray: Vector3) -> int:
	var best := INF
	var id := 0
	for row in rows:
		for box in boxes(row.plan, ship_x):
			var hit = box.intersects_ray(origin, ray)
			if hit != null and origin.distance_squared_to(hit) < best:
				best = origin.distance_squared_to(hit)
				id = row.id
	return id
