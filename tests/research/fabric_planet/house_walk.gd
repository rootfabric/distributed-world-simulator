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


func _input_tick() -> void:
	if finished:
		if not checking:
			super._input_tick()
		return
	if not seen.has(role):
		return
	_send_controls({"axis":Vector2.ZERO})
	if seen[role].placed.is_empty():
		return
	var r: Dictionary = seen[role].placed[0].house
	if r.phase != 0:
		if r.phase == 1 and r.age >= 4:
			_mark("flight",r,false)
		if r.lost>0 and r.moving>0 and r.age>=22:
			_mark("fall",r,false)
		return
	if wait_ticks > 0:
		wait_ticks -= 1
		return
	var i: int = r.shots
	var label: String = "ready" if i==0 and r.revision>1 else ["born","pile","sleep"][i]
	if not stages.has(label):
		_mark(label,r)
		return
	if label == "ready":
		finished = true
		print("FINISHED ",role," HOUSE_READY ",r.revision)
		if view != null:
			view._pending = {}
		return
	if role != ("P2" if bool(i%2)!=plan.village else "P1") or sent_steps.has(label):
		return
	sent_steps[label] = true
	var target: int = plan.cells[Vector3i(0,5 if i==0 else 11,2)] if i<2 else -1
	if plan.village and i<2:
		target = plan.upper[Vector3i(0,11,11)] if i==0 else plan.neighbours[0]+plan.cells[Vector3i(0,11,2)]
	var spec := {"revision":r.revision,"target":target,"mass":2 if i<2 else -1}
	var cmd := {"axis":Vector2.ZERO,"action":"build","spec":spec}
	_send_controls(cmd)
	if i==0:
		send_to("gateway",cmd)
