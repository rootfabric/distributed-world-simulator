extends RefCounted

# The tour uses the same commands and personal view as a human at the keyboard.
var step := 0
var wait_since := -1
var completed := false
var opening_door := false


func _walk(pos: Vector2, goal: Vector2) -> Dictionary:
	var offset := goal-pos
	if offset.length() < 0.15:
		step += 1
		wait_since = -1
		return {}
	return {"axis":(offset*5.0).limit_length()}


func _hold(s: Dictionary, n: int) -> void:
	if wait_since < 0: wait_since = s.tick
	if s.tick-wait_since >= n:
		step += 1
		wait_since = -1


func received(m: Dictionary) -> void:
	if opening_door:
		opening_door = false
		return
	if m.result in ["OK","EXISTS","EMPTY"]:
		step += 1
		wait_since = -1


func drive(s: Dictionary) -> Dictionary:
	var first: bool = s.id == "P1"
	var lane := -1.0 if first else 1.0
	if s.phase == "FLIGHT":
		return {}
	if not s.arrived:
		if s.owner != "C" or absf(s.pos.x)>0.3:
			return {"axis":(Vector2(0,lane)-s.pos).limit_length()}
		if first and s.ready_to_sail: return {"action":"sail"}
		return {}
	var path := [Vector2(25,lane)]
	if first:
		path.append_array(["build", 24, Vector2(25,-4),"generator","lamp","door",24,"door",
			Vector2(25,-7.5),"machine","load",55,"collect","drop",8,"drop",
			Vector2(25,-1),Vector2(18,-1),400,Vector2(25,-1),Vector2(25,-7.5),"collect",12,Vector2(25,-1)])
	else:
		path.append_array([Vector2(25,-0.8),98,Vector2(25,1.8),Vector2(25,-0.8),36,Vector2(18,1),425,Vector2(25,1)])
	if step >= path.size() and not completed:
		completed = true
		print("TOUR_COMPLETE ",s.id," ",s.epoch," ",s.scrap," ",s.kits)
	if completed:
		var patrol := [Vector2(25,-1),Vector2(25,-4),Vector2(25,-7.4),130,
			Vector2(25,-1),Vector2(18,-1),100] if first else [Vector2(25,-0.8),210,Vector2(18,1),100]
		if step >= path.size()+patrol.size(): step = path.size()
		path.append_array(patrol)
	var part = path[step]
	if part is String and part == "build" and s.fixtures.has("plant/hall"):
		step += 1
		return {}
	if part is String:
		# Manual movement while an action was queued may have left its station.
		for i in range(step-1,-1,-1):
			if path[i] is Vector2:
				if s.pos.distance_to(path[i]) > 0.45: step = i
				break
		part = path[step]
	if part is Vector2:
		# Reacquire the passage after manual steering.
		if s.fixtures.has("plant/hall") and (s.pos.y < -2.4 or part.y < -2.4):
			if absf(s.pos.x-25)>0.2:
				return {"axis":Vector2(clampf(25-s.pos.x,-1,1),0)}
			if (s.pos.y < -2.4) != (part.y < -2.4) and not s.door_open and absf(s.pos.y+2.4)<1.8:
				opening_door = true
				return {"action":"door"}
		return _walk(s.pos,part)
	if part is int:
		_hold(s,part)
		return {}
	return {"action":part}
