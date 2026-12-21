extends "res://scripts/research/fabric_planet/house_game.gd"

var plan := Houses.Plan.new(OS.get_environment("DWS_HOUSE_VILLAGE")=="1")
var stages := {}
var sent_steps := {}
var wait_ticks := 0
var finished := false


func _configure() -> bool:
	capture = false
	auto_run = false
	return super._configure()


func _mark(label: String, r: Dictionary, hold := true) -> void:
	if stages.has(label):
		return
	stages[label] = true
	if hold:
		wait_ticks = 35 if checking else 66
	print("HOUSE_STAGE ",label," ",JSON.stringify([r.revision,r.direct,r.lost,r.crushed,r.bakes,
		r.hits,r.decks,r.roofs,r.bodies,r.moving,r.packed,hash(r.hp),hash(r.poses),r.age,r.secondary,r.pierced,r.wake,r.hp.size()]))
	if view != null and role=="P1" and checking:
		await RenderingServer.frame_post_draw
		var path := OS.get_environment("DWS_DUO_OUT").path_join("P1-"+label+".png")
		if root.get_texture().get_image().save_png(path) != OK:
			fail("brick capture")


func _nearest(r: Dictionary) -> int:
	var scores := INF
	var best := -1
	var j := 0
	for i in plan.count:
		if r.hp[i] or i in r.taken:
			continue
		var at: Vector3 = r.poses[j]
		j += 2
		var distance := at.distance_to(Vector3(1.2,1.18,4.9))
		if distance<scores:
			scores = distance
			best = i
	return best


func _input_tick() -> void:
	if finished or not seen.has(role):
		return
	_send_controls({"axis":Vector2.ZERO})
	if seen[role].placed.is_empty():
		return
	var r: Dictionary = seen[role].placed[0].house
	if r.phase==1:
		return
	var op: int = r.shots
	var target := -1
	var mass := 2
	if op==0:
		target = plan.cells[Vector3i(0,11,2)]
	elif op==1:
		if not r.moving:
			return
		_mark("busy",r,false)
		target = plan.cells[Vector3i(0,5,2)]
	elif r.phase!=0:
		return
	elif op==2:
		_mark("settled",r,false)
		target = _nearest(r)
	elif op==3 and r.taken.is_empty():
		_mark("woken",r,false)
		target = _nearest(r)
		mass = -2
	elif not r.taken.is_empty():
		if not stages.has("extracted"):
			_mark("extracted",r,false)
		wait_ticks += 1
		if wait_ticks>24:
			print("FINISHED ",role," BARRAGE ",r.taken)
			finished = true
		return
	if role!="P2" or sent_steps.has(op):
		return
	# Keep the first falling snapshot visible across several network
	# updates. A second shot in the same frame can coalesce both for P1.
	if op==1:
		wait_ticks += 1
		if wait_ticks<8:
			return
		wait_ticks = 0
	if op>=2:
		wait_ticks += 1
		if wait_ticks<18:
			return
		wait_ticks = 0
	sent_steps[op] = true
	var cmd := {"axis":Vector2.ZERO,"action":"build","spec":{"revision":r.revision,"mass":mass,"target":target}}
	_send_controls(cmd)
	if mass==-2:
		send_to("gateway",cmd)
