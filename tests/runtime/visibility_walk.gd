extends "res://scripts/runtime/networked_gameplay/planet_duo/duo.gd"

# Observe decoded packets at the actual game client boundary. P1 walks across
# the seam and back on the built-in autopilot. P2 is stationary.
func _receive(peer: String, msg: Dictionary) -> void:
	if role in PLAYERS and ready:
		print("RX ", JSON.stringify(msg))
	super._receive(peer,msg)
