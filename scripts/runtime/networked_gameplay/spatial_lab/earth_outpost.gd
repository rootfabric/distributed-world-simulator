extends RefCounted

# One connected Earth aggregate. Only typed data crosses the loopback boundary.
# The short-lived domain instances execute on a detached copy of the last commit.
const Graph = preload("res://scripts/runtime/networked_gameplay/m4/canonical_multiplayer_item_graph_service.gd")
const Mining = preload("res://scripts/runtime/networked_gameplay/p5/resource_mining_service_p5.gd")
const Resolver = preload("res://scripts/runtime/networked_gameplay/p3/earth_resource_spatial_resolver.gd")
const Authority = preload("res://scripts/construction/mvp/v0_p4_mvp_earth_outpost_authority.gd")
const Bridge = preload("res://scripts/runtime/networked_gameplay/m3/m3_construction_replication_bridge.gd")

static func pack(state: Dictionary) -> String:
	return Marshalls.raw_to_base64(var_to_bytes(state).compress(FileAccess.COMPRESSION_DEFLATE))

static func unpack(blob: String) -> Dictionary:
	var data := Marshalls.base64_to_raw(blob).decompress_dynamic(67108864, FileAccess.COMPRESSION_DEFLATE)
	var value = bytes_to_var(data) if not data.is_empty() else null
	return value if value is Dictionary else {}

static func capture(graph, mining, construction: Dictionary, players: Dictionary) -> Dictionary:
	var live: Dictionary = graph.create_snapshot()
	return {"items": graph.export_durable_state(), "item_replay": graph.export_replay_state(),
		"open": live.open_containers, "live_checksum": live.checksum,
		"resources": mining.export_durable_state(), "mining_replay": mining.export_replay_state(),
		"build": construction, "players": players}

static func restore(graph, mining, state: Dictionary) -> bool:
	return (graph.restore_durable_state(state.items).success
		and graph.restore_replay_state(state.item_replay).success
		and graph.restore_spatial_containers(state.open, state.live_checksum)
		and mining.restore_durable_state(state.resources).success
		and mining.restore_replay_state(state.mining_replay).success)

static func gateway(graph, snapshot: Dictionary, path: String, build: Dictionary) -> Dictionary:
	var prepared := Authority.prepare_workspace(path, build)
	if not prepared.success:
		return prepared
	var created := Authority.create_gateway(graph, snapshot.authority_owner_id, int(snapshot.authority_epoch), path)
	if not created.success:
		return created
	var loaded := Authority.restore_checkpoint(created.details, build)
	return created if loaded.success else loaded

static func run(blob: String, command: Dictionary = {}) -> Dictionary:
	var state := unpack(blob)
	if not state.has("items") or not state.has("build"):
		return {"error": "OUTPOST_SNAPSHOT"}
	var snapshot: Dictionary = state.items.snapshot
	var graph := Graph.new()
	var mining := Mining.new()
	var resolver := Resolver.new()
	var owner_id := String(snapshot.authority_owner_id)
	var epoch := int(snapshot.authority_epoch)
	if (not graph.setup(owner_id, epoch, {"playable_sandbox": snapshot.get("playable_sandbox", false)}).success
		or not resolver.setup().success or not mining.setup(owner_id, epoch, graph, resolver).success
		or not restore(graph, mining, state)):
		return {"error": "OUTPOST_RESTORE"}
	var parts := {}
	var bridge := Bridge.new()
	# Rehydrate M0 even when only staging a transfer. Its workspace is private
	# to this process and is always reset from the committed cut before use.
	if command.is_empty() or command.kind == "build":
		var path := "user://earth-spatial/%s" % OS.get_process_id()
		var created := gateway(graph, snapshot, path, state.build)
		if not created.success:
			return {"error": created.error_code}
		parts = created.details
		if not bridge.setup(parts.gateway).success:
			return {"error": "OUTPOST_GATEWAY"}
		bridge.restore_spatial_players(state.players)
	if command.is_empty():
		return {"items": snapshot.items.size(), "open": state.open.size(),
			"building_events": state.build.gateway.events.size(), "players": state.players.size(),
			"item_checksum": state.live_checksum, "construction_checksum": state.build.bundle_checksum}
	var result: Dictionary
	match command.kind:
		"item":
			result = graph.execute(command.actor, command.epoch, command.operation,
				command.action, command.payload, command.context)
		"mine":
			result = mining.mine(command.actor, command.operation, command.payload, command.position)
		"build":
			result = bridge.submit_player_command(command.actor, command.payload)
			if result.success:
				var checkpoint := Authority.capture_checkpoint(parts)
				if not checkpoint.success:
					return {"error": checkpoint.error_code}
				state.build = checkpoint.state
		_:
			return {"error": "OUTPOST_UNKNOWN_COMMAND"}
	var next := ""
	# M4/P5 persist terminal outcomes including rejections. Construction only
	# enters M6 for a newly accepted gateway command.
	var replay := bool(result.get("replay", false))
	if command.kind == "build" and result.success:
		replay = bool(result.details.result.get("replay", false))
	if not replay and result.get("error_code") != "OPERATION_REPLAY_CONFLICT" and (command.kind != "build" or result.success):
		next = pack(capture(graph, mining, state.build, state.players))
	return {"result": pack(result), "proposal": next, "operation": command.operation,
		"actor": command.actor, "kind": command.kind, "success": result.success, "replay": replay}
