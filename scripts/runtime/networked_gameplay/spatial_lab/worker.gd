extends SceneTree

const Wire = preload("res://scripts/runtime/networked_gameplay/spatial_lab/wire.gd")
const Model = preload("res://scripts/runtime/networked_gameplay/spatial_lab/model.gd")
const N3 = preload("res://scripts/network/gateway/runtime/n3_region_lease_directory.gd")
const Transfer = preload("res://scripts/runtime/networked_gameplay/sm1/sm1_authority_transfer_coordinator.gd")

var active := {}
var shadow := {}
var particles := {}
var pending := {}
var ghosts := {}
var identity := OS.get_environment("LAB_TOKEN")
var role := OS.get_environment("LAB_ROLE")

func _initialize() -> void:
	var wire := Wire.new()
	if not wire.connect_local():
		quit(2)
		return
	while true:
		var req := wire.receive()
		if req.is_empty() or req.op == "stop":
			break
		var started := Time.get_ticks_usec()
		var result := handle(req)
		result["us"] = Time.get_ticks_usec() - started
		if not wire.send(result):
			break
	quit()

func unpack(cell: Dictionary) -> void:
	# Godot JSON parses numbers as doubles. Preserve the integer wire type
	# of persistent counters across an ownership change.
	cell.dug = int(cell.dug)
	cell.walls = int(cell.walls)
	particles[cell.id] = Marshalls.base64_to_raw(cell.bodies).to_int32_array()

func handle(req: Dictionary) -> Dictionary:
	match req.op:
		"seed":
			for key in req.cells:
				var spec: Dictionary = req.cells[key]
				var cell := Model.seed(key, int(spec.count), spec.players)
				if cell.is_empty():
					return {"error": "BAD_S0_ADDRESS"}
				active[key] = cell
				unpack(cell)
			return {"states": active}
		"stage":
			for key in req.cells:
				if active.has(key) or key != req.cells[key].id:
					return {"error": "BAD_STAGE"}
				shadow[key] = req.cells[key]
				unpack(shadow[key])
			return {"states": shadow}
		"seal":
			for key in shadow:
				shadow[key].players = req.players.get(key, {})
			return {"states": shadow}
		"discard":
			for key in shadow:
				particles.erase(key)
			shadow.clear()
			return {"keys": active.keys()}
		"activate":
			for key in req.keys_to_move:
				if not shadow.has(key):
					return {"error": "NO_SHADOW"}
				active[key] = shadow[key]
				shadow.erase(key)
			return {"keys": active.keys()}
		"retire":
			for key in req.keys_to_move:
				active.erase(key)
				particles.erase(key)
			return {"keys": active.keys()}
		"warm_player":
			return warm_player(req)
		"commit_player":
			return commit_player(req)
		"tick":
			return step(req)
	return {"error": "BAD_REQUEST"}

func warm_player(req: Dictionary) -> Dictionary:
	var sm := Transfer.new()
	var epoch := int(req.player.authority_epoch)
	var digest := JSON.stringify(req.player).sha256_text()
	if not sm.configure(req.source, epoch, req.player).success:
		return {"error": "SM1_CONFIG"}
	if not sm.begin_transfer(req.id, req.source, role, epoch).success:
		return {"error": "SM1_BEGIN"}
	if not sm.validate_warm_target(req.id, role, {"mode": "SHADOW", "checksum": digest,
			"private_canonical_truth": false, "persistence_owner": "EXTERNAL"}).success:
		return {"error": "SM1_WARM"}
	pending[req.id] = {"sm": sm, "source": req.source, "epoch": epoch, "player": req.player}
	return {"player": req.player}

func commit_player(req: Dictionary) -> Dictionary:
	var data: Dictionary = pending[req.id]
	var sm: RefCounted = data.sm
	var new_epoch := int(data.epoch) + 1
	if new_epoch != int(req.epoch):
		return {"error": "SM1_EPOCH"}
	var committed: Dictionary = sm.commit_ownership(req.id, data.source, role, data.epoch, new_epoch)
	if not committed.success:
		return {"error": committed.error_code}
	var token: String = committed.details.commit_token
	if not sm.retire_source(req.id, data.source, token).success \
			or not sm.activate_target(req.id, role, new_epoch, token).success \
			or not sm.authorize_write(role, new_epoch).success:
		return {"error": "SM1_ACTIVATE"}
	pending.erase(req.id)
	return {"epoch": new_epoch}

func step(req: Dictionary) -> Dictionary:
	var costs := {}
	var results := {}
	var proofs := {}
	if active.size() != req.routes.size():
		return {"error": "MISSING_CELL"}
	ghosts = req.ghosts
	# A manual lab already running when C launches can still send v1 ticks.
	var substeps: Dictionary = req.get("substeps", {})
	for live in [true, false]:
		var group: Dictionary = active if live else shadow
		for key in group:
			var started := Time.get_ticks_usec()
			var cell: Dictionary = group[key]
			if int(cell.tick) + 1 != int(req.tick):
				return {"error": "BAD_TICK"}
			if live:
				var route: Dictionary = req.routes[key]
				if route.size() != N3.ROUTE_FIELDS.size() or not route.has_all(N3.ROUTE_FIELDS) \
						or route.world_id != "world/mine" or route.region_id != "region/" + key \
						or route.lease_generation < 1 or route.route_revision < 1:
					return {"error": "BAD_N3_ROUTE"}
				if route.server_instance_id != identity or route.authority_id != "authority/" + role.to_lower():
					return {"error": "INSTANCE_MISMATCH"}
				proofs[key] = route
			# Both active and pre-warmed copies see the same input watermark.
			# Only active proposals carry a route and may enter durable admission.
			cell.players = req.players.get(key, {})
			for actor in cell.players:
				var code := Model.apply_input(cell, actor, req.inputs[actor])
				if live:
					results[actor] = code
			cell.tick = int(req.tick)
			for substep in int(substeps.get(key, 1)):
				Model.step_bodies(particles[key])
			cell.bodies = Marshalls.raw_to_base64(particles[key].to_byte_array())
			if live:
				costs[key] = Time.get_ticks_usec() - started
	return {"states": active, "shadow": shadow, "costs": costs, "results": results, "proofs": proofs, "ghost_count": ghosts.size()}
