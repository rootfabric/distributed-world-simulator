extends SceneTree

const Wire = preload("res://scripts/runtime/networked_gameplay/spatial_lab/wire.gd")
const Model = preload("res://scripts/runtime/networked_gameplay/spatial_lab/model.gd")
const Movement = preload("res://scripts/runtime/networked_gameplay/services/player_movement_service.gd")

const Outpost = preload("res://scripts/runtime/networked_gameplay/spatial_lab/earth_outpost.gd")
const District = preload("res://scripts/runtime/networked_gameplay/spatial_lab/earth_district.gd")
var districts := {}
var staged_districts := {}
var domains := {}
var staged_domains := {}
var proposals := {}
var movement := Movement.new()
var identity := OS.get_environment("LAB_TOKEN")
var active := {}
var staged := {}
var generations := {}
var simulation := Thread.new()
var validation := Thread.new()
var checking := ""
var checked := ""
var summary_cache := {}
var prepared_tick := -1
var prepared_steps := 0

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
	if simulation.is_started():
		simulation.wait_to_finish()
	finish_validation()
	quit()

# This job has no active lease or mutable simulation references. The only
# reusable result is a summary of the exact bytes validated in this process.
func finish_validation() -> void:
	if validation.is_started():
		summary_cache = validation.wait_to_finish()
		checked = checking
		checking = ""

func prepare_outpost(req: Dictionary) -> Dictionary:
	if not domains.is_empty():
		return {"error": "ACTIVE_OUTPOST_VALIDATION"}
	if validation.is_started() and not validation.is_alive():
		finish_validation()
	if checked == req.digest:
		if summary_cache.has("error"):
			return summary_cache
		return {"ready": true, "digest": checked}
	if not validation.is_started():
		if req.get("blob", "").is_empty():
			return {"ready": false, "required": true}
		if req.blob.sha256_text() != req.digest:
			return {"error": "OUTPOST_INVALID_PREVIEW"}
		checking = req.digest
		if validation.start(Outpost.run.bind(req.blob)) != OK:
			return {"error": "OUTPOST_PREVIEW_THREAD"}
	return {"ready": false, "required": checking != req.digest}

func owns(key: String, generation: int) -> bool:
	return active.has(key) and generations.get(key, -1) == generation

func handle(req: Dictionary) -> Dictionary:
	if req.get("instance") != identity:
		return {"error": "INSTANCE_MISMATCH"}
	match req.op:
		"seed":
			for key in req.counts:
				active[key] = Model.seed(key, int(req.counts[key]), {},req.get("planet","earth"))
				generations[key] = 1
			districts = req.get("districts", {})
			for key in districts:
				active[key].district = page_refs(districts[key])
			return {"cells": active}
		"outpost_prepare":
			return prepare_outpost(req)
		"stage":
			for key in req.cells:
				if active.has(key) or key != req.cells[key].id:
					return {"error": "DUPLICATE_CELL"}
				staged[key] = req.cells[key]
			staged_districts = req.get("districts", {})
			for key in staged:
				if page_refs(staged_districts.get(key, {})) != staged[key].get("district", {}):
					return {"error": "DISTRICT_STAGE_MISMATCH"}
			var digest := ""
			var summary := {}
			var warmed := false
			for key in staged:
				if staged[key].has("domain"):
					var blob := String(req.get("blob", ""))
					digest = blob.sha256_text()
					if digest != staged[key].domain:
						return {"error": "OUTPOST_DIGEST_MISMATCH"}
					# A new commit may have landed while the preview was running.
					# Join before using this process's private M0 workspace.
					finish_validation()
					warmed = checked == digest
					summary = summary_cache if warmed else Outpost.run(blob)
					checked = ""
					summary_cache = {}
					if summary.has("error"):
						return summary
					staged_domains[key] = blob
			return {"cells": staged, "digest": digest, "summary": summary, "warmed": warmed}
		"activate":
			for key in req.generations:
				if not staged.has(key):
					return {"error": "MISSING_STAGE"}
				generations[key] = int(req.generations[key])
				active[key] = staged[key]
				if staged_districts.has(key):
					districts[key] = staged_districts[key]
					staged_districts.erase(key)
				if staged_domains.has(key):
					domains[key] = staged_domains[key]
					staged_domains.erase(key)
				staged.erase(key)
			return {"keys": active.keys()}
		"retire":
			for key in req.generations:
				if not owns(key, int(req.generations[key])):
					return {"error": "RETIRE_STALE"}
				proposals.erase(key)
				districts.erase(key)
				domains.erase(key)
				active.erase(key)
				generations.erase(key)
			return {"keys": active.keys()}
		"district", "district_install":
			if not owns(req.key, int(req.generation)) or active[req.key].get("district", {}).get(req.page) != req.base:
				return {"error": "DISTRICT_FENCED"}
			var blob: String = districts[req.key][req.page]
			if blob.sha256_text() != req.base:
				return {"error": "DISTRICT_LOCAL_CORRUPT"}
			if req.op == "district_install":
				if req.blob.sha256_text() != req.digest:
					return {"error": "DISTRICT_INSTALL_CORRUPT"}
				districts[req.key][req.page] = req.blob
				active[req.key].district[req.page] = req.digest
				return {"digest": req.digest}
			var result := {"blob": blob}
			if req.action == "repair":
				result = District.repair(blob, req.key + "/" + req.page, req.actor, req.operation, int(req.index))
			result.generation = req.generation
			result.base = req.base
			return result
		"region_item":
			# An actor outside the range executes against the committed aggregate
			# on its own worker. The worker has no access to M6 or publication.
			if not owns(req.key, int(req.generation)) or req.blob.sha256_text() != req.base:
				return {"error": "REGION_ITEM_FENCED"}
			var command := Outpost.unpack(req.command)
			if command.get("kind") != "item" or command.get("actor") != req.actor:
				return {"error": "REGION_ITEM_ACTOR"}
			var result := Outpost.run(req.blob, command)
			result.generation = req.generation
			result.base = req.base
			return result
		"outpost_install", "outpost_execute":
			if not owns(req.key, int(req.generation)) or active[req.key].get("domain", "") != req.base:
				return {"error": "OUTPOST_FENCED"}
			if req.op == "outpost_install":
				var blob: String = req.get("blob", proposals.get(req.key, ""))
				if blob.is_empty() or blob.sha256_text() != req.digest:
					return {"error": "OUTPOST_INSTALL_CORRUPT"}
				domains[req.key] = blob
				proposals.erase(req.key)
				active[req.key].domain = req.digest
				return {"digest": req.digest}
			if not domains.has(req.key) or domains[req.key].sha256_text() != req.base:
				return {"error": "OUTPOST_MISSING"}
			var response := Outpost.run(domains[req.key], Outpost.unpack(req.command))
			if not response.get("proposal", "").is_empty():
				proposals[req.key] = response.proposal
			response.generation = req.generation
			response.base = req.base
			return response
		"prepare":
			if simulation.is_started():
				return {"error": "DOUBLE_PREPARE"}
			prepared_tick = int(req.tick)
			prepared_steps = int(req.steps)
			var input := {}
			for key in active:
				if int(active[key].tick) + 1 != prepared_tick:
					return {"error": "STALE_PREPARE"}
				input[key] = active[key].bodies
			if simulation.start(simulate.bind(input, prepared_steps)) != OK:
				return {"error": "SIMULATION_START_FAILED"}
			return {"preparing": prepared_tick}
		"frame":
			return frame(req)
		"earth_cut":
			if not owns(req.key, int(req.generation)):
				return {"error":"STALE_EXCAVATION"}
			# Pure proposal. Only the gateway persists and broadcasts the combined cut.
			var args = bytes_to_var(Marshalls.base64_to_raw(req.input))
			if not args is Array or args.size() != 5 or not preload("res://scripts/world/earth/earth_relief.gd").valid(args[4]):
				return {"error":"INVALID_EXCAVATION"}
			var soil := preload("res://scripts/research/surface_cave/earth_field.gd").new()
			soil.map.relief = preload("res://scripts/world/earth/earth_relief.gd").new(args[4])
			for center in args[1]:
				soil.add_cut(center,{})
			var result := soil.removed(args[0]*0.001,args[2],args[3])
			return {"generation":req.generation,"base":req.base,"removed":result}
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

# Read only detached strings. Movement RPCs and ownership changes continue
# on the main thread. No speculative step can publish or modify an active cell.
static func simulate(input: Dictionary, steps: int) -> Dictionary:
	var output := {}
	var measurements := {}
	for key in input:
		var bodies := Marshalls.base64_to_raw(input[key]).to_int32_array()
		var start := Time.get_ticks_usec()
		for substep in steps:
			Model.step_bodies(bodies)
		measurements[key] = Time.get_ticks_usec() - start
		output[key] = Marshalls.raw_to_base64(bodies.to_byte_array())
	return {"bodies": output, "us": measurements}

func frame(req: Dictionary) -> Dictionary:
	if req.generations.size() != active.size():
		return {"error": "PARTIAL_OWNER"}
	var input := {}
	for key in req.generations:
		if not owns(key, int(req.generations[key])) or int(active[key].tick) + 1 != int(req.tick):
			return {"error": "STALE_FRAME"}
		input[key] = active[key].bodies
	var result: Dictionary
	if simulation.is_started():
		if prepared_tick != int(req.tick) or prepared_steps != int(req.steps):
			return {"error": "PREPARE_MISMATCH"}
		result = simulation.wait_to_finish()
	else:
		# First frame or replacement of a killed worker. Recompute only the
		# uncommitted step from the durable cut, using its scheduled demand.
		result = simulate(input, int(req.steps))
	for key in active:
		var cell: Dictionary = active[key]
		cell.tick = int(req.tick)
		cell.bodies = result.bodies[key]
		cell.players = req.players.get(key, {})
		if req.has("vehicles"):
			cell.vehicles = req.vehicles.get(key,{})
		cell.view = req.view
	return {"cells": active, "generations": req.generations, "us": result.us}

static func page_refs(pages: Dictionary) -> Dictionary:
	var output := {}
	for page in pages:
		output[page] = pages[page].sha256_text()
	return output
