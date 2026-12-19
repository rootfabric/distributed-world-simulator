extends RefCounted

# Only information from the local player's snapshot is available here.
static func controls(s: Dictionary, sampled: bool = false) -> Dictionary:
	var msg := {"axis": Vector2.ZERO}
	if s.phase in ["FLIGHT", "WON"] or s.cargo == "DELIVERED" or (s.cargo == "SECURED" and s.phase == "LOAD"):
		return msg
	var remaining: Vector2 = s.target - s.pos
	var tolerance := 0.6 if sampled else 0.24
	if s.interact and remaining.length() <= tolerance:
		msg.use = true
		msg.revision = s.revision
	else:
		msg.axis = (remaining / (1.25 if sampled else 0.4)).limit_length()
	return msg
