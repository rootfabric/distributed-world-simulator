extends "res://scripts/runtime/networked_gameplay/planet_duo/builder.gd"

const HOUSE := [["floor",0],["window",2],["wall",1],["wall",0],["door",3],["roof",0]]
var issued := {}
var shots := {}
var counter := 0
var stage := 0
var deck_seen := false
var done := false
var wall_id := 0


func _configure() -> bool:
	capture = false
	auto_run = false
	if view != null:
		view.building = role == "P1"
		if role == "P1":
			view.set_camera_mode(true, false)
			view.heading = -PI / 2
			view.pitch = -atan(1.64 / 2.2)
	return super._configure()


func _shot(label: String) -> void:
	if view == null or shots.has(label):
		return
	shots[label] = true
	await RenderingServer.frame_post_draw
	var file := OS.get_environment("DWS_DUO_OUT").path_join(role + "-" + label + ".png")
	if root.get_texture().get_image().save_png(file) != OK:
		return fail("capture")
	print("FRAME ",label)


func _once(label: String, action: String, spec: Dictionary, replay := false) -> void:
	if issued.has(label):
		return _move(Vector2.ZERO)
	issued[label] = true
	var msg := {"axis":Vector2.ZERO,"action":action,"spec":spec}
	_send_controls(msg)
	if replay:
		send_to("gateway", msg)


func _move(axis: Vector2) -> void:
	_send_controls({"axis":axis.limit_length()})


func _plan(piece: String, turn: int, deck := false) -> Dictionary:
	return {"piece":piece,"turn":turn,"cell":Vector2i(1,-1) if deck else Vector2i(-5,-1),"deck":deck}


func _build_house(s: Dictionary) -> void:
	var step: Array = HOUSE[s.change]
	var spec := _plan(step[0],step[1])
	if view != null:
		view.selected = Rules.PARTS.find(step[0])
		view.turn = step[1]
	counter+=1
	if counter<7 or issued.has(str(s.change)):
		return _move(Vector2.ZERO)
	if view != null:
		if not view.first_person or view.avatars[role].visible or view._plan != spec:
			return fail("first-person aim " + str(view._plan))
		view._queue(false)
		var command: Dictionary = view.consume_placement()
		if command.get("spec")!=spec:
			return fail("placement preview " + view._reason)
		if s.change==4:
			_shot("preview")
	counter=0
	_once(str(s.change),"build",spec,s.change==0)


func _input_tick() -> void:
	if done or not seen.has(role):
		return
	var s: Dictionary = seen[role]
	var other: Dictionary = seen["P2" if role=="P1" else "P1"]
	if s.phase == "FLIGHT":
		if s.ship_x > 2 and role=="P1" and s.change==6:
			return _once("deck","build",_plan("window",0,true))
		if s.ship_x > 9:
			if s.placed.size()!=7 or not s.placed.back().deck or not is_equal_approx(s.placed.back().pos.x, s.ship_x + 1):
				return fail("deck drift")
			deck_seen = true
			_shot("deck")
		return _move(Vector2.ZERO)
	if s.free_away:
		if s.owner != "A":
			return _move(Vector2.RIGHT)
		if other.owner != "A":
			return _move(Vector2.ZERO)
		if not deck_seen or s.placed.size()!=7 or s.kits!=0 or s.scrap!=(22 if role=="P1" else 36):
			return fail("inventory after crossing")
		var house := []
		for row in s.placed:
			house.append([row.id,row.kind,row.plan.turn,row.deck,row.pos.x,row.pos.y])
		print("HOUSE ",JSON.stringify(house))
		print("FINISHED ",role," ",s.epoch," ",s.scrap)
		done=true
		return
	if stage==0 and role=="P1":
		if s.change < 6:
			return _build_house(s)
		counter+=1
		if counter<18:
			if view!=null:
				view.building=false
				view.pitch=-0.08
			if counter>10:
				_shot("door")
			return _move(Vector2.ZERO)
		if view!=null:
			view.set_camera_mode(false)
		stage=1
		counter=0
	if stage==1 and role=="P1":
		if s.pos.y<0.9:
			return _move(Vector2(0,clampf((1-s.pos.y)*3,0,1)))
		counter+=1
		if counter>6:
			_shot("house")
		if counter<20 or s.placed.size()!=6 or s.placed.back().kind!="door":
			return _move(Vector2.ZERO)
		if view!=null and (view.first_person or not view.avatars[role].visible):
			return fail("third person")
		stage=2
	if role=="P2" and stage==0:
		if s.placed.size()<6 or other.pos.y<0.45:
			return _move(Vector2.ZERO)
		if s.pos.y > -0.95:
			return _move(Vector2(0,clampf((-1-s.pos.y)*4,-1,0)))
		stage=1
	if role=="P2" and stage==1:
		if s.pos.x > -4.339:
			return fail("passed through wall")
		if s.pos.x < -4.50:
			return _move(Vector2.RIGHT)
		if s.owner!="B":
			return fail("door did not cross seam")
		counter+=1
		if counter<18:
			return _move(Vector2.RIGHT)
		if s.change==0:
			wall_id = s.placed[2].id
			print("BLOCKED ",s.pos)
			return _once("salvage","remove",{"id":wall_id})
		if s.change==1:
			if s.kits!=1 or s.placed.size()!=5:
				return fail("refund")
			return _once("replace","build",_plan("door",1))
		if s.placed.back().id!=wall_id or s.placed.back().kind!="door":
			return fail("reused kit")
		stage=2
	if s.pos.x < -0.1:
		return _move(Vector2(clampf(-s.pos.x*3,0,1),0))
	if role=="P1" and other.owner=="C" and other.pos.x> -0.2:
		return _once("sail","sail",{})
	_move(Vector2.ZERO)
