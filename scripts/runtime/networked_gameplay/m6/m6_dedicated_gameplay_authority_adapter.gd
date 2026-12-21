extends RefCounted

const Utils = preload("res://scripts/network/contracts/network_contract_utils.gd")
const EntitySnapshot = preload("res://scripts/network/contracts/entity_snapshot_envelope.gd")

const SCHEMA := "planet_simulator.m6_dedicated_gameplay_authority_adapter.v1"
const ENTITY_ID := "aggregate/m6/dedicated-gameplay"
const ENTITY_TYPE := "networked_gameplay_runtime"

# Detached at the construction commit, never read live gateway state on a worker.
var _construction: Dictionary = {}
var _service
var _logical_session_id := "session/m6/dedicated"


func setup(service_reference, logical_session_id: String = "session/m6/dedicated") -> Dictionary:
	if service_reference == null:
		return _failure("M6_GAMEPLAY_SERVICE_REQUIRED")
	for method_name in ["export_durable_state", "restore_durable_state", "validate_durable_state", "get_report"]:
		if not service_reference.has_method(method_name):
			return _failure("M6_GAMEPLAY_SERVICE_METHOD_MISSING", {"method": method_name})
	var normalized_session := logical_session_id.strip_edges().to_lower()
	if not _is_canonical_id(normalized_session):
		return _failure("INVALID_M6_LOGICAL_SESSION_ID")
	_service = service_reference
	_logical_session_id = normalized_session
	return _success()


func stage_construction(state: Dictionary) -> void:
	_construction = state.duplicate(true)


func construction_checkpoint() -> Dictionary:
	return _construction.duplicate(true)


static func _components(durable: Dictionary, construction: Dictionary) -> Dictionary:
	var components := {
		"networked_gameplay_state": durable,
		"durable_state_checksum": String(durable.get("checksum", "")),
	}
	if not construction.is_empty():
		components["earth_outpost"] = construction
	return components


func export_recovery_state() -> Dictionary:
	if _service == null:
		return {}
	var durable_state: Dictionary = _service.export_durable_state()
	if durable_state.is_empty():
		return {}
	var authority_owner_id := String(durable_state.get("authority_owner_id", ""))
	var authority_epoch := int(durable_state.get("authority_epoch", 0))
	var state_revision := int(durable_state.get("revision", 0))
	var server_tick := int(durable_state.get("server_tick", 0))
	var snapshot := EntitySnapshot.normalize(EntitySnapshot.create(
		"snapshot/m6/dedicated/%d" % state_revision,
		ENTITY_ID,
		ENTITY_TYPE,
		state_revision,
		authority_owner_id,
		authority_epoch,
		server_tick,
		_spatial_ref(server_tick),
		{"region_id": String(durable_state.get("region_id", ""))},
		{},
		_components(durable_state, _construction)
	))
	if snapshot.is_empty():
		return {}
	return {
		"schema": SCHEMA,
		"authority_owner_id": authority_owner_id,
		"authority_epoch": authority_epoch,
		"server_tick": server_tick,
		"session_id": _logical_session_id,
		"current_snapshot": snapshot,
		"durable_state_checksum": String(durable_state.get("checksum", "")),
	}


# R3C.4 R2, PERIODIC ONLY. Captured on the authoritative server thread:
# export_durable_state() already returns a detached JSON-safe durable DTO.
# Envelope normalization and repeated full-snapshot hashing are deferred to
# the SAME existing checkpoint worker. No live service/Node crosses threads.
func capture_frozen_gameplay_source_for_worker() -> Dictionary:
	if _service == null:
		return {}
	var durable: Dictionary = _service.export_durable_state()
	if durable.is_empty():
		return {}
	return _frozen_source(durable)


func _frozen_source(durable: Dictionary) -> Dictionary:
	var source := {"durable_state": durable, "logical_session_id": _logical_session_id}
	if not _construction.is_empty():
		source["earth_outpost"] = construction_checkpoint()
	return source


# R3C.4 R3.1b P0: opt-in per-domain timers; the source is still captured in
# ONE quiescent authoritative frame and the same R2 writer clones it.
func capture_frozen_gameplay_source_r31b_profiled() -> Dictionary:
	if _service == null or not _service.has_method("export_durable_state_r31b_profiled"):
		return {}
	var observed: Dictionary = _service.export_durable_state_r31b_profiled()
	var durable: Dictionary = Dictionary(observed.get("value", {}))
	if durable.is_empty():
		return {}
	return {
		"frozen_gameplay": _frozen_source(durable),
		"stages": Dictionary(observed.get("stages", {})),
	}


# Pure worker-side version of the accepted export_recovery_state envelope.
# Inputs MUST be deep-copied by AsyncCheckpointWriter before the semaphore.
# On invalid DTO, fail closed; never write a partially wrapped checkpoint.
static func wrap_frozen_gameplay_source(frozen: Dictionary) -> Dictionary:
	var raw_value = frozen.get("durable_state", null)
	if not raw_value is Dictionary:
		return {}
	var durable: Dictionary = Dictionary(raw_value)
	if durable.is_empty():
		return {}
	var session_id: String = String(frozen.get("logical_session_id", ""))
	if session_id.is_empty() or session_id != session_id.strip_edges().to_lower():
		return {}
	for ch in session_id:
		if not (
			(ch >= "a" and ch <= "z") or (ch >= "0" and ch <= "9")
			or ch in ["/", "_", ".", "-"]
		):
			return {}
	var owner: String = String(durable.get("authority_owner_id", ""))
	var epoch: int = int(durable.get("authority_epoch", 0))
	var revision: int = int(durable.get("revision", -1))
	var tick: int = int(durable.get("server_tick", -1))
	if owner.is_empty() or epoch < 1 or revision < 0 or tick < 0:
		return {}
	var snapshot: Dictionary = EntitySnapshot.normalize(EntitySnapshot.create(
		"snapshot/m6/dedicated/%d" % revision,
		ENTITY_ID, ENTITY_TYPE, revision, owner, epoch, tick,
		_r3c4_worker_spatial_ref(tick),
		{"region_id": String(durable.get("region_id", ""))},
		{},
		_components(durable, frozen.get("earth_outpost", {}))
	))
	if snapshot.is_empty():
		return {}
	return {
		"schema": SCHEMA,
		"authority_owner_id": owner,
		"authority_epoch": epoch,
		"server_tick": tick,
		"session_id": session_id,
		"current_snapshot": snapshot,
		"durable_state_checksum": String(durable.get("checksum", "")),
	}


static func _r3c4_worker_spatial_ref(server_tick: int) -> Dictionary:
	# Literal parity with _spatial_ref() used by the unchanged legacy path.
	return {
		"schema": EntitySnapshot.SPATIAL_REF_SCHEMA,
		"universe_id": "planet-simulator",
		"instance_id": "m6-dedicated",
		"space_id": "networked-gameplay",
		"frame_id": "frame/m6/dedicated",
		"position_m": [0.0, 0.0, 0.0],
		"rotation_xyzw": [0.0, 0.0, 0.0, 1.0],
		"linear_velocity_mps": [0.0, 0.0, 0.0],
		"angular_velocity_rps": [0.0, 0.0, 0.0],
		"sample_time_s": float(server_tick),
	}


func restore_recovery_state(value: Dictionary) -> Dictionary:
	if _service == null:
		return _failure("M6_AUTHORITY_ADAPTER_NOT_CONFIGURED")
	var validation := validate_recovery_state(value)
	if not bool(validation.get("success", false)):
		return validation
	var snapshot: Dictionary = value.get("current_snapshot", {})
	var components: Dictionary = snapshot.get("domain_components", {})
	var durable_state: Dictionary = components.get("networked_gameplay_state", {})
	stage_construction(components.get("earth_outpost", {}))
	var restored: Dictionary = _service.restore_durable_state(durable_state)
	if not bool(restored.get("success", false)):
		return _failure("M6_GAMEPLAY_STATE_RESTORE_FAILED", {"cause": restored})
	var round_trip: Dictionary = _service.export_durable_state()
	if String(round_trip.get("checksum", "")) != String(durable_state.get("checksum", "")):
		return _failure("M6_GAMEPLAY_STATE_ROUNDTRIP_MISMATCH")
	return _success({
		"state_revision": int(snapshot.get("state_revision", -1)),
		"server_tick": int(snapshot.get("server_tick", -1)),
		"durable_state_checksum": String(round_trip.get("checksum", "")),
	})


func validate_recovery_state(value: Dictionary) -> Dictionary:
	if _service == null:
		return _failure("M6_AUTHORITY_ADAPTER_NOT_CONFIGURED")
	if String(value.get("schema", "")) != SCHEMA:
		return _failure("INVALID_M6_AUTHORITY_STATE_SCHEMA")
	for field in ["authority_owner_id", "authority_epoch", "server_tick", "session_id", "current_snapshot", "durable_state_checksum"]:
		if not value.has(field):
			return _failure("M6_AUTHORITY_STATE_FIELD_MISSING", {"field": field})
	if String(value.get("session_id", "")) != _logical_session_id:
		return _failure("M6_LOGICAL_SESSION_MISMATCH")
	var snapshot_value = value.get("current_snapshot", {})
	if not snapshot_value is Dictionary:
		return _failure("INVALID_M6_AUTHORITY_SNAPSHOT")
	var snapshot: Dictionary = snapshot_value
	var snapshot_validation := EntitySnapshot.validate(snapshot)
	if not bool(snapshot_validation.get("success", false)):
		return _failure("INVALID_M6_AUTHORITY_SNAPSHOT", {"cause": snapshot_validation})
	if String(snapshot.get("entity_id", "")) != ENTITY_ID or String(snapshot.get("entity_type", "")) != ENTITY_TYPE:
		return _failure("INVALID_M6_AUTHORITY_ENTITY")
	if String(snapshot.get("authority_owner_id", "")) != String(value.get("authority_owner_id", "")):
		return _failure("M6_AUTHORITY_OWNER_MISMATCH")
	if int(snapshot.get("authority_epoch", 0)) != int(value.get("authority_epoch", 0)):
		return _failure("M6_AUTHORITY_EPOCH_MISMATCH")
	if int(snapshot.get("server_tick", -1)) != int(value.get("server_tick", -2)):
		return _failure("M6_AUTHORITY_TICK_MISMATCH")
	var components: Dictionary = snapshot.get("domain_components", {})
	if components.has("earth_outpost"):
		var outpost = components["earth_outpost"]
		if not outpost is Dictionary or outpost.is_empty():
			return _failure("M6_CONSTRUCTION_STATE_INVALID")
	var durable_state_value = components.get("networked_gameplay_state", {})
	if not durable_state_value is Dictionary:
		return _failure("M6_GAMEPLAY_STATE_MISSING")
	var durable_state: Dictionary = durable_state_value
	if String(durable_state.get("checksum", "")) != String(value.get("durable_state_checksum", "")):
		return _failure("M6_DURABLE_STATE_CHECKSUM_MISMATCH")
	if String(components.get("durable_state_checksum", "")) != String(value.get("durable_state_checksum", "")):
		return _failure("M6_DURABLE_COMPONENT_CHECKSUM_MISMATCH")
	var service_validation: Dictionary = _service.validate_durable_state(durable_state)
	if not bool(service_validation.get("success", false)):
		return _failure("INVALID_M6_GAMEPLAY_STATE", {"cause": service_validation})
	if int(durable_state.get("revision", -1)) != int(snapshot.get("state_revision", -2)):
		return _failure("M6_GAMEPLAY_REVISION_MISMATCH")
	if int(durable_state.get("server_tick", -1)) != int(snapshot.get("server_tick", -2)):
		return _failure("M6_GAMEPLAY_TICK_MISMATCH")
	var safe := Utils.canonicalize(value, "$.m6_authority_state")
	if not bool(safe.get("success", false)):
		return _failure("M6_AUTHORITY_STATE_NOT_JSON_SAFE", {"message": String(safe.get("error", ""))})
	return _success()


func _spatial_ref(server_tick: int) -> Dictionary:
	return {
		"schema": EntitySnapshot.SPATIAL_REF_SCHEMA,
		"universe_id": "planet-simulator",
		"instance_id": "m6-dedicated",
		"space_id": "networked-gameplay",
		"frame_id": "frame/m6/dedicated",
		"position_m": [0.0, 0.0, 0.0],
		"rotation_xyzw": [0.0, 0.0, 0.0, 1.0],
		"linear_velocity_mps": [0.0, 0.0, 0.0],
		"angular_velocity_rps": [0.0, 0.0, 0.0],
		"sample_time_s": float(server_tick),
	}


func _is_canonical_id(value: String) -> bool:
	if value.is_empty() or value != value.strip_edges().to_lower():
		return false
	for character in value:
		if not ((character >= "a" and character <= "z") or (character >= "0" and character <= "9") or character in ["/", "_", ".", "-"]):
			return false
	return true


func _success(details: Dictionary = {}) -> Dictionary:
	return {"success": true, "error_code": "", "details": details.duplicate(true)}


func _failure(error_code: String, details: Dictionary = {}) -> Dictionary:
	return {"success": false, "error_code": error_code, "details": details.duplicate(true)}
