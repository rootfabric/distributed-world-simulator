extends "res://scripts/research/fabric_planet/depot.gd"

const Bench = preload("res://scripts/research/fabric_planet/workshop_stock.gd")


func _initialize() -> void:
	super._initialize()
	view_path = "res://scripts/research/fabric_planet/workshop_view.gd"


func _new_workshop() -> RefCounted:
	return Bench.new()


func _advance_obstacles(ship_x: float) -> void:
	var bodies := []
	for r in router.routes.values():
		bodies.append(r.state.pos)
		if r.wait == "step":
			bodies.append(r.expected)
	stock.advance_hinges(STEP, bodies, ship_x)


func _blocked(barriers: Array, position: Vector2) -> bool:
	return super._blocked(barriers,position) or stock.blocked(position)
