extends RefCounted

# Two coaxial bearings constrain the leaf to one generalized coordinate.
const LIMIT := PI / 2.0
const HALF_DEPTH := 0.03
const GRIP := 0.94
const SWEEP_STEP := 0.012
var pivot: Vector2
var direction: Vector2
var width: float
var inertia: float
var angle := 0.0
var speed := 0.0
var friction := 3.0
var locked := false
var stop := "closed"
var pushes := {}


func _init(centre: Vector2, turn: int, part: Dictionary) -> void:
	direction = Vector2.RIGHT.rotated(turn * LIMIT)
	width = part.length
	pivot = centre - direction * width * 0.5
	inertia = part.mass * width * width / 3.0


func point(distance: float, at: float) -> Vector2:
	return pivot + direction.rotated(at) * distance


func push(actor: String, position: Vector2, pull: bool) -> bool:
	if locked or position.distance_to(point(GRIP, angle)) > 2.5:
		return false
	var side := direction.rotated(angle).cross(position - pivot)
	if absf(side) < 0.03:
		return false
	# A key press applies a bounded effort. Repeated input renews the same
	# player's effort, and opposing hands sum before integration.
	pushes[actor] = [signf(side) * (30.0 if pull else -30.0), 0.45]
	return true


func touches(pos: Vector2, radius: float, at: float) -> bool:
	var closest := Geometry2D.get_closest_point_to_segment(pos, pivot, point(width, at))
	return closest.distance_to(pos) <= radius + HALF_DEPTH


func obstructed(at: float, obstacles: Array, margin := 0.0) -> bool:
	for obj in obstacles:
		if obj.size() == 2:
			if touches(obj[0], obj[1] + margin, at):
				return true
		else:
			var pair := Geometry2D.get_closest_points_between_segments(
				pivot, point(width, at), obj[0], obj[1])
			if pair[0].distance_to(pair[1]) <= obj[2] + HALF_DEPTH + margin:
				return true
	return false


func tick(dt: float, obstacles: Array) -> void:
	var force := 0.0
	for actor in pushes.keys():
		var hand: Array = pushes[actor]
		force += hand[0] * minf(dt, hand[1]) / dt
		hand[1] -= dt
		if hand[1] <= 0:
			pushes.erase(actor)
	advance(force * GRIP, dt, obstacles)


func integrate_speed(torque: float, dt: float) -> void:
	# Dry friction cannot reverse velocity by itself.
	speed = move_toward(speed + torque * dt / inertia, 0.0, friction * dt / inertia)


func advance(torque: float, dt: float, obstacles: Array) -> void:
	if locked:
		return
	integrate_speed(torque, dt)
	if speed == 0.0:
		return
	var goal := clampf(angle + speed * dt, 0.0, LIMIT)
	var start := angle
	var travel := absf(goal - angle) * width
	var steps := maxi(1, ceili(travel / SWEEP_STEP))
	for i in range(1, steps + 1):
		var at := lerpf(start, goal, float(i) / steps)
		# Maximum displacement of any point over this sub-step bounds
		# the swept volume even if both endpoint poses miss a thin object.
		if obstructed(at, obstacles, travel / steps):
			speed = 0.0
			stop = "blocked"
			pushes.clear()
			return
		angle = at
	stop = "free"
	if goal == 0.0 or goal == LIMIT:
		stop = "closed" if goal == 0.0 else "open"
		speed = 0.0
		pushes.clear()
