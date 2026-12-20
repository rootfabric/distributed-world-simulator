extends "res://scripts/research/fabric_planet/depot.gd"

const Bench = preload("res://scripts/research/fabric_planet/workshop_stock.gd")


func _initialize() -> void:
	super._initialize()
	view_path = "res://scripts/research/fabric_planet/workshop_view.gd"


func _new_workshop() -> RefCounted:
	return Bench.new()


func _advance(now: int) -> void:
	super._advance(now)
	if stock.sockets.is_empty():
		return
	var bodies := []
	for r in router.routes.values():
		bodies.append(r.state.pos)
		if r.wait == "step":
			bodies.append(r.expected)
	stock.advance_hinges(STEP, bodies, Map.ship(router.layout))
	if phase == "FLIGHT":
		return
	for r in router.routes.values():
		if r.wait != "" or r.axis == Vector2.ZERO:
			continue
		var pos: Vector2 = r.state.pos
		var axis: Vector2 = r.axis
		if stock.blocked(space.integrate(pos, Vector2(axis.x,0), router.layout)):
			axis.x = 0
		if stock.blocked(space.integrate(pos, axis, router.layout)):
			axis.y = 0
		r.axis = axis
