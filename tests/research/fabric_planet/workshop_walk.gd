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
	var cmd := {"axis":Vector2.ZERO,"action":"remove" if key == "salvage" else "build","spec":spec}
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
	if s.placed.is_empty():
		if role == "P1":
			if not flags.has("salvage"):
				return _issue("wall",{"cell":Vector2i(-7,-1),"turn":0,"deck":false,"piece":"wall"})
			return _issue("frame",{"cell":Vector2i(-5,-1),"turn":3,"deck":false,"piece":"door"})
		return _move()
	var row: Dictionary = s.placed[0]
	var j: Dictionary = row.joint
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
	if not flags.has("return"):
		_show("return",j)
		return _move()
	print("FINISHED ", role, " ", s.bench.pieces, " ", s.epoch)
	done = true
	_move()
