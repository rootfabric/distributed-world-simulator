extends "res://scripts/runtime/networked_gameplay/planet_duo/builder.gd"

const Room = preload("res://scripts/research/fabric_planet/room_stock.gd")
var obstacles := []
var previous_failures := 0
var previous_lifts := 0


func _initialize() -> void:
	super._initialize()
	_fabric = null
	view_path = "res://scripts/research/fabric_planet/room_view.gd"


func _new_workshop() -> RefCounted:
	return Room.new()


func _spawn_position(p: String) -> Vector2:
	return Vector2(-8.4 if p == "P1" else -5.6,-2.55)


func _advance_obstacles(_ship_x: float) -> void:
	obstacles = stock.barriers()


func _blocked(barriers: Array, position: Vector2) -> bool:
	return super._blocked(barriers,position) or Rules.blocked(obstacles,position)


func _advance(now: int) -> void:
	super._advance(now)
	var frame = stock.frame
	if frame.tick():
		stock.public_revision += 1
	if frame.failures != previous_failures or frame.lifts != previous_lifts:
		previous_failures = frame.failures
		previous_lifts = frame.lifts
		_record("ROOM_BREAK %d %d %d" % [previous_failures,previous_lifts,router.ticks])
	if not frame.valid:
		fail("room force balance")
