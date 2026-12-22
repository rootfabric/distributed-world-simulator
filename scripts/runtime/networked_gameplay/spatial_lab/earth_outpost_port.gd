extends RefCounted

const Outpost = preload("res://scripts/runtime/networked_gameplay/spatial_lab/earth_outpost.gd")

var runtime: WeakRef
var link
var digest := ""
var sessions := {}
var pending := ""
var proposed := ""
var command_started := 0
var reply_received := 0
var mirror_ready := 0
var operation_kind := ""

func bind(server, connection) -> void:
	runtime = weakref(server)
	link = connection
	server._service.get_canonical_item_graph_port().spatial_executor = self
	server._service.get_resource_mining_port().spatial_executor = self

# M3 admits sessions and restores the M6 save. Only boot and membership
# changes may seed the owner, with the last observed digest as a precondition.
func sync_sessions() -> bool:
	var server = runtime.get_ref()
	var players: Dictionary = server._construction_bridge.spatial_players()
	if not digest.is_empty() and sessions == players:
		return true
	if not pending.is_empty():
		return false
	var saved := Outpost.Authority.capture_checkpoint(server._durable_construction)
	if not saved.success:
		return false
	var blob := Outpost.pack(Outpost.capture(server._service.get_canonical_item_graph_port(),
		server._service.get_resource_mining_port(), saved.state, players))
	var answer: Dictionary = link.call_worker({"op": "outpost_bind", "base": digest, "blob": blob})
	if answer.get("digest") != blob.sha256_text():
		return false
	sessions = players
	digest = answer.digest
	link.projection_dirty = true
	return true

func execute(actor: String, epoch: int, operation: String, kind: String, payload: Dictionary, context: Dictionary) -> Dictionary:
	return submit({"kind": "item", "actor": actor, "epoch": epoch, "operation": operation,
		"action": kind, "payload": payload, "context": context})

func mine(actor: String, operation: String, payload: Dictionary, position: Dictionary) -> Dictionary:
	return submit({"kind": "mine", "actor": actor, "operation": operation,
		"payload": payload, "position": position})

func fail(reason: String = "OUTPOST_AUTHORITY_LOST") -> Dictionary:
	link.failed = true
	runtime.get_ref()._enter_persistence_failure(reason)
	return {"success": false, "error_code": reason}

func submit(command: Dictionary) -> Dictionary:
	if not pending.is_empty() or command.operation.is_empty() or not sync_sessions():
		return fail()
	command_started = Time.get_ticks_usec()
	operation_kind = command.kind
	var region := ""
	if command.kind == "item" and OS.get_environment("DWS_EARTH_MVP") == "1":
		var seam: Dictionary = runtime.get_ref()._service.get_product_seam_state(command.actor)
		region = "B" if seam.region_id == "region/user1/b" else "A"
	var answer: Dictionary = link.call_worker({"op": "outpost_execute", "base": digest, "region": region,
		"operation": command.operation, "actor": command.actor, "kind": command.kind,
		"command": Outpost.pack(command)})
	reply_received = Time.get_ticks_usec()
	if answer.get("operation") != command.operation or not answer.has("result"):
		return fail()
	var result := Outpost.unpack(answer.result)
	if not result.has("success") or result.success != answer.get("success"):
		return fail()
	if answer.proposal.is_empty():
		return result
	var state := Outpost.unpack(answer.proposal)
	var server = runtime.get_ref()
	if state.get("players") != sessions or not Outpost.restore(server._service.get_canonical_item_graph_port(),
		server._service.get_resource_mining_port(), state):
		return fail("OUTPOST_PROPOSAL_RESTORE")
	if command.kind == "build":
		var root: String = server._v0_p4_composition_report.repository_root
		# The adapter caches the construct store at setup. Replace that view
		# together with the gateway when the worker advances M0.
		var created := Outpost.gateway(server._service.get_canonical_item_graph_port(),
			state.items.snapshot, root, state.build)
		if not created.success:
			return fail(created.error_code)
		var bridge := Outpost.Bridge.new()
		if not bridge.setup(created.details.gateway).success:
			return fail("OUTPOST_BRIDGE_INIT")
		bridge.restore_spatial_players(sessions)
		server._durable_construction = created.details
		server._construction_bridge = bridge
	pending = command.operation
	proposed = answer.proposal.sha256_text()
	mirror_ready = Time.get_ticks_usec()
	return result

# Called at the durable M6 boundary, before either sync or async publication.
func confirm(operation: String) -> bool:
	if pending.is_empty() or pending != operation:
		return true
	var durable := Time.get_ticks_usec()
	var answer: Dictionary = link.call_worker({"op": "outpost_commit", "operation": operation,
		"base": digest, "digest": proposed})
	if answer.get("digest") != proposed:
		fail()
		return false
	# Include the whole admission-to-M6 interval (writer waits and async
	# queueing included). No player IDs, commands or payloads in this event.
	var confirmed := Time.get_ticks_usec()
	runtime.get_ref()._debug_event("OUTPOST_TIMING", {
		"kind": operation_kind, "worker_rpc_ms": (reply_received - command_started) / 1000.0,
		"mirror_ms": (mirror_ready - reply_received) / 1000.0,
		"until_durable_ms": (durable - mirror_ready) / 1000.0,
		"publish_ms": (confirmed - durable) / 1000.0,
		"total_ms": (confirmed - command_started) / 1000.0})
	digest = proposed
	pending = ""
	proposed = ""
	link.projection_dirty = true
	return true
