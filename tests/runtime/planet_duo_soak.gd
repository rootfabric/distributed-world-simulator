extends "res://tests/runtime/planet_duo_stress.gd"

# Keep one live connection and the original SM1 coordinator for the entire run.
var target := int(OS.get_environment("DWS_DUO_CROSSINGS"))


func _input_tick() -> void:
	var axis := Vector2.ZERO
	if seen.has(role):
		var s: Dictionary = seen[role]
		if s.epoch <= target:
			if s.pos.x * direction >= 6.0:
				direction *= -1.0
			axis.x = direction
		elif stop_seq < 0:
			stop_seq = s.seq
		elif not done and s.seq >= stop_seq + 30:
			print("FINISH ", role, " ", s.epoch, " ", s.seq)
			done = true
	send_to("gateway", {"axis": axis})
