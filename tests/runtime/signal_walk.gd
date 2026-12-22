extends "res://scripts/runtime/networked_gameplay/planet_duo/relay.gd"

var sandbox := OS.get_environment("DWS_RELAY_FREE") == "1"
var reconnect := OS.get_environment("DWS_RELAY_DISCONNECT") == "1"
var returning := OS.get_cmdline_user_args().has("resume")
var rounds := int(OS.get_environment("DWS_RELAY_ROUNDS"))
var last_goal := ""
var last_phase := ""
var pause_ticks := 0
var last_won := 0
var reported := false
var snapped := {}
var other: String
var rows := {}


func _configure() -> bool:
	other = "P2" if role == "P1" else "P1"
	capture = false
	return super._configure()


func _receive(peer: String, msg: Dictionary) -> void:
	if closing and msg.has("departed"):
		print("LEFT")
	super._receive(peer,msg)


func _shot(label: String) -> void:
	if view == null or snapped.has(label):
		return
	snapped[label] = true
	await RenderingServer.frame_post_draw
	var file := OS.get_environment("DWS_DUO_OUT").path_join(role + "-" + label + ".png")
	if root.get_texture().get_image().save_png(file) != OK:
		return fail("capture")
	print("FRAME ",label)


func _snapshot(states: Dictionary) -> void:
	super._snapshot(states)
	if failed:
		return
	var s: Dictionary = states[role]
	if s.has("ids"):
		var expected := items-1+int(s.cargo=="HELD")
		if s.ids.size() != expected or s.ids.has(s.cell_id) != (s.cargo=="HELD"):
			return fail("manifest")
		print("BAG ",s.round_id," ",s.cargo," ",s.cell_id," ",s.revision)
	if s.phase != last_phase:
		print("PHASE ",s.round_id," ",s.phase," ",s.seq," ",s.owner)
		last_phase = s.phase
		pause_ticks = 0
	if s.phase == "FLIGHT" and s.ship_x > 3 and s.ship_x < 15:
		if s.owner != "C" or s.parent != "planet":
			return fail("not aboard")
		for row in s.loose+s.placed:
			if row.deck:
				var local: Vector2 = row.pos - Vector2(s.ship_x,0)
				if rows.has(row.id) and local.distance_to(rows[row.id]) > 0.001:
					return fail("sliding object")
				rows[row.id] = local
		if s.ship_x > 9 and role == "P1":
			_shot("deck")


func _once(label: String, kind: String, repeat_op := false) -> void:
	if last_goal == label:
		_send_controls({"axis": Vector2.ZERO})
		return
	last_goal = label
	var msg := {"axis": Vector2.ZERO, "action":kind}
	_send_controls(msg)
	if repeat_op:
		send_to("gateway",msg)


func _input_tick() -> void:
	if not seen.has(role) or reported:
		return
	var s: Dictionary = seen[role]
	var b: Dictionary = seen[other]
	var zero := {"axis":Vector2.ZERO}
	if s.round_id == 1:
		# Both pickups are in reach only after the corresponding drop.
		# An exact retry must not consume another pair of raw materials.
		if sandbox and role=="P2" and s.change==0:
			return _send_controls({"axis":Vector2(clampf((-5.6-s.pos.x)*2.0,-1.0,1.0),0)})
		if role=="P1":
			match s.change:
				0: return _once("drop","handle")
				1: return _once("pickup","handle")
				2: return _once("craft","craft",true)
				3:
					if sandbox and b.owner!="B":
						return _send_controls(zero)
					return _once("give","give")
				4: return _once("own","craft")
		if s.phase=="LOAD" and (s.change < (5 if role == "P1" else 1)):
			return _send_controls(zero)
		if s.phase=="FLIGHT":
			if role=="P1":
				if s.change==5:
					return _once("wall","build")
				if s.ship_x>4 and s.change==6:
					return _once("take","remove")
				if s.ship_x>6 and s.change==7:
					return _once("rebuild","build")
			if role=="P2":
				if s.ship_x>2 and s.change==1:
					return _once("loose","handle")
				if reconnect and s.ship_x>7 and not returning:
					_leave()
					return
				if s.ship_x>13 and s.change==2:
					return _once("recover","handle")
		if (s.phase=="UNLOAD" or s.free_away) and s.owner=="A" and s.change==3 and role=="P2":
			return _once("shore","build")
	if sandbox:
		if s.phase=="FLIGHT":
			return _send_controls(zero)
		var goal := 26.0 if s.free_away else 0.0
		if absf(s.pos.x-goal)>0.25:
			return _send_controls({"axis":Vector2(clampf((goal-s.pos.x)*2,-1,1),0)})
		if not s.free_away:
			if role=="P1" and absf(b.pos.x)<0.3:
				return _once("travel","sail")
		elif s.placed.size()==2 and b.owner=="A":
			return _finish(s)
		return _send_controls(zero)
	if s.phase=="WON":
		if s.cargo!="DELIVERED" or b.cargo!="DELIVERED":
			return fail("incomplete win")
		pause_ticks+=1
		if last_won != s.round_id:
			print("VICTORY ",s.round_id," ",s.elapsed_ms," ",s.best_ms)
			last_won = s.round_id
		if pause_ticks==12:
			_shot("beacon")
		if pause_ticks>=28:
			if last_won >= rounds:
				return _finish(s)
			if role=="P1":
				return _once("reset-%d"%s.round_id,"again")
		return _send_controls(zero)
	super._input_tick()


func _finish(s: Dictionary) -> void:
	if s.placed.size()!=2 or s.loose.size()!=8:
		return fail("wrong item count")
	if role=="P1" and rows.size()!=2:
		return fail("missing deck objects")
	var installed := []
	for item in s.placed:
		installed.append([item.id,item.deck,snappedf(item.pos.x,0.001),snappedf(item.pos.y,0.001)])
	print("PANELS ",JSON.stringify(installed))
	print("FINISHED ",role," ",s.seq," ",s.epoch," ",s.scrap," ",s.kits," ",s.placed.size())
	reported=true
