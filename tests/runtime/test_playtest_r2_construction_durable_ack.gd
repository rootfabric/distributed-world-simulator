extends "res://tests/runtime/test_playtest_r1_mining_durable_ack.gd"

# Same transport recorder and real M6 store as the mining failure tests.
const Authority = preload("res://scripts/construction/mvp/v0_p4_mvp_earth_outpost_authority.gd")
const Command = preload("res://scripts/construction/multiplayer/construction_multiplayer_command.gd")
const Grant = preload("res://scripts/construction/multiplayer/construction_multiplayer_permission_grant.gd")

func _run() -> void:
	for mode in ["normal", "disk_failure", "lost_ack"]:
		_build_case(mode)
	for reason in failures:
		push_error(reason)
	print("PLAYTEST_R2_CONSTRUCTION: %s assertions=%d failures=%d" % [
		"PASS" if failures.is_empty() else "FAIL", assertions, failures.size()])
	quit(0 if failures.is_empty() else 1)


func _open(path: String, construction_enabled: bool = true) -> RecordingServer:
	var udp := PacketPeerUDP.new()
	_check(udp.bind(0, "127.0.0.1") == OK, "free port")
	var port := udp.get_local_port()
	udp.close()
	var server := RecordingServer.new()
	root.add_child(server)
	var setup: Dictionary = server.setup({"host": "127.0.0.1", "port": port,
		"world_id": "earth", "playable_sandbox": true, "product_seam_enabled": true,
		"enable_v0_p4_construction": construction_enabled,
		"persistence_root": path})
	_check(setup.get("success", false), "open %s" % str(setup.get("error_code")))
	if not setup.get("success", false):
		server.free()
		return null
	server.set_process(false)
	return server


func _build_case(label: String) -> void:
	var path := OS.get_environment("DWS_TEST_ARTIFACT_ROOT")
	if path.is_empty():
		path = ProjectSettings.globalize_path("user://test-artifacts")
	path = path.path_join("build-%s-%d" % [label, Time.get_ticks_usec()])
	var server := _open(path)
	if server == null:
		return
	server.set("_peer_compatibility", {PEER: {"session_id": SESSION}})
	server.call("_handle_message", PEER, SESSION, {"type": "JOIN", "logical_player_id": "b", "operation_id": "operation/mining/join"})
	var service = server.get("_service")
	var epoch := int(service.get_player("b").get("ownership_epoch", 0))
	var resolver = Resolver.new()
	resolver.setup()
	var node: Dictionary = service.get_resource_mining_port().get_node(NODE)
	var target: Dictionary = resolver.resolve_planar(node["spatial"])["details"]["planar_position"]
	for step in range(6):
		var pos: Dictionary = service.get_player("b")["position"]
		var dx := float(target["x"]) - float(pos["x"])
		var dz := float(target["z"]) - float(pos["z"])
		if Vector2(dx, dz).length() < 0.25:
			break
		var moved: Dictionary = service.move_player("b", SESSION, epoch, step + 1,
			clampf(dx, -9.0, 9.0), clampf(dz, -9.0, 9.0), "operation/mining/approach/%d" % step)
		_check(bool(moved.get("success", false)), label + " canonical approach " + str(moved))
	var equipped: Dictionary = service.handle_canonical_item_command("b", SESSION, epoch,
		"operation/mining/equip", "item.equip", {"item_id": "item/player/b/p5-mining-tool", "slot_id": "tool/main"})
	_check(bool(equipped.get("success", false)), label + " canonical tool")
	server.messages.clear()
	server.call("_handle_resource_command", PEER, SESSION, {
		"type": "RESOURCE_COMMAND", "operation_id": "operation/mining/mine", "ownership_epoch": epoch,
		"payload": {"resource_node_id": NODE, "requested_units": 3}})
	var graph = service.get_canonical_item_graph_port()
	var bridge = server.get("_construction_bridge")
	var initial: Dictionary = bridge.get_snapshot_packet().state_bundle
	_check(_ore(graph, "b") == 3, label + " mined three")
	var command := _command(bridge.get_player_session("b"), 0, label, initial)
	var payload := {"operation_id": "operation/test/build", "command": command}
	server.messages.clear()
	server.fail_disk = label == "disk_failure"
	server.reject_result = label == "lost_ack"
	server.call("_handle_construction_command", PEER, SESSION, payload)
	var built: Dictionary = bridge.get_snapshot_packet().state_bundle
	_check(_ore(graph, "b") == 1 and initial.checksum != built.checksum, label + " executed once")
	_check(_success_count(server) == int(label == "normal"), label + " acknowledgement")
	if label == "disk_failure":
		_check(server.get("_fatal_persistence_failure"), "failed commit stops authority")
		_check(server.get("_v0_p4_publication_batches") == 0, "no optimistic broadcast")
	else:
		var adapter = server.get("_recovery_authority")
		var frozen: Dictionary = adapter.capture_frozen_gameplay_source_for_worker()
		var wrapped: Dictionary = adapter.wrap_frozen_gameplay_source(frozen)
		_check(wrapped.current_snapshot.domain_components.earth_outpost.bundle_checksum == built.checksum,
			"movement worker includes committed build")
		var saved: Dictionary = adapter.construction_checkpoint()
		saved.gateway.checksum = "tampered"
		_check(not Authority.restore_checkpoint(server.get("_durable_construction"), saved).success, "tamper detected")
	if label == "normal":
		server.call("_handle_construction_command", PEER, SESSION, payload)
		_check(_success_count(server) == 2, "same outcome on replay")
		_check(server.get("_v0_p4_publication_batches") == 1, "no duplicate publication")
		_check(_ore(graph, "b") == 1, "no duplicate debit")
		var conflict := payload.duplicate(true)
		conflict.command.command_id += "-changed"
		server.call("_handle_construction_command", PEER, SESSION, conflict)
		_check(_success_count(server) == 2 and _ore(graph, "b") == 1, "conflict rejected")
		var alias := payload.duplicate(true)
		alias.operation_id += "-alias"
		server.call("_handle_construction_command", PEER, SESSION, alias)
		_check(_success_count(server) == 2 and not service.has_durable_replay_operation(alias.operation_id),
			"same command cannot claim another operation")
		server.call("_handle_resource_command", PEER, SESSION, {
			"operation_id": payload.operation_id, "ownership_epoch": epoch,
			"payload": {"resource_node_id": NODE, "requested_units": 1}})
		server.call("_handle_item_command", PEER, SESSION, {
			"operation_id": payload.operation_id, "ownership_epoch": epoch,
			"command_type": "item.unequip", "payload": {"slot_id": "tool/main"}})
		_check(not server.get("_fatal_persistence_failure") and _ore(graph, "b") == 1, "cross-domain conflict safe")
		_check(_success_count(server) == 2, "no cross-domain success")
	# A later graceful flush must not mask a missing command checkpoint.
	server.fail_disk = true
	server.stop()
	server.free()
	var restored := _open(path)
	if restored == null:
		return
	var recovered = restored.get("_service")
	var restored_bundle: Dictionary = restored.get("_construction_bridge").get_snapshot_packet().state_bundle
	var committed := label != "disk_failure"
	_check(restored_bundle.checksum == (built.checksum if committed else initial.checksum), label + " correct bundle")
	_check(_ore(recovered.get_canonical_item_graph_port(), "b") == (1 if committed else 3), label + " correct material")
	_check(recovered.has_durable_replay_operation(payload.operation_id) == committed, label + " correct receipt")
	if committed:
		var session := "transport-session/mining/b/2"
		restored.set("_peer_compatibility", {PEER: {"session_id": session}})
		restored.call("_handle_message", PEER, session, {"type": "JOIN", "logical_player_id": "b", "operation_id": "operation/mining/rejoin"})
		restored.messages.clear()
		restored.call("_handle_construction_command", PEER, SESSION, payload)
		_check(_success_count(restored) == 0, "stale connection rejected")
		restored.call("_handle_construction_command", PEER, session, payload)
		_check(_success_count(restored) == 1, label + " old receipt on new transport")
		_check(restored.get("_v0_p4_publication_batches") == 0, "no repeated event on recovery")
		_check(_ore(recovered.get_canonical_item_graph_port(), "b") == 1, "no repeated debit on recovery")
	restored.stop()
	restored.free()
	if label == "normal":
		var disabled := _open(path, false)
		if disabled == null:
			return
		_check(disabled.get("_durable_construction").is_empty(), "construction is disabled")
		var fresh_session := "transport-session/mining/b/3"
		disabled.set("_peer_compatibility", {PEER: {"session_id": fresh_session}})
		disabled.call("_handle_message", PEER, fresh_session, {"type": "JOIN", "logical_player_id": "b",
			"operation_id": "operation/mining/rejoin-disabled"})
		disabled.messages.clear()
		disabled.call("_handle_resource_command", PEER, fresh_session, {
			"operation_id": payload.operation_id,
			"ownership_epoch": disabled.get("_service").get_player("b").ownership_epoch,
			"payload": {"resource_node_id": NODE, "requested_units": 1}})
		_check(not disabled.get("_fatal_persistence_failure"), "receipt protected without live gateway")
		_check(disabled.messages.back().data.error_code == "OPERATION_REPLAY_CONFLICT", "old build id remains reserved")
		disabled.stop()
		disabled.free()


func _command(session: Dictionary, seq: int, suffix: String, bundle: Dictionary) -> Dictionary:
	return Command.create("multiplayer-command/v0-p4/p4-5/%s"%suffix,String(session.client_id),String(session.session_id),int(session.session_epoch),seq,Grant.ACTION_BUILD,Authority.CONSTRUCT_ID,_construct_checksum(bundle),int(bundle.server_generation),int(session.permission_epoch),{"build_plan_id":Authority.BUILD_PLAN_ID,"stage_index":0,"operation_id":"operation/v0-p4/p4-5/build/%s"%suffix,"provided_capabilities":["FASTEN"],"options":{}})
func _construct_checksum(bundle: Dictionary) -> String:
	for row in bundle.get("constructs",[]): if row is Dictionary and String(row.get("construct_id","")) == Authority.CONSTRUCT_ID: return String(row.get("checksum",""))
	return ""
func _ore(graph, player: String) -> int:
	var n:=0
	for row in graph.create_snapshot().get("items",[]):
		if row is Dictionary and String(row.get("definition_id","")) == "item/ore":
			var l: Dictionary = row.get("location",{}); if String(l.get("kind","")) == "INVENTORY" and String(l.get("player_id","")) == player: n += int(row.get("quantity",0))
	return n
