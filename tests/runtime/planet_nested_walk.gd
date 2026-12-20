extends "res://scripts/runtime/networked_gameplay/planet_duo/nested.gd"

# The fixture has the same network API as the interactive client. Only the
# input source changes. Both processes independently check their observations.
var phase := 0
var closed_at := -1
var crossed := false
var built_wall := false
var goals := []
var finished := false
var other: String
var stage := 0
var settled := 0


func _configure() -> bool:
	other = "P2" if role == "P1" else "P1"
	goals = [3.5, -8, 1.2, -1.2, 1.2, -1.2, 1.2] if role == "P1" else [-8, 3.5, -8, 1.2, -1.2]
	if retire_room:
		goals = [3.5, -8, 1.2]
	elif elastic:
		goals = [3.5, -8, 3.5, -8]
	return super._configure()


func command(kind: String, op: String) -> void:
	send_to("gateway", {"axis": Vector2.ZERO, "action": kind, "op": op})


func _receive(peer: String, msg: Dictionary) -> void:
	if role in PLAYERS and msg.has("own") and not msg.own.door_open:
		# The two observers stand on opposite sides of the opaque panel.
		for event in msg.view.events:
			if event.op != "LEAVE" or event.size() != 3:
				return fail("opaque door payload")
	super._receive(peer, msg)


func _input_tick() -> void:
	if not seen.has(role) or finished:
		return
	var s: Dictionary = seen[role]
	var b: Dictionary = seen.get(other, {})
	var x: float = s.pos.x
	var axis := Vector2.ZERO
	if not crossed:
		var target := -0.85 if role == "P1" else 0.85
		axis.x = clampf((target - x) * 3, -1, 1)
		if absf(target - x) < 0.05 and (phase > 0 or (not b.is_empty() and absf(target + b.pos.x) < 0.05)):
			axis.x = 0
			if phase == 0 and s.door_open and not b.is_empty():
				print("THROUGH ", role, " ", s.owner, " ", b.owner)
				phase = 1
				if role == "P1":
					command("door", "close")
					command("door", "close")
			elif not s.door_open and phase == 1:
				if not b.is_empty():
					return fail("opaque door")
				phase = 2
				print("OCCLUDED ", role)
				closed_at = s.seq
				if role == "P1":
					command("give", "denied")
			elif phase == 2 and role == "P1" and s.seq >= closed_at + 14:
				command("door", "open")
				phase = 3
			elif phase == 3 and s.door_open and not b.is_empty():
				command("give", "gift")
				command("give", "gift")
				phase = 4
		if s.bag_count == items + (-1 if role == "P1" else 1):
			crossed = true
			print("EXCHANGE ", role, " ", s.bag_count, " ", s.seq)
	elif stage < goals.size():
		var goal: float = goals[stage]
		axis.x = clampf((goal - x) * 4, -1, 1)
		if not built_wall and absf(x + 6) < 0.45:
			command("build", "panel-1")
			command("build", "panel-2")
			built_wall = true
		if absf(x - goal) < 0.09:
			axis.x = 0
			# In the elastic scenario both enter the same room, wait for
			# reassignment, leave, and wait for delegation back to B.
			var delegated := bool(s.layout & Spaces.ROOM_SERVER)
			if not (retire_room and delegated) and (not elastic or (goal > 0) == delegated):
				stage += 1
	else:
		if s.parts != 4 or b.is_empty():
			return
		settled += 1
		if settled >= 12:
			finished = true
			if view != null:
				await view.capture_frame()
			print("ARRIVED ", role, " ", s.seq, " ", s.epoch, " ", s.bag_count, " ", b.seq)
	send_to("gateway", {"axis": axis})
