extends "res://tests/research/fabric_planet/chest_walk.gd"

const SIZE := Vector3i(56,32,24)
const MOUNT := Vector2i(4,0)
const HOLDER := Vector2i(1,1)
const START := Vector2i(0,2)
const STOP := Vector2i(3,2)
var expected := {}
var original := 0


func _fit(label: String, op: String, row: Dictionary, at := Vector2i.ZERO, tool := "hammer") -> void:
	_issue(label,{"fit":op,"id":row.id,"revision":row.depot.revision,"change":seen[role].change,
		"tool":tool,"turn":false,"dims":SIZE,"at":at})


func _menu(id: int) -> bool:
	if view == null:
		return true
	if not view.choices.has(id):
		return false
	if not view.menu.visible or view.menu.target_id != id:
		view.open_menu(id)
		return false
	return true


func _input_tick() -> void:
	if done:
		return super._input_tick()
	if not seen.has("P1") or not seen.has("P2"):
		return
	age += 1
	var s: Dictionary = seen[role]
	if age % 100 == 0:
		print("TOOL_STAGE ",role," ",s.pos," ",flags.keys()," ",s.notice)
	if pause > 0:
		pause -= 1
		return _move()
	if s.placed.size() < 2:
		if role == "P1":
			return _issue("base%d"%s.placed.size(),_plan("floor",-1 if s.placed.is_empty() else 1))
		return _move()
	var a: Dictionary = s.placed[0]
	var b: Dictionary = s.placed[1]
	if b.depot.supports == 2:
		if role == "P1":
			return _issue("brace",{"task":"brace","id":b.id,"revision":b.depot.revision})
		return _move()
	if b.has("chest"):
		return _arrive(s,b)
	if seen.P2.chest_held:
		if role == "P2":
			var dest := Vector2(-5.44,0.82)
			if s.pos.distance_to(dest)>0.22 or s.owner != "B":
				return _move((dest-s.pos)*3)
			if not flags.has("crossed"):
				flags.crossed = true
				print("TOOL_CROSS ",s.chest_held," ",s.owner," ",s.bench.packed_kg)
			return _box("place","place",b)
		return _move()
	var goal := Vector2(-6.4,-0.55 if role == "P1" else 0.09)
	if s.pos.distance_to(goal)>0.14:
		return _move((goal-s.pos)*3)
	if not a.has("chest"):
		if role == "P1":
			return _box("make","make",a)
		return _move()
	var c: Dictionary = a.chest
	if not s.storage.nearby.has(a.id):
		return _move()
	var entry: Dictionary = s.storage.nearby[a.id]
	if role == "P2":
		if c.mode == "prop" and entry.pieces.has(MOUNT) and expected.is_empty():
			_remember(c,entry)
		if c.mode == "bolted" and not expected.is_empty():
			return _box("carry","carry",a)
		return _move()
	if c.rig.dims != SIZE:
		return _fit("size","resize",a)
	if c.mode == "bare":
		return _box("lid","lid",a)
	if c.mode == "closed":
		if flags.has("close"):
			return _box("bolt","bolt",a)
		return _box("open","open",a)
	if c.mode != "prop":
		return _move()
	if c.rig.line == 0:
		return _fit("divide","divide",a,MOUNT)
	if not entry.pieces.has(START):
		return _fit("loose","scrap",a,START)
	if not entry.pieces.has(HOLDER):
		return _fit("holder","holder",a,HOLDER)
	if entry.pieces[HOLDER].clips[0].is_empty():
		return _fit("hammer","fasten",a,HOLDER)
	if not entry.pieces.has(MOUNT):
		if s.storage.tray.is_empty():
			return _fit("assemble","assemble",a)
		for i in 2:
			if s.storage.tray.clips[i].is_empty():
				return _fit("clip%d"%i,"clip",a,Vector2i(i,0),"hammer" if i==0 else "wrench")
		return _fit("load","tray",a,MOUNT)
	if expected.is_empty():
		_remember(c,entry)
	if not flags.has("mount"):
		if _menu(a.id):
			_show("mount",c)
		return _move()
	if not flags.has("frame"):
		if view != null:
			view.close_menu()
		_show("frame",c)
		return _move()
	return _box("close","lower",a)


func _remember(c: Dictionary, entry: Dictionary) -> void:
	expected = entry.pieces[MOUNT].duplicate(true)
	original = entry.pieces[START].id
	print("TRAY_IN ",JSON.stringify(expected)," ",original," ",c.kg)


func _arrive(s: Dictionary, b: Dictionary) -> void:
	var c: Dictionary = b.chest
	if not s.storage.nearby.has(b.id):
		return _move()
	if c.mode == "bolted" and role == "P2":
		return _box("unlock","bolt",b)
	if c.mode == "closed" and role == "P2":
		return _box("reopen","open",b)
	if c.mode != "prop":
		return _move()
	var entry: Dictionary = s.storage.nearby[b.id]
	if entry.pieces.has(MOUNT):
		if entry.pieces[MOUNT] != expected or not entry.pieces.has(HOLDER):
			return fail("cassette changed")
		if not entry.pieces.has(STOP):
			if role == "P2" and not c.rig.lean:
				return _fit("tilt","right",b)
			return _move()
		if entry.pieces[STOP].id != original:
			return fail("wrong loose item")
		if not flags.has("incline"):
			_show("incline",c)
			return _move()
		if role == "P2":
			if c.rig.lean:
				return _fit("level","level",b)
			return _fit("extract","remove",b,MOUNT)
		return _move()
	if role == "P2" and s.storage.tray != expected:
		return fail("cassette serial mismatch")
	if not _menu(b.id):
		return _move()
	if not flags.has("empty"):
		_show("empty",c)
		return _move()
	print("TRAY_OUT ",JSON.stringify(s.storage.tray)," ",c.kg)
	print("FINISHED ",role," TOOLBOX_READY ",b.id)
	if view != null:
		view.showcase = false
		view.inspect_chest = true
	done = true
	_move()
