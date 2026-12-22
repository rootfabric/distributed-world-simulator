extends "res://scripts/runtime/networked_gameplay/planet_duo/relay_space.gd"

# The yard joins the pier along its north edge. Resolve axes separately so
# the corners of the L-shaped walkable area cannot accelerate a player.
func integrate(pos: Vector2, axis: Vector2, version: int) -> Vector2:
	var step := version % PERIOD
	if step >= 1 and step <= TRAVEL:
		return super.integrate(pos, axis, version)
	var west := ship(version) == 0.0
	var point := pos if west else Vector2(DISTANCE - pos.x, pos.y)
	var velocity := axis.limit_length() * Regions.SPEED * Regions.STEP
	point.x = clampf(point.x + (velocity.x if west else -velocity.x), -11.73, -4.27 if point.y < -2.3 else 2.499)
	point.y = clampf(point.y + velocity.y, -9.73 if point.x <= -4.27 else -2.3, 2.3)
	return point if west else Vector2(DISTANCE - point.x, point.y)
