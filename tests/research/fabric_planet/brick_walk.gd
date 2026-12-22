extends "res://scripts/research/fabric_planet/brick_game.gd"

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
	print("BRICK_STAGE ",label," ",JSON.stringify([r.revision,r.direct,r.lost,r.crushed,r.bakes,
		r.hits,r.miss,hash(r.hp),hash(r.poses),r.age]))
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
	var r: Dictionary = seen[role].placed[0].bricks
	if r.phase != 0:
		if r.phase == 1 and r.age >= 6:
			_mark("flight",r,false)
		if r.lost > 0 and r.phase == 2:
			_mark("cascade",r,false)
		return
	if wait_ticks > 0:
		wait_ticks -= 1
		return
	var i: int = r.hits + r.miss
	var label: String = "ready" if i==0 and r.revision>1 else ["born","hole","gap","sleep"][i]
	if not stages.has(label):
		_mark(label,r)
		return
	if label == "ready":
		finished = true
		print("FINISHED ",role," BRICKS_READY ",r.revision)
		if view != null:
			view._pending = {}
		return
	if role != ("P2" if i%2 else "P1") or sent_steps.has(label):
		return
	sent_steps[label] = true
	var spec := {"revision":r.revision,"target":[170,170,27,-1][i],"mass":2 if i<3 else -1}
	var cmd := {"axis":Vector2.ZERO,"action":"build","spec":spec}
	_send_controls(cmd)
	if i==0:
		send_to("gateway",cmd)
