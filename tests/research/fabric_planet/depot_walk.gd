extends "res://scripts/research/fabric_planet/depot.gd"
var sent_ops := {}
var observed := {}
var done := false
var waiting := 0
var demo := false
var pause_ticks := 0
var handed_over := false


func _configure() -> bool:
	demo = not checking
	capture = false
	auto_run = false
	if view != null:
		view.building = false
	return super._configure()


func _capture_stage(label: String) -> void:
	if demo or view == null or role != "P1":
		return
	await RenderingServer.frame_post_draw
	var path := OS.get_environment("DWS_DUO_OUT").path_join("P1-" + label + ".png")
	if root.get_texture().get_image().save_png(path) != OK:
		fail("depot capture")


func _mark(label: String, data: Dictionary) -> void:
	if not observed.has(label):
		observed[label] = true
		if label != "overload":
			pause_ticks = 90 if demo else 7
		print("DEPOT_SEEN ", label, " ", JSON.stringify(data))
		_capture_stage(label)


func _move(axis := Vector2.ZERO) -> void:
	_send_controls({"axis":axis.limit_length()})


func _issue(label: String, spec: Dictionary, replay := false) -> void:
	if sent_ops.has(label):
		return _move()
	sent_ops[label] = true
	var cmd := {"axis":Vector2.ZERO,"action":"build","spec":spec}
	_send_controls(cmd)
	if replay:
		send_to("gateway",cmd)


func _input_tick() -> void:
	if handed_over:
		return super._input_tick()
	if done or not seen.has(role):
		return
	if pause_ticks > 0:
		pause_ticks -= 1
		return _move()
	var s: Dictionary = seen[role]
	if s.placed.is_empty():
		if role == "P1":
			return _issue("base",{"cell":Vector2i(-5,-1),"turn":0,"deck":false,"piece":"floor"})
		return _move()
	var row: Dictionary = s.placed[0]
	var f: Dictionary = row.depot
	var spec := {"id":row.id,"revision":f.revision}
	if f.container == "box" and f.units == 5:
		_mark("box", f)
	if f.container == "barrel" and f.units == 30 and f.damage == 0:
		_mark("loaded", f)
	if f.state == "overload":
		_mark("overload", f)
	if f.state == "broken" and f.units == 30:
		_mark("broken", f)
	if pause_ticks > 0:
		return _move()
	if f.supports == 4 and f.people_kg == 286.0:
		_mark("repaired", f)
		waiting += 1
		if waiting >= 40:
			print("FINISHED ",role," ",s.scrap," ",s.epoch)
			done = true
			handed_over = demo
			if demo and view != null:
				view._pending = {}
		return _move()
	if role == "P2":
		if f.container == "box" or (f.breaks == 0 and f.units < 30):
			return _move()
		var x := -7.2 if f.state == "broken" or (f.repairs == 1 and f.supports == 2) else -4.65
		return _move((Vector2(x,-0.6) - s.pos)*3.0)
	if f.container == "box":
		if not sent_ops.has("box") or not observed.has("box"):
			spec.task = "put"
			return _issue("box",spec,true)
		if f.units > 0:
			spec.task = "take"
			return _issue("withdraw",spec)
		spec.task = "switch"
		return _issue("liner",spec)
	if f.breaks == 0:
		if f.units < 30:
			spec.task = "put"
			return _issue("water%d" % f.units,spec)
		return _move()
	if f.state == "broken":
		if f.people_kg > 0:
			return _move()
		if f.units > 0:
			spec.task = "take"
			return _issue("drain%d" % f.units,spec)
		spec.task = "repair"
		return _issue("fix",spec,true)
	if f.supports == 2:
		spec.task = "brace"
		return _issue("brace",spec)
	_move((Vector2(-5.45,-1.2)-s.pos)*3.0)
