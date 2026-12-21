extends SceneTree

const Wire = preload("res://scripts/runtime/networked_gameplay/spatial_lab/wire.gd")
const Model = preload("res://scripts/runtime/networked_gameplay/spatial_lab/model.gd")
const Movement = preload("res://scripts/runtime/networked_gameplay/services/player_movement_service.gd")

var movement := Movement.new()
var identity := OS.get_environment("LAB_TOKEN")
var active := {}
var staged := {}
var generations := {}

func _initialize() -> void:
	var wire := Wire.new()
	if not wire.connect_local():
		quit(2)
		return
	while true:
		var req := wire.receive()
		if req.is_empty() or req.op == "stop":
			break
		var response := handle(req)
		if not wire.send(response):
			break
	quit()

func owns(key: String, generation: int) -> bool:
	return active.has(key) and generations.get(key, -1) == generation

func handle(req: Dictionary) -> Dictionary:
	if req.get("instance") != identity:
		return {"error": "INSTANCE_MISMATCH"}
	match req.op:
		"seed":
			for key in req.counts:
				active[key] = Model.seed(key, int(req.counts[key]), {})
				generations[key] = 1
			return {"cells": active}
		"stage":
			for key in req.cells:
				if active.has(key) or key != req.cells[key].id:
					return {"error": "DUPLICATE_CELL"}
				staged[key] = req.cells[key]
			return {"cells": staged}
		"activate":
			for key in req.generations:
				if not staged.has(key):
					return {"error": "MISSING_STAGE"}
				generations[key] = int(req.generations[key])
				active[key] = staged[key]
				staged.erase(key)
			return {"keys": active.keys()}
		"retire":
			for key in req.generations:
				if not owns(key, int(req.generations[key])):
					return {"error": "RETIRE_STALE"}
				active.erase(key)
				generations.erase(key)
			return {"keys": active.keys()}
		"frame":
			return frame(req)
		"move":
			if not owns(req.key, int(req.generation)):
				return {"error": "STALE_MOVEMENT"}
			var args = bytes_to_var(Marshalls.base64_to_raw(req.input))
			if not args is Array or args.size() != 4 or args[0].logical_player_id != req.player or args[1] != int(req.seq):
				return {"error": "MOVEMENT_IDENTITY"}
			# Pure proposal. Retrying an unanswered request cannot apply a second step.
			var result := movement.apply_fixed_tick(args[0], args[1], args[2], args[3])
			return {"generation": req.generation, "tick": req.tick, "player": req.player,
				"seq": req.seq, "result": Marshalls.raw_to_base64(var_to_bytes(result))}
	return {"error": "UNKNOWN_OP"}

func frame(req: Dictionary) -> Dictionary:
	var measurements := {}
	if req.generations.size() != active.size():
		return {"error": "PARTIAL_OWNER"}
	for key in req.generations:
		if not owns(key, int(req.generations[key])) or int(active[key].tick) + 1 != int(req.tick):
			return {"error": "STALE_FRAME"}
		var cell: Dictionary = active[key]
		var bodies := Marshalls.base64_to_raw(cell.bodies).to_int32_array()
		var start := Time.get_ticks_usec()
		for substep in int(req.steps):
			Model.step_bodies(bodies)
		measurements[key] = Time.get_ticks_usec() - start
		cell.tick = int(req.tick)
		cell.bodies = Marshalls.raw_to_base64(bodies.to_byte_array())
		cell.players = req.players.get(key, {})
		cell.view = req.view
	return {"cells": active, "generations": req.generations, "us": measurements}
