extends "res://scripts/research/fabric_planet/room.gd"

const Layout = preload("res://tests/research/fabric_planet/room_layout.gd")
const TARGET := Vector3i(0,0,1)
var sequence := Layout.layout()
var sent_steps := {}
var room_pause := 0
var stages := {}
var manual := false
var finished := false


func _configure() -> bool:
	capture = false
	auto_run = false
	return super._configure()


func _shot(label: String) -> void:
	if view == null or not checking or role != "P1":
		return
	await RenderingServer.frame_post_draw
	var path := OS.get_environment("DWS_DUO_OUT").path_join("P1-"+label+".png")
	if root.get_texture().get_image().save_png(path) != OK:
		fail("room capture")


func _mark(label: String, r: Dictionary) -> void:
	if stages.has(label):
		return
	stages[label] = true
	print("ROOM_STAGE ",label," ",JSON.stringify([r.mass,r.failed,r.fragments,r.cuts,r.blocks.size()/9,
		snappedf(r.force,0.01),snappedf(r.peak,0.001),hash(r.blocks)]))
	_shot(label)
	room_pause = 14 if checking else 70


func _send_once(r: Dictionary, player: String, at: Vector3i, tool: int, repeat := false) -> void:
	if role != player or sent_steps.has(r.revision):
		return
	sent_steps[r.revision] = true
	var cmd := {"action":"build","axis":Vector2.ZERO,
		"spec":{"cell":at,"tool":tool,"revision":r.revision}}
	_send_controls(cmd)
	if repeat:
		send_to("gateway",cmd)


func _input_tick() -> void:
	if manual:
		return super._input_tick()
	if finished or not seen.has(role):
		return
	_send_controls({"axis":Vector2.ZERO})
	if seen[role].placed.is_empty() or room_pause > 0:
		room_pause = maxi(0,room_pause-1)
		return
	var r: Dictionary = seen[role].placed[0].room
	var size: int = r.blocks.size()/9
	if size < sequence.size():
		var plan: Array = sequence[size]
		return _send_once(r,plan[2],plan[0],plan[1])
	if r.repairs == 1:
		if size == 55:
			if not stages.has("restored"):
				return _mark("restored",r)
			return _send_once(r,"P1",Vector3i(-1,4,1),7)
		if size == 59:
			return _send_once(r,"P2",Vector3i(1,4,1),7)
		if r.failed == 6:
			if not stages.has("braced"):
				return _mark("braced",r)
			return _send_once(r,"P1",TARGET,4)
		if r.falling:
			return
		if not stages.has("held"):
			_mark("held",r)
			room_pause = 65
			return
		return _send_once(r,"P2",Vector3i.ZERO,6)
	if r.repairs == 2:
		# Remove both temporary props top-down. Leave the original specimen
		# in the players' hands for a repeatable manual experiment.
		if size > 55:
			var left := size > 59
			return _send_once(r,"P1" if left else "P2",
				Vector3i(-1 if left else 1,(size-56)%4,1),5)
		if not stages.has("ready"):
			return _mark("ready",r)
		finished = true
		print("FINISHED ",role," ROOM_READY ",r.revision)
		manual = not checking
		if view != null:
			view._pending = {}
			view.selected = 4
		return
	if r.failed > 0:
		if r.falling or r.peak > 1.0:
			return
		if not stages.has("fall"):
			return _mark("fall",r)
		return _send_once(r,"P2",Vector3i.ZERO,6)
	if r.mass == 110.0:
		if not stages.has("built"):
			return _mark("built",r)
		return _send_once(r,"P2",Vector3i(0,4,1),3,true)
	if not stages.has("loaded"):
		return _mark("loaded",r)
	_send_once(r,"P1",TARGET,4)
