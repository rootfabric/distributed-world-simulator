extends "res://scripts/runtime/networked_gameplay/planet_duo/builder.gd"

# Interactive clients use the normal builder input, camera and network path.
# Only the source of commands changes. A player can interrupt the tour at any time.
const HOUSE := [["floor", 0], ["window", 2], ["door", 1], ["wall", 0], ["door", 3], ["roof", 0]]
var opening := true
var next_piece := 0
var next_action := 0
var landing := -1
var returning := true


func _configure() -> bool:
	auto_run = true
	if view != null:
		view.touring = true
		view.building = false
		view.pilot_requested.connect(_set_pilot)
	return super._configure()


func _set_pilot(enabled: bool) -> void:
	if auto_run == enabled:
		return
	auto_run = enabled
	# Never resume an interrupted construction sequence after the player has
	# changed the world. Resume navigation from the current server position.
	opening = false
	landing = -1
	returning = true
	next_action = 0
	auto_sent = -1
	print("DRIVER ", role, " ", "AUTO" if enabled else "MANUAL")


func _select_driver(axis: Vector2) -> void:
	# The view handles key edges so a short Space / F tap survives a slow frame.
	if axis != Vector2.ZERO:
		_set_pilot(false)


func _piece(kind: String, turn: int, deck: bool) -> Dictionary:
	return {"axis":Vector2.ZERO, "action":"build",
		"spec":{"piece":kind, "cell":Vector2i(1,-1) if deck else Vector2i(-5,-1),
			"turn":turn, "deck":deck}}


func _pilot_controls(s: Dictionary, _mate: Dictionary, _msg: Dictionary) -> Dictionary:
	var idle := {"axis":Vector2.ZERO}
	if s.phase == "FLIGHT":
		landing = -1
		returning = false
		if opening and role == "P1" and s.ship_x > 2:
			opening = false
			return _piece("window", 0, true)
		return idle
	if s.cargo != "SOURCE" or s.get("cargo_started", false) or s.phase != "LOAD":
		opening = false
		return Pilot.controls(s)
	# Build through normal server commands once. Both doors are placed directly
	# so taking over P2 does not break the construction sequence on P1.
	if opening and role == "P1" and next_piece < HOUSE.size():
		if s.seq < next_action:
			return idle
		var part: Array = HOUSE[next_piece]
		next_piece += 1
		next_action = s.seq + 7
		return _piece(part[0], part[1], false)
	var bank := 26.0 if s.free_away else -8.0
	var lane := Map.lane(role)
	var dock: float = Map.DISTANCE if s.free_away else 0.0
	var target: float = dock if returning else bank
	# After manual movement the nearest road may be on the other side of the
	# window. Stay on that side until clear of both door frames.
	if absf(s.pos.x + 5.0) < 1.5:
		lane = 1.0 if s.pos.y > 0.0 else -1.0
	# Enter the two-door house on its centre line. Return from the building
	# yard via the outer edge to avoid running into the back wall.
	if s.pos.y < -2.3 and absf(s.pos.x - bank) > 0.22:
		target = bank
		lane = s.pos.y
	elif absf(s.pos.y - lane) > 0.16:
		target = s.pos.x
	var offset := Vector2(target, lane) - Vector2(s.pos)
	if offset.length() > 0.16:
		return {"axis":(offset * 3).limit_length()}
	if not returning:
		if landing < 0:
			landing = s.seq
		if s.seq - landing >= 110:
			returning = true
	elif role == "P1" and s.owner == "C" and s.get("sail_ready", false) and s.seq >= next_action:
		next_action = s.seq + 30
		return {"axis":Vector2.ZERO, "action":"sail"}
	return idle
