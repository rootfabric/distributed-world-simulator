extends "res://scripts/runtime/networked_gameplay/planet_duo/nested.gd"

# Deliberately stop the receiving process after the source has frozen P1.
# No synthetic ack or replacement owner may appear on the surviving nodes.
func _worker(m: Dictionary) -> void:
	if role == "C" and m.op == "warm" and m.p == "P1":
		print("FAULT room_warm ", m.epoch, " ", m.state.seq)
		quit(77)
		return
	super._worker(m)
