extends "res://scripts/runtime/networked_gameplay/planet_duo/frame_tree.gd"

const Regions = preload("res://scripts/runtime/networked_gameplay/planet_duo/regions.gd")
const ROOM_SERVER := 1
const DOOR_OPEN := 2
const INITIAL := ROOM_SERVER | DOOR_OPEN
const RADIUS := 0.25


func _init() -> void:
	add("planet", "", Transform3D.IDENTITY, AABB(Vector3(-100, -20, -100), Vector3(300, 100, 200)), "A")
	add("zone", "planet", Transform3D(Basis.IDENTITY, Vector3(4, 0, 0)),
		AABB(Vector3(-10, -2, -9), Vector3(20, 10, 18)), "B")
	add("room", "zone", Transform3D.IDENTITY, AABB(Vector3(-4, -0.2, -4), Vector3(8, 3.8, 8)), "C")


func owner(pos: Vector2, layout: int) -> String:
	var id := resolve(Vector3(pos.x, 0, pos.y))
	if id == "room" and not (layout & ROOM_SERVER):
		return nodes[nodes.room.parent].server
	return nodes[id].server if nodes.has(id) else ""


func frame(pos: Vector2, layout: int) -> Dictionary:
	var point := Vector3(pos.x, 0, pos.y)
	var domain := resolve(point)
	return {"domain": domain, "local_pos": nodes[domain].inverse * point,
		"door_open": bool(layout & DOOR_OPEN)}


static func update(layout: int, flag: int, enabled: bool) -> int:
	var bits := (layout | flag) if enabled else (layout & ~flag)
	return ((layout + 4) & ~3) | (bits & 3)


# Grounded avatars on the Earth patch. Axis separation allows wall sliding.
# Each component travels <= 0.15 m/tick, less than the wall exclusion width.
func integrate(pos: Vector2, axis: Vector2, layout: int) -> Vector2:
	var next := Regions.integrate(pos, axis, layout)
	var result := pos
	if clear(Vector2(next.x, result.y), layout):
		result.x = next.x
	if clear(Vector2(result.x, next.y), layout):
		result.y = next.y
	return result


func room_axes(point: Vector2) -> Vector2:
	var local: Vector3 = nodes.room.inverse * Vector3(point.x, 0, point.y)
	# Door coordinates use the west corner as the origin of the X axis.
	return Vector2(local.x + 4.0, local.z)


func clear(point: Vector2, layout: int) -> bool:
	var p := room_axes(point)
	if absf(p.y) > 4 + RADIUS or p.x < -RADIUS or p.x > 8 + RADIUS:
		return true
	if absf(p.y) >= 4 - RADIUS or p.x >= 8 - RADIUS:
		return false
	if absf(p.x) <= RADIUS:
		return bool(layout & DOOR_OPEN) and absf(p.y) <= 1.6 - RADIUS
	return true


# Segment at eye height. Glass passes light only. A segment crossing the
# room twice cannot see through its opaque back or side walls.
func visible(a: Vector2, b: Vector2, layout: int, through_glass := true) -> bool:
	a = room_axes(a)
	b = room_axes(b)
	if (a.x < 0) != (b.x < 0):
		var z := lerpf(a.y, b.y, -a.x / (b.x - a.x))
		if absf(z) <= 4 and not (bool(layout & DOOR_OPEN) and absf(z) <= 1.6
				or through_glass and z >= -3.6 and z <= -2.0):
			return false
	if (a.x < 8) != (b.x < 8) and absf(lerpf(a.y, b.y, (8 - a.x) / (b.x - a.x))) <= 4:
		return false
	for z in [-4.0, 4.0]:
		if (a.y < z) != (b.y < z):
			var x := lerpf(a.x, b.x, (z - a.y) / (b.y - a.y))
			if x >= 0 and x <= 8:
				return false
	return true
