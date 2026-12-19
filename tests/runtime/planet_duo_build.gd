extends "res://scripts/runtime/networked_gameplay/planet_duo/duo.gd"

# Drive two real clients; P2's second process has no access to its first replica.
var returning := OS.get_cmdline_user_args().has("resume")
var first := false
var replay := false
var second := false
var leaving := false
var converged := false


func _receive(peer: String, msg: Dictionary) -> void:
	if msg.has("departed"):
		print("LEAVING")
		quit()
		return
	super._receive(peer, msg)


func _input_tick() -> void:
	if not seen.has(role) or leaving:
		return
	var s: Dictionary = seen[role]
	var bag: Dictionary = s.inventory
	if not first:
		print("ARRIVE ", role, " ", s.seq, " ", s.epoch, " ", JSON.stringify(bag))
		first = true
		if not returning:
			send_to("gateway", {"axis": Vector2.ZERO, "build": role + "-one"})
			return
	if s.pos.x * direction >= 3.5:
		direction *= -1
	var msg := {"axis": Vector2(direction, 0)}
	if role == "P2" and not returning and s.epoch >= 2 and bag.count == 1:
		leaving = true
		send_to("gateway", {"leave": true})
		return
	if s.epoch >= 2 and bag.count == 1 and not replay:
		msg.build = role + "-one"
		replay = true
		if returning:
			# Two requests in one send cycle must survive a pending handoff.
			send_to("gateway", msg)
			msg.build = role + "-two"
			second = true
	elif s.seq > 165 and bag.count == 1 and replay and not second:
		msg.build = role + "-two"
		second = true
	if not converged and bag.parts == 4 and bag.count == 0 and s.seq >= 215:
		var other: Dictionary = seen["P2" if role == "P1" else "P1"].inventory
		if other.parts == 4 and other.count == 0 and other.attached_ids == bag.attached_ids:
			print("CONVERGED ", JSON.stringify(bag))
			converged = true
			if view != null:
				await view.capture_frame()
				print("CAPTURED")
	send_to("gateway", msg)
