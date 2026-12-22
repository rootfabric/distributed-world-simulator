extends "res://scripts/runtime/networked_gameplay/planet_duo/nested_space.gd"

# The layout is a deterministic ferry timetable shared by all three workers.
const TRAVEL := 180
const PERIOD := TRAVEL + 2
const DISTANCE := 18.0
const REACH := 1.25
var current := -1


static func heading(version: int) -> int:
	return 1 if (version / PERIOD) % 2 == 0 else -1


static func ship(version: int) -> float:
	var offset := DISTANCE * mini(version % PERIOD, TRAVEL) / TRAVEL
	return offset if heading(version) == 1 else DISTANCE - offset


static func lane(p: String) -> float:
	return -1.0 if int(p.substr(1)) % 2 else 1.0


func _select(version: int) -> void:
	if current == version:
		return
	current = version
	nodes.clear()
	var x := ship(version)
	# Each dock delegates its berth to C while the ship is moored.
	# At sea C becomes a child of the planet with the same local passengers.
	add("planet", "", Transform3D.IDENTITY, AABB(Vector3(-40,-16,-20), Vector3(100,40,40)), "A")
	var berth := "planet"
	if x == 0:
		berth = "west"
	elif x == DISTANCE:
		berth = "east"
	add("west", "planet", Transform3D.IDENTITY, AABB(Vector3(-6,-1,-3), Vector3(8.5 if x==0 else 3.5,6,6)), "B")
	add("east", "planet", Transform3D.IDENTITY, AABB(Vector3(15.5 if x==DISTANCE else 20.5,-1,-3),
		Vector3(8.5 if x==DISTANCE else 3.5,6,6)), "B")
	add("ship", berth, Transform3D(Basis.IDENTITY, Vector3(x,0,0)),
		AABB(Vector3(-2.5,-0.25,-2.6),Vector3(5,4,5.2)), "C")


func owner(pos: Vector2, version: int) -> String:
	_select(version)
	var id := resolve(Vector3(pos.x, 0, pos.y))
	return nodes[id].server if nodes.has(id) else ""


func frame(pos: Vector2, version: int) -> Dictionary:
	_select(version)
	var point := Vector3(pos.x, 0, pos.y)
	var id := resolve(point)
	return {"domain": id, "parent": nodes[id].parent, "local_pos": nodes[id].inverse * point,
		"ship_x": ship(version)}


func integrate(pos: Vector2, axis: Vector2, version: int) -> Vector2:
	var step := version % PERIOD
	if step >= 1 and step <= TRAVEL:
		var x := ship(version)
		# Preserve a passenger at either end of the gangway. On the first
		# travelling step move at most 1 mm off the exact half-open boundary.
		var local := clampf(pos.x - ship(version - 1), -2.499, 2.499)
		return Vector2(x + local, pos.y)
	var next := Regions.integrate(pos, axis, version)
	var west := ship(version) == 0
	return next.clamp(Vector2(-11 if west else 15.501, -2.3), Vector2(2.499 if west else 29, 2.3))
