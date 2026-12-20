extends "res://scripts/runtime/networked_gameplay/planet_duo/tour_client.gd"

# The lanes are two metres apart. The one-metre visibility radius must
# neither disclose the other player nor stall the cooperative ferry trip.
var received_views := 0
var docked := false
var attempted := false
var rejected := false


func _pilot_controls(s: Dictionary, other: Dictionary, msg: Dictionary) -> Dictionary:
	if role == "P1" and not rejected:
		if not attempted:
			attempted = true
			# Even a guessed player ID within transfer reach must be refused.
			send_to("gateway", {"axis":Vector2.ZERO, "action":"give", "partner":"P2",
				"round_id":s.round_id, "layout":s.layout, "op":"invisible-give"})
		return {"axis":Vector2.ZERO}
	return super._pilot_controls(s, other, msg)


func _receive(peer: String, msg: Dictionary) -> void:
	if role in PLAYERS and msg.has("own"):
		if msg.view.events.any(func(e): return e.id.begins_with("P")) or not msg.own.partner_online:
			return fail("unexpected actor disclosure or false disconnect")
		if role == "P1" and attempted and not rejected:
			if msg.own.change != 0 or "P2" in msg.own.notice:
				return fail("transfer to hidden player")
			if not msg.own.notice.is_empty():
				rejected = true
				print("HIDDEN_GIVE_REJECTED")
		received_views += 1
	super._receive(peer, msg)
	if role in PLAYERS and not docked and seen.has(role):
		var own: Dictionary = seen[role]
		if own.free_away and own.placed.size() == 7:
			docked = true
			print("HIDDEN_DOCK ", received_views)
