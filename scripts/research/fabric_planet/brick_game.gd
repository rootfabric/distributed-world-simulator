extends "res://scripts/runtime/networked_gameplay/planet_duo/builder.gd"

const Bricks = preload("res://scripts/research/fabric_planet/brick_stock.gd")


# Only instrument a finite RUN_SIGNAL --check session. This encompasses the
# gateway tick, not client rendering, socket polling or the three workers.
var costs := {}


func _tick(now: int) -> void:
	if trace == null or role != "gateway":
		return super._tick(now)
	var wall = stock.wall
	var before: int = wall.bakes
	var revision: int = wall.revision
	var phase: int = wall.phase
	var impacts: int = wall.impacts
	var begin := Time.get_ticks_usec()
	super._tick(now)
	var elapsed := Time.get_ticks_usec()-begin
	var tag: String = ["idle_between","flight","cascade","settle"][phase]
	if phase == Bricks.Wall.SLEEP:
		if impacts == 0:
			tag = "idle_before" if revision == 1 else "idle_reset"
		elif impacts == 3:
			tag = "idle_after"
	if before != wall.bakes:
		tag = "reset" if wall.impacts==0 else ("impact" if phase==Bricks.Wall.SHOT else "rebake")
	elif revision != wall.revision:
		tag = "transition"
	if not costs.has(tag):
		costs[tag] = []
	costs[tag].append(elapsed)


func _on_drain() -> bool:
	_record("BRICK_TIMING "+JSON.stringify(costs))
	return super._on_drain()


func _initialize() -> void:
	super._initialize()
	_fabric = null
	view_path = "res://scripts/research/fabric_planet/brick_view.gd"


func _new_workshop() -> RefCounted:
	return Bricks.new()


func _spawn_position(p: String) -> Vector2:
	return Vector2(-8.2 if p == "P1" else -5.8,-1.7)


# The sole Builder item is the floor. Only the compiled masonry blocks movement.
func _build_barriers(_ship_x: float) -> Array:
	return stock.wall.barriers


func _advance(now: int) -> void:
	super._advance(now)
	if stock.step_wall():
		var wall = stock.wall
		if not wall.balanced():
			return fail("brick reaction")
		if wall.phase == Bricks.Wall.SLEEP:
			_record("BRICKS_IDLE %d %d %d %d %d %d" % [wall.revision,wall.direct,
				wall.unsupported,wall.overloaded,wall.bakes,stock.publications])
