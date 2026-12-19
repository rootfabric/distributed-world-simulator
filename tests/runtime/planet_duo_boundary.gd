extends "res://scripts/runtime/networked_gameplay/planet_duo/duo.gd"

# B owns both *inclusive* endpoints. No direct state writes after spawn.
var tangent_seen := {}
var stop_seq := -1
var done := false


func _spawn_position(p: String) -> Vector2:
	return Vector2(0.0 if p == "P1" else 100.0, 0.0)


func _input_tick() -> void:
	var axis := Vector2.ZERO
	if seen.size() == 2:
		var s: Dictionary = seen[role]
		if s.seq >= 30 and s.seq < 95:
			axis.y = 1.0
		elif s.seq >= 95 and s.epoch < 3:
			axis.x = -1.0 if role == "P1" else 1.0
			if s.epoch == 2:
				axis.x *= -1.0
		elif s.epoch == 3:
			if stop_seq < 0:
				stop_seq = s.seq
			elif not done and s.seq >= stop_seq + 30:
				print("FINISH ", role, " ", s.epoch, " ", s.seq)
				done = true
	send_to("gateway", {"axis": axis})


func _snapshot(states: Dictionary) -> void:
	super._snapshot(states)
	for p in PLAYERS:
		var s: Dictionary = states[p]
		var edge := _spawn_position(p)
		if s.seq <= 90 and (s.pos.x != edge.x or s.epoch != 1 or s.owner != "B"):
			return fail("ownership changed during parallel movement")
		if s.seq <= 30 and s.pos != edge:
			return fail("drift at rest")
		if s.seq == 90 and not tangent_seen.has(p):
			if s.pos.y < 7.0:
				return fail("parallel motion missing")
			tangent_seen[p] = true
			print("TANGENT ", p, " ", s.pos)
