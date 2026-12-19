extends RefCounted

# Layout 0 is the accepted A/B patch. Other layouts are monotonically
# versioned quadrant partitions; the cut moves, world coordinates never do.
const CUTS := [Vector2.ZERO, Vector2(3, 2), Vector2(-3, -2), Vector2(0, 2)]
const QUADRANTS := ["A", "B", "C", "D"]
const STEP := 1.0 / 30.0
const SPEED := 4.5


static func cut(version: int) -> Vector2:
	return CUTS[(version - 1) % CUTS.size()]


static func owner(pos: Vector2, version: int) -> String:
	if version == 0:
		return "B" if pos.x >= 0 and pos.x <= 100 else "A"
	var center := cut(version)
	return QUADRANTS[int(pos.x >= center.x) + 2 * int(pos.y >= center.y)]


static func frame(_pos: Vector2, _version: int) -> Dictionary:
	return {}


static func integrate(pos: Vector2, axis: Vector2, _version: int = 0) -> Vector2:
	return (pos + axis.limit_length() * SPEED * STEP).clamp(Vector2(-40, -40), Vector2(140, 40))
