extends "res://scripts/research/fabric_planet/workshop.gd"

var flags := {}
var pause := 0
var done := false
var count := 0


func _configure() -> bool:
	capture = false
	auto_run = false
	if view != null:
		view.building = false
	return super._configure()


func _show(label: String, data: Dictionary) -> void:
	if flags.has(label):
		return
	flags[label] = true
	print("LEAF ", label, " ", JSON.stringify(data))
	pause = 8 if checking else 60
	if view == null or role != "P1" or not checking:
		return
	await RenderingServer.frame_post_draw
	var path := OS.get_environment("DWS_DUO_OUT").path_join("P1-" + label + ".png")
	if root.get_texture().get_image().save_png(path) != OK:
		fail("workshop capture")


func _move(axis := Vector2.ZERO) -> void:
	_send_controls({"axis":axis.limit_length()})


func _issue(key: String, spec: Dictionary) -> void:
	if flags.has(key):
		return _move()
	flags[key] = true
	var cmd := {"axis":Vector2.ZERO,"action":"remove" if key in ["salvage","clear"] else "build","spec":spec}
	_send_controls(cmd)
	if key == "cut":
		send_to("gateway",cmd)


func _input_tick() -> void:
	if done:
		if not checking:
			super._input_tick()
		return
	if not seen.has(role) or not seen.has("P2"):
		return
	if pause > 0:
		pause -= 1
		return _move()
	var s: Dictionary = seen[role]
	if role == "P2" and flags.has("blocked") and not flags.has("back"):
		if s.placed.is_empty():
			_show("hidden", {"x":s.pos.x})
		elif flags.has("hidden"):
			_show("back",s.placed[0].joint)
		return _move(Vector2.RIGHT if flags.has("hidden") else Vector2.LEFT)
	if s.placed.is_empty():
		if role == "P1":
			if not flags.has("salvage"):
				return _issue("wall",{"cell":Vector2i(-7,-1),"turn":0,"deck":false,"piece":"wall"})
			return _issue("frame",{"cell":Vector2i(-5,-1),"turn":3,"deck":false,"piece":"door"})
		return _move()
	var row: Dictionary = s.placed[0]
	var j: Dictionary = row.joint
	if row.kind == "door" and row.id != 81:
		return fail("frame replaced")
	var op := {"id":row.id,"rev":j.revision,"work":"mount"}
	if row.kind == "wall":
		if j.get("units",0) == 1:
			_show("left" if j.x < 0.5 else "right",j)
		if role == "P2" or pause > 0:
			return _move()
		if j.wood == "":
			if flags.has("unbolt"):
				return _issue("salvage",{"id":row.id,"socket":j.revision})
			if s.bench.ready == 0:
				return _issue("cut", {"work":"pine"})
			return _issue("shelf",op)
		if j.units == 0:
			op.work = "detach" if flags.has("remove_load") else "push"
			return _issue("unbolt" if op.work == "detach" else "load",op)
		op.work = "shift" if j.x < 0.5 else "pull"
		return _issue("shift" if op.work == "shift" else "remove_load",op)
	if flags.has("return"):
		if j.wood == "":
			_show("bare",j)
			if role == "P1" and pause == 0:
				if s.bench.ready != 1:
					return fail("missing leaf")
				return _issue("replace",op)
			return _move()
		if not flags.has("bare"):
			op.work = "detach"
			if role == "P1":
				return _issue("detach",op)
			return _move()
		if not flags.has("rehung"):
			_show("rehung",j)
			return _move()
		print("FINISHED ", role, " ", s.bench.pieces, " ", s.epoch)
		done = true
		return _move()
	if j.wood == "":
		if role == "P2":
			return _move()
		if s.bench.ready != 1:
			return fail("missing recycled plank")
		return _issue("hang", op)
	if not flags.has("closed"):
		_show("closed", j)
	if not flags.has("open"):
		if j.stop == "open":
			_show("open",j)
		elif j.stop == "blocked":
			if not flags.has("blocked"):
				if s.placed.size() != 2 or s.placed[1].get("depot",{}).get("container") != "box":
					return fail("missing obstacle")
				print("OBSTACLE ",row.id," ",s.placed[1].id)
			_show("blocked",j)
			if role == "P2":
				return _move(Vector2.RIGHT if s.pos.x < -7.6 else Vector2.ZERO)
			if seen.P2.pos.x < -11.5 and s.placed.size() > 1:
				var floor_row: Dictionary = s.placed[1]
				return _issue("clear",{"id":floor_row.id,"revision":floor_row.depot.revision})
			if s.placed.size() == 1 and seen.P2.pos.x > -8.0:
				op.work = "push"
				return _issue("resume",op)
		elif role == "P2":
			if absf(s.pos.y+1.0) > 0.06:
				return _move(Vector2(0, (-1.0-s.pos.y)*3.0))
			if s.pos.x > -6.4:
				if s.pos.x > -6.28 and j.stop == "closed":
					fail("walked through closed door")
				_show("contact", {"x":s.pos.x})
			return _move(Vector2.RIGHT if j.stop == "closed" else Vector2.ZERO)
		elif seen.P2.pos.x > -6.4 and seen.P2.pos.y < -0.95:
			count += 1
			if count >= 16:
				if s.placed.size() == 1 and not flags.has("obstacle"):
					return _issue("obstacle",{"cell":Vector2i(-5,-1),"turn":3,"deck":false,"piece":"floor"})
				if s.placed.size() == 1:
					return _move()
				op.work = "push"
				return _issue("west", op)
		return _move()
	if not flags.has("closed_again"):
		if j.stop == "closed":
			_show("closed_again",j)
		elif role == "P2":
			if s.pos.x < -4.42:
				return _move(Vector2.RIGHT)
			_show("crossed", {"x":s.pos.x, "owner":s.owner, "epoch":s.epoch})
			op.work = "pull"
			return _issue("east_close",op)
		return _move()
	if j.stop != "open":
		if role == "P2":
			op.work = "pull"
			return _issue("east_open",op)
		return _move()
	_show("return",j)
	_move()
