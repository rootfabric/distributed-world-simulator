extends "res://scripts/runtime/networked_gameplay/planet_duo/tour_client.gd"

# The lanes are two metres apart. The one-metre visibility radius must
# neither disclose the other player nor stall the cooperative ferry trip.
var received_views := 0
var docked := false


func _receive(peer: String, msg: Dictionary) -> void:
	if role in PLAYERS and msg.has("own"):
		if not msg.view.events.is_empty() or not msg.own.partner_online:
			return fail("unexpected actor disclosure or false disconnect")
		received_views += 1
	super._receive(peer, msg)
	if role in PLAYERS and not docked and seen.has(role):
		var own: Dictionary = seen[role]
		if own.free_away and own.placed.size() == 7:
			docked = true
			print("HIDDEN_DOCK ", received_views)
