extends "res://tests/runtime/builder_walk.gd"

# Use the same clients and commands as the builder regression. After the
# first construction and crossing, keep both clients travelling for observation.
var landed := -1
var returning_to_ship := false


func _input_tick() -> void:
	if not done:
		return super._input_tick()
	var s: Dictionary = seen[role]
	var mate: Dictionary = seen["P2" if role == "P1" else "P1"]
	if s.phase == "FLIGHT":
		landed = -1
		returning_to_ship = false
		return _move(Vector2.ZERO)
	if not returning_to_ship:
		var bank := 26.0 if s.free_away else -8.0
		if absf(s.pos.x - bank) > 0.24:
			return _move(Vector2(clampf((bank-s.pos.x)*3,-1,1),0))
		if landed < 0:
			landed = s.seq
		if s.seq - landed < 110:
			return _move(Vector2.ZERO)
		returning_to_ship = true
	if absf(s.pos.x - s.ship_x) > 0.20:
		return _move(Vector2(clampf((s.ship_x-s.pos.x)*3,-1,1),0))
	if role == "P1" and mate.owner == "C" and absf(mate.pos.x - s.ship_x) < 0.25:
		_once("sail-" + str(s.layout), "sail", {})
	else:
		_move(Vector2.ZERO)
