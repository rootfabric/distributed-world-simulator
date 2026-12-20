extends "res://scripts/research/fabric_planet/chest_game.gd"

var flags := {}
var pause := 0
var done := false
var age := 0
var returning := OS.get_cmdline_user_args().has("resume")
var disconnect_trial := OS.get_environment("DWS_RELAY_DISCONNECT") == "1"


func _receive(peer: String, msg: Dictionary) -> void:
	if closing and msg.has("departed"):
		print("LEFT")
	super._receive(peer,msg)


func _configure() -> bool:
	capture = false
	auto_run = false
	if view != null:
		view.building = false
		view.showcase = role == "P1"
	return super._configure()


func _show(label: String, data: Dictionary) -> void:
	if flags.has(label):
		return
	flags[label] = true
	print("BOX ",label," ",JSON.stringify(data))
	pause = 6 if checking else 42
	if not checking or view == null or role != "P1":
		return
	await RenderingServer.frame_post_draw
	var file := OS.get_environment("DWS_DUO_OUT").path_join("P1-" + label + ".png")
	if root.get_texture().get_image().save_png(file) != OK:
		fail("chest capture")


func _move(axis := Vector2.ZERO) -> void:
	_send_controls({"axis":axis.limit_length()})


func _issue(label: String, spec: Dictionary) -> void:
	if flags.has(label):
		return _move()
	flags[label] = true
	var cmd := {"axis":Vector2.ZERO,"action":"remove" if label == "remove_wall" else "build","spec":spec}
	_send_controls(cmd)
	if label == "load":
		send_to("gateway",cmd)


func _box(label: String, action: String, row: Dictionary) -> void:
	var spec := {"id":row.id,"chest":action,"revision":row.depot.revision}
	if action == "place":
		spec.carried = seen[role].chest_held
	_issue(label,spec)


func _plan(piece: String, z := -1) -> Dictionary:
	return {"piece":piece,"cell":Vector2i(-5,z),"turn":0,"deck":false}


func _input_tick() -> void:
	if done:
		if not checking:
			if view != null:
				view.showcase = false
			super._input_tick()
		return
	if not seen.has("P1") or not seen.has("P2"):
		return
	age += 1
	if pause > 0:
		pause -= 1
		return _move()
	var s: Dictionary = seen[role]
	if age % 120 == 0:
		print("CHEST_STAGE ",role," ",s.pos," ",flags.keys()," ",s.notice)
	if role == "P2" and flags.has("bolted") and not flags.has("back"):
		if s.placed.is_empty():
			if not flags.has("away"):
				print("HIDDEN ",s.pos.x)
				flags.away = true
		elif flags.has("away"):
			if not s.placed[0].has("chest"):
				return _move(Vector2.RIGHT)
			print("BACK ",JSON.stringify(s.placed[0].chest))
			flags.back = true
		return _move(Vector2.RIGHT if flags.has("away") else Vector2.LEFT)
	if s.placed.is_empty():
		if role == "P1":
			return _issue("stand",_plan("floor"))
		return _move()
	var a: Dictionary = s.placed[0]
	var wall := {}
	var second := {}
	for row in s.placed:
		if row.kind == "wall":
			wall = row
		elif row.id != a.id:
			second = row
	if second.has("chest"):
		return _destination(second)
	if seen.P2.chest_held != 0:
		_show("carrying",{"id":seen.P2.chest_held,"kg":a.depot.stored_kg})
		if role == "P1":
			return _move()
		if disconnect_trial and not returning:
			return _leave()
		var dest := Vector2(-5.44,0.82)
		if s.pos.distance_to(dest) > 0.22 or s.owner != "B":
			return _move((dest-s.pos)*3)
		print("ARRIVED ",s.owner," ",s.epoch," ",s.bench.packed_kg)
		return _box("put_down","place",second)
	if role == "P2" and s.pos.distance_to(Vector2(-6.75,0.05)) > 0.15:
		return _move((Vector2(-6.75,0.05)-s.pos)*3)
	if wall.is_empty() and not a.has("chest"):
		if role == "P1":
			return _issue("wall",_plan("wall"))
		return _move()
	if not a.has("chest"):
		if role == "P2":
			return _move()
		if wall.joint.wood == "":
			if s.bench.ready == 0:
				return _issue("cut",{"work":"pine"})
			return _issue("fit",{"work":"mount","id":wall.id,"rev":wall.joint.revision})
		return _box("body","make",a)
	var c: Dictionary = a.chest
	if c.mode == "shelf":
		_show("shelf",c)
	if c.mode == "prop" and c.count == 0:
		_show("prop",c)
	if c.mode == "cargo":
		_show("cargo",c)
	if c.mode == "bolted":
		_show("bolted",c)
	if pause > 0:
		return _move()
	if role == "P2":
		if c.mode == "bolted" and not second.is_empty():
			return _box("pick","carry",a)
		return _move()
	match c.mode:
		"bare":
			return _box("install","lid",a)
		"closed":
			if not wall.is_empty():
				if wall.joint.wood == "":
					return _issue("remove_wall",{"id":wall.id,"socket":wall.joint.revision})
				if not flags.has("shelf"):
					return _box("hit","raise",a)
				return _issue("clear",{"work":"detach","id":wall.id,"rev":wall.joint.revision})
			if c.count == 0:
				return _box("open","raise",a)
			return _box("lock","bolt",a)
		"shelf":
			if not flags.has("denied"):
				return _box("denied","put",a)
			if s.notice.contains("60") and not flags.has("release"):
				print("ACCESS_DENIED ",c.count)
				return _box("release","lower",a)
		"held":
			return _box("support%d" % c.count,"prop",a)
		"prop":
			if c.count == 0:
				return _box("load","put",a)
			if c.count == 1 and not flags.has("cargo"):
				return _box("oversize","tall",a)
			if c.count == 2:
				if not flags.has("cargo"):
					return _box("drop","lower",a)
				return _box("unload","take",a)
			return _box("shut","lower",a)
		"cargo":
			return _box("reopen","raise",a)
		"bolted":
			if second.is_empty():
				return _issue("second",_plan("floor",1))
	_move()


func _destination(row: Dictionary) -> void:
	var c: Dictionary = row.chest
	if c.mode == "bolted" and c.count == 1:
		_show("moved",c)
	if c.mode == "bare" and c.count == 1:
		_show("bare",c)
	if c.mode == "bolted" and c.count == 0:
		print("FINISHED ",role," ",c.id," ",row.depot.stored_kg," ",safely_empty())
		done = true
		return _move()
	if role == "P1" or pause > 0:
		return _move()
	match c.mode:
		"bolted":
			return _box("unlock","bolt",row)
		"closed":
			if c.count == 0:
				return _box("secure","bolt",row)
			return _box("inspect","raise",row)
		"held":
			return _box("stay","prop",row)
		"prop":
			return _box("detach","lid",row)
		"bare":
			if c.count:
				return _box("recover","take",row)
			return _box("restore","lid",row)
	_move()


func safely_empty() -> bool:
	return seen.P2.chest_held == 0 and seen.P1.chest_held == 0
