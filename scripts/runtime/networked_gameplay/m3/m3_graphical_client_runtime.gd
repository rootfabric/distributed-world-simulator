extends "res://scripts/runtime/networked_gameplay/m3/m3_graphical_client_runtime_p2.gd"

signal resource_mining_updated(snapshot: Dictionary)
signal product_seam_updated(state: Dictionary)
signal earth_house_frame(packet: Dictionary)
signal earth_swing(event: Dictionary)
signal earth_probe_event(event: Dictionary)
signal vehicle_packet(packet: Dictionary)


func send_vehicle(kind: String,data: Dictionary) -> bool:
	if not _joined or OS.get_environment("DWS_EARTH_KART")!="1":
		return false
	if kind=="KART_DRIVE":
		return _send_on_channel(kind,data,RealtimeChannelPolicy.INPUT,"UNRELIABLE_SEQUENCED",false)
	return _send_on_channel(kind,data,RealtimeChannelPolicy.CONTROL,"RELIABLE_ORDERED",false)

const Probe = preload("res://scripts/world/earth/earth_probe.gd")
var probe_mode := -1
var probe_result := {}
signal earth_teleport_result(packet: Dictionary)
var last_teleport := {}
var _teleport_serial := 0
var _teleport_sent_ms := 0
signal earth_reset_result(packet: Dictionary)
signal earth_dig_event(event: Dictionary)
const Reset = preload("res://scripts/world/earth/earth_reset.gd")
var last_reset := {}
var earth_soil = null
const EarthMeter = preload("res://scripts/world/earth/earth_frame_meter.gd")
var _earth_sample := {}
var _sample_ms := 0
const MoonSite = preload("res://scripts/world/moon_range/site.gd")
var moon_soil = null
var moon_hill := preload("res://scripts/world/earth/hill/hill_session.gd").new()
var hill := preload("res://scripts/world/earth/hill/hill_session.gd").new()
var earth_frames := {}
var pending_timber := []
const TowerStream = preload("res://scripts/world/earth/earth_tower_stream.gd")
var _tower_retry := {}
var _earth_strike_serial := 0


var _next_focus := 0


func observe_surface(ground: Vector3) -> void:
	var now := Time.get_ticks_msec()
	if not _joined or earth_soil == null or now < _next_focus or not ground.is_finite():
		return
	_next_focus = now + 400
	_send_on_channel("EARTH_VIEW", {"point":[ground.x,ground.y,ground.z]},
		RealtimeChannelPolicy.CONTROL,"RELIABLE_ORDERED",false)


func request_earth_teleport(feet: Vector3, body := "earth") -> bool:
	if not _joined or earth_soil == null or not feet.is_finite():
		return false
	var now := Time.get_ticks_msec()
	if _teleport_serial != 0 and now - _teleport_sent_ms < 8000:
		return false
	_earth_strike_serial += 1
	var mm := (feet * 1000.0).round()
	if not _send_on_channel("EARTH_TELEPORT", {"serial":_earth_strike_serial, "body":body,"mm":[mm.x,mm.y,mm.z]},
			RealtimeChannelPolicy.CONTROL,"RELIABLE_ORDERED",false):
		return false
	_teleport_serial = _earth_strike_serial
	_teleport_sent_ms = now
	return true


func request_earth_reset(scope: String) -> bool:
	if not _joined or earth_soil == null:
		return false
	_earth_strike_serial += 1
	var proof := Reset.proof(get_local_player_id(),_transport_session_id,_earth_strike_serial,scope)
	if proof.is_empty():
		return false
	return _send_on_channel("EARTH_RESET",{"scope":scope,"serial":_earth_strike_serial,"proof":proof},
		RealtimeChannelPolicy.CONTROL,"RELIABLE_ORDERED",false)


func earth_probe(pitch: float, mode: int, fire: bool, sight := []) -> bool:
	if not _joined or OS.get_environment("DWS_EARTH_MVP") != "1":
		return false
	_earth_strike_serial += 1
	var serial := _earth_strike_serial
	pitch = snappedf(pitch,0.00001)
	return _send_on_channel("EARTH_STRIKE", {"pitch":pitch,"serial":serial,
		"tool":"probe","sight":sight,"mode":mode,"fire":fire,"proof":Probe.proof(get_local_player_id(),serial,mode,fire,_transport_session_id,pitch,sight)},
		RealtimeChannelPolicy.CONTROL,"RELIABLE_ORDERED",false)


func earth_strike(pitch: float, tool := "pickaxe", sight := []) -> bool:
	if not _joined or OS.get_environment("DWS_EARTH_MVP") != "1":
		return false
	# The dot product at the horizon may leave a sub-ulp residue. Keep
	# the wire value stable across the frame codec's JSON round trip.
	pitch = 0.0 if absf(pitch) < 0.000001 else pitch
	_earth_strike_serial += 1
	return _send_on_channel("EARTH_STRIKE", {"pitch":pitch, "serial":_earth_strike_serial, "tool":tool,"sight":sight},
		RealtimeChannelPolicy.CONTROL, "RELIABLE_ORDERED", false)


const ResourceMiningSnapshot = preload(
	"res://scripts/runtime/networked_gameplay/p3/resource_mining_snapshot.gd"
)
const ResourceMiningDelta = preload(
	"res://scripts/runtime/networked_gameplay/p3/resource_mining_delta.gd"
)
const User1ProductSeamState = preload(
	"res://scripts/runtime/networked_gameplay/user1/user1_product_seam_state.gd"
)

var _resource_mining_snapshot: Dictionary = {}
var _resource_snapshot_updates := 0
var _resource_delta_updates := 0
var _resource_rejections := 0
var _resource_resync_pending := false
var _resource_resync_requests_sent := 0
var _product_seam_state: Dictionary = {}
var _product_seam_updates := 0
var _product_seam_rejections := 0


func _reset_extended_reconnect_replica_state() -> void:
	probe_mode = -1
	probe_result.clear()
	last_reset.clear()
	last_teleport.clear()
	_teleport_serial = 0
	earth_frames.clear()
	pending_timber.clear()
	_earth_sample.clear()
	_tower_retry.clear()
	_resource_mining_snapshot.clear()
	_resource_snapshot_updates = 0
	_resource_delta_updates = 0
	_resource_rejections = 0
	_resource_resync_pending = false
	_resource_resync_requests_sent = 0
	_product_seam_state.clear()
	_product_seam_updates = 0
	_product_seam_rejections = 0


func setup(config: Dictionary) -> Dictionary:
	var earth_mvp := OS.get_environment("DWS_EARTH_MVP") == "1"
	# At 60 Hz normal range snapshots are a few ticks apart. Bound speculative
	# travel when the local server stalls, without throttling input packets.
	_prediction_lead_limit_ticks = 8 if earth_mvp else 0
	if earth_mvp:
		earth_soil = preload("res://scripts/world/earth/earth_excavation.gd").new()
		hill.setup(earth_soil)
		moon_soil = preload("res://scripts/world/moon_range/terrain.gd").new()
		MoonSite.configure(moon_hill,moon_soil)
	_resource_mining_snapshot.clear()
	_resource_snapshot_updates = 0
	_resource_delta_updates = 0
	_resource_rejections = 0
	_resource_resync_pending = false
	_resource_resync_requests_sent = 0
	_product_seam_state.clear()
	_product_seam_updates = 0
	_product_seam_rejections = 0
	return super.setup(config)


func _accept_compact_snapshot(snapshot: Dictionary) -> void:
	var updates_before := _compact_snapshot_updates
	var clock_updates_before := _compact_snapshot_clock_updates
	var rejections_before := _compact_snapshot_rejections
	super._accept_compact_snapshot(snapshot)
	var accepted_newer_snapshot := _compact_snapshot_updates > updates_before
	var accepted_clock_update := _compact_snapshot_clock_updates > clock_updates_before
	var rejected := _compact_snapshot_rejections > rejections_before
	if (
		not rejected
		and (accepted_newer_snapshot or accepted_clock_update)
		and _last_error_code == "MULTIPLAYER_SAME_REVISION_MUTATION"
	):
		_last_error_code = ""


func earth_performance() -> Dictionary:
	if not _joined or Time.get_ticks_msec()-_sample_ms>=EarthMeter.STALE_MS:
		return {}
	return _earth_sample


func _handle_message(payload: Dictionary) -> void:
	var message_type := String(payload.get("type", ""))
	match message_type:
		"KART_FRAME","KART_BASE","KART_NOTE":
			if _joined:
				vehicle_packet.emit(payload)
		"EARTH_PERF":
			if earth_soil!=null and _joined:
				_sample_ms = Time.get_ticks_msec()
				_earth_sample = {"fps":int(payload.fps),"peak_ms":int(payload.peak_ms),
					"active_bodies":int(payload.active_bodies),
					"moving":int(payload.moving),"parked":int(payload.parked)}
		"EARTH_TELEPORT_RESULT":
			if earth_soil == null or _teleport_serial == 0 or payload.get("serial") != _teleport_serial:
				return
			_teleport_serial = 0
			last_teleport = payload.duplicate(true)
			earth_teleport_result.emit(last_teleport)
		"EARTH_RESET_RESULT":
			if earth_soil == null:
				return
			if not payload.has("error"):
				if payload.get("scope") not in Reset.SCOPES and not Reset.is_surface(payload.get("scope","")):
					return
				if payload.scope in ["voxels","all"]:
					earth_soil.reset_terrain()
				if not String(payload.scope).begins_with("hill") and not Reset.is_surface(payload.scope):
					probe_result.clear()
				last_reset = {"scope":payload.scope,"serial":payload.serial}
			earth_reset_result.emit(payload)
		"EARTH_DIG":
			if moon_soil != null and payload.get("mode") in ["lunar_cut","lunar_page"]:
				if not moon_soil.receive(payload):
					push_error("MOON_EDIT_STREAM_INVALID")
				elif payload.mode == "lunar_cut":
					earth_dig_event.emit(moon_soil.last)
			elif earth_soil != null and payload.get("mode") in ["hill","hill_motion"]:
				var lunar: bool = payload.get("body","earth") == "moon"
				var site = moon_hill if lunar else hill
				if site.receive(payload,moon_soil if lunar else earth_soil):
					earth_dig_event.emit(site.h.receipt.merged({"body":"moon" if lunar else "earth"}))
			elif earth_soil != null and earth_soil.receive(payload) and payload.mode == "cut":
				earth_dig_event.emit(earth_soil.last)
		"EARTH_DIG_MISS":
			if earth_soil != null:
				earth_dig_event.emit(payload)
		"EARTH_OBJECTS":
			if earth_soil != null and payload.get("objects") is Dictionary:
				earth_soil.receive_objects(payload.objects)
				earth_soil.fixture_damage = payload.get("fixtures",{})
		"EARTH_HOUSE_FRAME":
			if OS.get_environment("DWS_EARTH_MVP") == "1" and payload.get("stats") is Dictionary:
				_accept_house_frame(payload)
		"EARTH_PROBE":
			if OS.get_environment("DWS_EARTH_MVP") == "1":
				if payload.kind == "mode":
					probe_mode = int(payload.mode)
				elif payload.kind == "impact":
					probe_result = payload
				earth_probe_event.emit(payload)
		"EARTH_SWING":
			if OS.get_environment("DWS_EARTH_MVP") == "1":
				if payload.has("wood") and earth_swing.get_connections().is_empty():
					pending_timber.append(payload.wood)
				else:
					earth_swing.emit(payload)
		"PRODUCT_SEAM_STATE":
			_accept_product_seam_state(Dictionary(payload.get("state", {})))
			return
		"RESOURCE_SNAPSHOT":
			_accept_resource_snapshot(Dictionary(payload.get("snapshot", {})))
			return
		"RESOURCE_DELTA":
			_accept_resource_delta(Dictionary(payload.get("delta", {})))
			return
		_:
			super._handle_message(payload)


func _accept_product_seam_state(state: Dictionary) -> void:
	var validation: Dictionary = User1ProductSeamState.validate(state)
	if not bool(validation.get("success", false)):
		_product_seam_rejections += 1
		_last_error_code = String(
			validation.get("error_code", "USER1_PRODUCT_SEAM_STATE_REJECTED")
		)
		return
	var player_id := String(state.get("logical_player_id", "")).strip_edges().to_lower()
	var crossings := int(state.get("crossings", -1))
	var roundtrips := int(state.get("roundtrips", -1))
	if player_id != _logical_player_id:
		_product_seam_rejections += 1
		_last_error_code = "USER1_PRODUCT_SEAM_PLAYER_MISMATCH"
		return
	if not _product_seam_state.is_empty():
		if (
			crossings < int(_product_seam_state.get("crossings", 0))
			or roundtrips < int(_product_seam_state.get("roundtrips", 0))
		):
			_product_seam_rejections += 1
			_last_error_code = "USER1_PRODUCT_SEAM_STATE_STALE"
			return
	_product_seam_state = state.duplicate(true)
	_product_seam_updates += 1
	if _last_error_code.begins_with("USER1_PRODUCT_SEAM_"):
		_last_error_code = ""
	product_seam_updated.emit(_product_seam_state.duplicate(true))


func get_product_seam_state() -> Dictionary:
	return _product_seam_state.duplicate(true)


func _accept_resource_snapshot(snapshot: Dictionary) -> void:
	if snapshot.is_empty():
		return
	var validation := ResourceMiningSnapshot.validate(snapshot)
	if not bool(validation.get("success", false)):
		_resource_rejections += 1
		_last_error_code = String(validation.get("error_code", "RESOURCE_SNAPSHOT_REJECTED"))
		return
	if not _resource_mining_snapshot.is_empty():
		var current_generation := int(_resource_mining_snapshot.get("generation", -1))
		var incoming_generation := int(snapshot.get("generation", -1))
		if incoming_generation < current_generation:
			_resource_rejections += 1
			_last_error_code = "RESOURCE_STALE_SNAPSHOT"
			return
		if incoming_generation == current_generation:
			if String(snapshot.get("checksum", "")) != String(_resource_mining_snapshot.get("checksum", "")):
				_resource_rejections += 1
				_last_error_code = "RESOURCE_SAME_GENERATION_MUTATION"
				_request_resource_resync(_last_error_code)
				return
			_resource_resync_pending = false
			return
	_resource_mining_snapshot = snapshot.duplicate(true)
	_resource_snapshot_updates += 1
	_resource_resync_pending = false
	if _last_error_code.begins_with("RESOURCE_"):
		_last_error_code = ""
	resource_mining_updated.emit(_resource_mining_snapshot.duplicate(true))


func _accept_resource_delta(delta: Dictionary) -> void:
	if delta.is_empty() or _resource_mining_snapshot.is_empty():
		_resource_rejections += 1
		_last_error_code = "RESOURCE_DELTA_WITHOUT_BASE"
		_request_resource_resync(_last_error_code)
		return
	var applied := ResourceMiningDelta.apply(_resource_mining_snapshot, delta)
	if not bool(applied.get("success", false)):
		_resource_rejections += 1
		_last_error_code = String(applied.get("error_code", "RESOURCE_DELTA_REJECTED"))
		_request_resource_resync(_last_error_code)
		return
	_resource_mining_snapshot = Dictionary(
		applied.get("details", {}).get("snapshot", {})
	).duplicate(true)
	_resource_delta_updates += 1
	_resource_resync_pending = false
	if _last_error_code.begins_with("RESOURCE_"):
		_last_error_code = ""
	resource_mining_updated.emit(_resource_mining_snapshot.duplicate(true))


func _request_resource_resync(reason: String) -> void:
	if _resource_resync_pending or not _joined:
		return
	var operation_id := "operation/v0-p3/%s/resource-resync/%d" % [
		_logical_player_id,
		Time.get_ticks_msec(),
	]
	if _send_on_channel(
		"RESOURCE_RESYNC_REQUEST",
		{
			"operation_id": operation_id,
			"logical_player_id": _logical_player_id,
			"current_generation": int(_resource_mining_snapshot.get("generation", 0)),
			"current_checksum": String(_resource_mining_snapshot.get("checksum", "")),
			"reason": reason,
		},
		RealtimeChannelPolicy.RESYNC,
		"RELIABLE_ORDERED",
		false
	):
		_resource_resync_pending = true
		_resource_resync_requests_sent += 1


func execute_resource_mine_async(
	resource_node_id: String,
	requested_units: int = 1,
	operation_id: String = ""
) -> Dictionary:
	if not is_ready():
		return _failure("V0_P3_CLIENT_NOT_READY")
	var op := operation_id.strip_edges()
	if op.is_empty():
		op = "operation/v0-p3/%s/mine/async/%d/%d/%d" % [
			_logical_player_id,
			OS.get_process_id(),
			Time.get_ticks_msec(),
			_message_sequence + 1,
		]
	if _async_pending_operations.has(op) or _awaited_command_ids.has(op):
		return _failure("ASYNC_OPERATION_ALREADY_PENDING", {"operation_id": op})
	if not _send_on_channel(
		"RESOURCE_COMMAND",
		{
			"logical_player_id": _logical_player_id,
			"ownership_epoch": _ownership_epoch,
			"operation_id": op,
			"payload": {
				"resource_node_id": resource_node_id.strip_edges().to_lower(),
				"requested_units": requested_units,
			},
		},
		RealtimeChannelPolicy.CONTROL,
		"RELIABLE_ORDERED",
		true
	):
		_discard_operation_timer(op)
		return _failure("V0_P3_RESOURCE_COMMAND_SEND_FAILED")
	_async_pending_operations[op] = {
		"command_type": "resource.mine",
		"started_ms": Time.get_ticks_msec(),
	}
	return _success({
		"operation_id": op,
		"command_type": "resource.mine",
		"pending": true,
	})


func execute_resource_mine_blocking(
	resource_node_id: String,
	requested_units: int = 1,
	operation_id: String = ""
) -> Dictionary:
	if not is_ready():
		return _failure("V0_P3_CLIENT_NOT_READY")
	var op := operation_id.strip_edges()
	if op.is_empty():
		op = "operation/v0-p3/%s/mine/%d/%d" % [
			_logical_player_id,
			OS.get_process_id(),
			Time.get_ticks_msec(),
		]
	_command_results.erase(op)
	_awaited_command_ids[op] = true
	if not _send_on_channel(
		"RESOURCE_COMMAND",
		{
			"logical_player_id": _logical_player_id,
			"ownership_epoch": _ownership_epoch,
			"operation_id": op,
			"payload": {
				"resource_node_id": resource_node_id.strip_edges().to_lower(),
				"requested_units": requested_units,
			},
		},
		RealtimeChannelPolicy.CONTROL,
		"RELIABLE_ORDERED",
		true
	):
		_awaited_command_ids.erase(op)
		return _failure("V0_P3_RESOURCE_COMMAND_SEND_FAILED")
	var started := Time.get_ticks_msec()
	while Time.get_ticks_msec() - started <= _command_timeout_ms:
		_poll_blocking_once()
		if _command_results.has(op):
			var result: Dictionary = _command_results[op]
			_command_results.erase(op)
			_awaited_command_ids.erase(op)
			if String(result.get("status", "")) != "SUCCEEDED":
				return _failure(String(result.get("error_code", "RESOURCE_MINE_REJECTED")), result)
			return _success({"operation_id": op, "result": result})
		OS.delay_msec(2)
	_awaited_command_ids.erase(op)
	_discard_operation_timer(op)
	return _failure("V0_P3_RESOURCE_COMMAND_TIMEOUT")


func get_resource_mining_snapshot() -> Dictionary:
	return _resource_mining_snapshot.duplicate(true)


func get_report() -> Dictionary:
	var report: Dictionary = super.get_report()
	report["user1_product_seam"] = {
		"state": _product_seam_state.duplicate(true),
		"updates": _product_seam_updates,
		"rejections": _product_seam_rejections,
	}
	report["v0_p3_resource_mining"] = {
		"snapshot_updates": _resource_snapshot_updates,
		"delta_updates": _resource_delta_updates,
		"rejections": _resource_rejections,
		"resync_pending": _resource_resync_pending,
		"resync_requests_sent": _resource_resync_requests_sent,
		"generation": int(_resource_mining_snapshot.get("generation", 0)),
		"checksum": String(_resource_mining_snapshot.get("checksum", "")),
	}
	return report


func _accept_house_frame(payload: Dictionary) -> void:
	var site := int(payload.stats.site)
	if payload.has("base"):
		# Keep a bounded complete state even before the renderer connects.
		var stream: TowerStream = earth_frames.get(site,{}).get("projection")
		if stream==null:
			stream = TowerStream.new()
		if not stream.accept(payload):
			var now := Time.get_ticks_msec()
			if now>=_tower_retry.get(site,0):
				_tower_retry[site] = now+1000
				_send_on_channel("EARTH_HOUSE_RESYNC",{"site":site},
					RealtimeChannelPolicy.RESYNC,"RELIABLE_ORDERED",false)
			return
		payload = {"stats":stream.stats,"projection":stream}
	earth_frames[site] = payload
	earth_house_frame.emit(payload)
