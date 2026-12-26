extends "res://scripts/runtime/networked_gameplay/user1/user1_product_seam_authority_service.gd"

# USER1-SEM1: ordinary Product Shell / M3 protocol with a real SM1 movement
# authority seam underneath it.
#
# Primary authority owns the existing global gameplay domains:
#   M4 Item Graph + ResourceMining + Construction + durable persistence.
# A secondary authority may temporarily own only a player's movement/ownership
# row. The accepted SM1 freeze -> warm -> commit -> retire -> activate sequence
# moves that row. After returning to primary, all temporary gates are released
# and the service is again an ordinary single-owner durable product service.

const SecondaryAuthorityService = preload(
	"res://scripts/runtime/networked_gameplay/user1/user1_product_seam_movement_authority_service.gd"
)
const SM1Coordinator = preload(
	"res://scripts/runtime/networked_gameplay/sm1/sm1_authority_transfer_coordinator.gd"
)
const Carry = preload(
	"res://scripts/runtime/networked_gameplay/sm1/sm1_player_carrying_domain.gd"
)
const SeamUtils = preload("res://scripts/network/contracts/network_contract_utils.gd")
const PlayerStateSnapshot = preload(
	"res://scripts/runtime/networked_gameplay/contracts/player_state_snapshot.gd"
)
const ProductSeamState = preload(
	"res://scripts/runtime/networked_gameplay/user1/user1_product_seam_state.gd"
)
const R31Bp1DurableChunkCache = preload(
	"res://scripts/runtime/networked_gameplay/m6/r31bp1_durable_chunk_cache.gd"
)

const PRIMARY_REGION := "region/user1/a"
const SECONDARY_REGION := "region/user1/b"
const SEAM_ENTER_X_M := 10.0
const SEAM_RETURN_X_M := 0.0
# Spawn region (SM1 primary) is simulated by B. The rest of Earth runs on A.
const RANGE_CENTRE := Vector2(0, -60)
const RANGE_HALF_SIZE := 80.0
const RANGE_MARGIN := 0.25
var _earth_range := OS.get_environment("DWS_EARTH_MVP") == "1"

static func range_distance(x: float, z: float) -> float:
	# Only the station host (M3-B) owns the Moon's terrain and physics
	# space. The disjoint lunar chart must never hand off to exterior Earth.
	if preload("res://scripts/world/moon_range/site.gd").contains(x):
		return -RANGE_HALF_SIZE
	var d := (Vector2(x, z) - RANGE_CENTRE).abs()
	return maxf(d.x, d.y) - RANGE_HALF_SIZE


var _secondary
var _primary_authority_id := ""
var _secondary_authority_id := ""
var _primary_port
var _secondary_port
var _seam_coordinators: Dictionary = {}
var _seam_sessions: Dictionary = {}
var _seam_last_operation: Dictionary = {}
var _seam_state: Dictionary = {}
var _transfer_serial := 0
var _transfer_failures := 0
var _transfer_log: Array[Dictionary] = []
# R31b P1: opt-in server-only durable chunk cache. Default OFF; the runtime
# attaches it only after the full fail-closed prerequisite fence passed.
var _r31bp1_chunk_cache = null


var _r31bp1_last_item_graph_hit := false
var _r31bp1_last_resource_hit := false
# R31b P2.0 attribution-only, default OFF, no validator bypass.
var _r31bp20_validation_attribution_enabled := false

func configure_r31bp20_validation_attribution(enabled: bool) -> Dictionary:
	_r31bp20_validation_attribution_enabled = enabled
	return _success({"enabled": _r31bp20_validation_attribution_enabled})


# R31b P1: attach the private immutable chunk cache. Passing null (or a
# misconfigured cache) leaves the legacy uncached export path active.
func configure_r31bp1_durable_chunk_cache(cache) -> Dictionary:
	if cache == null:
		_r31bp1_chunk_cache = null
		return _success({"enabled": false})
	if not cache.has_method("configure") or not cache.has_method("export_component"):
		return _failure("R31BP1_CHUNK_CACHE_INVALID")
	_r31bp1_chunk_cache = cache
	return _success({
		"enabled": bool(cache.is_enabled()) if cache.has_method("is_enabled") else false
	})


func is_r31bp1_durable_chunks_enabled() -> bool:
	return _r31bp1_chunk_cache != null


func get_r31bp1_durable_chunk_report() -> Dictionary:
	if _r31bp1_chunk_cache == null:
		return {}
	return _r31bp1_chunk_cache.get_report()


# Cache-mediated export of ONE component kind. On any cache failure the legacy
# full component export is used unchanged (fail CLOSED, never fail the export).
func _r31bp1_export_component(service, kind: String) -> Dictionary:
	if _r31bp1_chunk_cache == null or service == null:
		if kind == "item_graph":
			_r31bp1_last_item_graph_hit = false
		else:
			_r31bp1_last_resource_hit = false
		return service.export_durable_state() if service != null else {}
	var exported: Dictionary = _r31bp1_chunk_cache.export_component(service, kind)
	var hit := bool(exported.get("hit", false))
	if kind == "item_graph":
		_r31bp1_last_item_graph_hit = hit
	else:
		_r31bp1_last_resource_hit = hit
	# A source which changed while exporting must NEVER produce a second
	# mixed-revision snapshot. Abort this periodic generation fail-closed.
	if String(exported.get("bypass", "")) == "SOURCE_FENCE_CHANGED":
		return {}
	var value = exported.get("value", null)
	if value is Dictionary and not Dictionary(value).is_empty():
		return Dictionary(value)
	# Other explicit non-cache cases use the canonical legacy source; P1
	# periodic export rejects an empty result before M6 worker submission.
	return service.export_durable_state()


func setup(
	authority_owner_id: String,
	authority_epoch: int,
	server_tick: int = 0,
	config: Dictionary = {}
) -> Dictionary:
	_primary_authority_id = authority_owner_id.strip_edges()
	_secondary_authority_id = "%s/user1-seam-b" % _primary_authority_id
	var primary_config := config.duplicate(true)
	primary_config["region_id"] = String(
		config.get("region_id", "region/m3/single-server")
	)
	var primary_setup: Dictionary = super.setup(
		authority_owner_id,
		authority_epoch,
		server_tick,
		primary_config
	)
	if not bool(primary_setup.get("success", false)):
		return primary_setup

	_secondary = SecondaryAuthorityService.new()
	var secondary_setup: Dictionary = _secondary.setup(
		_secondary_authority_id,
		authority_epoch,
		server_tick,
		{
			"profile": PROFILE_MULTIPLAYER_CORE,
			"topology_adapter": "USER1_PRODUCT_SEAM_INTERNAL",
			"region_id": SECONDARY_REGION,
			"playable_sandbox": false,
			"fixed_tick_authority": true,
		}
	)
	if not bool(secondary_setup.get("success", false)):
		super.shutdown()
		_secondary = null
		return _failure(
			"USER1_SECONDARY_AUTHORITY_SETUP_FAILED",
			{"cause": secondary_setup}
		)

	_primary_port = get_live_player_transfer_port()
	_secondary_port = _secondary.get_live_player_transfer_port()
	if _primary_port == null or _secondary_port == null:
		shutdown()
		return _failure("USER1_PRODUCT_SEAM_TRANSFER_PORT_REQUIRED")
	var primary_peer: Dictionary = _primary_port.register_peer(
		_secondary_authority_id,
		_secondary_port
	)
	if not bool(primary_peer.get("success", false)):
		shutdown()
		return primary_peer
	var secondary_peer: Dictionary = _secondary_port.register_peer(
		_primary_authority_id,
		_primary_port
	)
	if not bool(secondary_peer.get("success", false)):
		shutdown()
		return secondary_peer

	var details: Dictionary = Dictionary(
		primary_setup.get("details", {})
	).duplicate(true)
	details["product_seam"] = {
		"enabled": true,
		"primary_authority": _primary_authority_id,
		"secondary_authority": _secondary_authority_id,
		"enter_x_m": SEAM_ENTER_X_M,
		"return_x_m": SEAM_RETURN_X_M,
		"item_graph_owner": "PRIMARY_PRODUCT_M4",
		"resource_owner": "PRIMARY_PRODUCT_RESOURCE_MINING",
		"construction_owner": "PRIMARY_PRODUCT_CONSTRUCTION",
	}
	primary_setup["details"] = details
	return primary_setup


func _spawn_position(logical_player_id: String) -> Dictionary:
	if _earth_range and OS.get_environment("DWS_DUEL")=="1":
		var home := preload("res://scripts/research/vehicles/earth_road.gd").spawn(0 if logical_player_id=="a" else 1)
		return {"x":home.x,"y":0.0,"z":home.z-1.85}
	var station := OS.get_environment("DWS_EARTH_TEST_START").split(",")
	if _earth_range and station.size() == 3:
		return {"x":float(station[0]) + (0.0 if logical_player_id == "a" else 2.8),
			"y":float(station[1]), "z":float(station[2])}
	return super._spawn_position(logical_player_id)


func join(
	logical_player_id: String,
	transport_session_id: String,
	operation_id: String
) -> Dictionary:
	# Other players can hold ACTIVE movement bindings on the secondary
	# authority without freezing a new local player JOIN. Do not admit a
	# reconnect of the SAME remote player or JOIN during an in-flight SM1
	# handoff: those rows still require an explicit transfer fence.
	var player_id := logical_player_id.strip_edges().to_lower()
	if _seam_coordinators.has(player_id) or not _seam_transfers_quiescent():
		return _failure("USER1_SEAM_JOIN_FROZEN_WHILE_PLAYER_REMOTE")
	var result: Dictionary = super.join(
		logical_player_id,
		transport_session_id,
		operation_id
	)
	if bool(result.get("success", false)):
		_seam_sessions[player_id] = transport_session_id
		_seam_last_operation[player_id] = operation_id
		if not _seam_state.has(player_id):
			_seam_state[player_id] = _initial_seam_state(player_id)
		else:
			var state: Dictionary = Dictionary(_seam_state[player_id]).duplicate(true)
			state["active_authority_id"] = _primary_authority_id
			state["region_id"] = PRIMARY_REGION
			state["transport_session_id"] = transport_session_id
			_seam_state[player_id] = state
	return result


func leave(
	logical_player_id: String,
	transport_session_id: String,
	operation_id: String
) -> Dictionary:
	# A leave is scoped to its own transport identity. Handing back every
	# remote movement player would silently change unrelated ownership.
	var player_id := logical_player_id.strip_edges().to_lower()
	if String(_seam_sessions.get(player_id, "")) == transport_session_id:
		var returned := _force_player_primary(player_id)
		if not bool(returned.get("success", false)):
			return returned
	var result: Dictionary = super.leave(
		logical_player_id,
		transport_session_id,
		operation_id
	)
	if bool(result.get("success", false)):
		_seam_sessions.erase(logical_player_id)
		_seam_last_operation[logical_player_id] = operation_id
	return result


func leave_transport_session(
	transport_session_id: String,
	operation_id: String
) -> Dictionary:
	var logical_id := ""
	for player_id_value in _seam_sessions:
		if String(_seam_sessions[player_id_value]) == transport_session_id:
			logical_id = String(player_id_value)
			break
	# Unknown/stale sessions cannot force a handback of other players.
	if not logical_id.is_empty():
		var returned := _force_player_primary(logical_id)
		if not bool(returned.get("success", false)):
			return returned
	var result: Dictionary = super.leave_transport_session(
		transport_session_id,
		operation_id
	)
	if bool(result.get("success", false)) and not logical_id.is_empty():
		_seam_sessions.erase(logical_id)
		_seam_last_operation[logical_id] = operation_id
	return result


func restore_durable_state(value: Dictionary) -> Dictionary:
	var restored: Dictionary = super.restore_durable_state(value)
	if not bool(restored.get("success", false)):
		return restored
	# The secondary movement authority is constructed once at setup with the
	# launch server_tick. M6 recovery may restore the primary to a much later
	# durable tick; resync the secondary so the next fixed tick stays monotonic
	# instead of failing forever with USER1_SECONDARY_FIXED_TICK_FAILED.
	if _secondary == null:
		return restored
	# The base recovery swaps canonical registry and ownership objects with
	# freshly validated durable instances. The trusted transfer port was
	# bound during setup to the PRE-restore objects: without refreshing it,
	# an A->B handoff after restart fails LIVE_PLAYER_SOURCE_NOT_FROZEN.
	# Rebind the existing port in place so the secondary's trusted peer
	# reference stays valid and no duplicate authority/port is created.
	if _primary_port == null or _primary_port != get_live_player_transfer_port():
		return _failure("USER1_PRIMARY_RECOVERY_PORT_NOT_READY")
	var rebind: Dictionary = _primary_port.rebind_durable_recovery_views(
		_players, _ownership
	)
	if not bool(rebind.get("success", false)):
		return _failure("USER1_PRIMARY_RECOVERY_PORT_REBIND_FAILED", {"cause": rebind})
	var resync: Dictionary = _secondary.resync_fixed_tick(
		int(restored.get("details", {}).get("server_tick", _tick))
	)
	if not bool(resync.get("success", false)):
		return resync
	return restored


func advance_fixed_server_tick(server_tick: int) -> Dictionary:
	var primary: Dictionary = super.advance_fixed_server_tick(server_tick)
	if not bool(primary.get("success", false)):
		return primary
	if _secondary == null:
		return _failure("USER1_SECONDARY_AUTHORITY_MISSING")
	var secondary: Dictionary = _secondary.advance_fixed_server_tick(server_tick)
	if not bool(secondary.get("success", false)):
		return _failure(
			"USER1_SECONDARY_FIXED_TICK_FAILED",
			{"cause": secondary}
		)
	return primary


func simulate_fixed_movement_tick(
	logical_player_id: String,
	transport_session_id: String,
	ownership_epoch: int,
	input_sequence: int,
	intent: Dictionary,
	fixed_delta_seconds: float
) -> Dictionary:
	var player_id := logical_player_id.strip_edges().to_lower()
	var active_authority := _active_authority(player_id)
	var authorization := _authorize_active(player_id, active_authority)
	if not bool(authorization.get("success", false)):
		return authorization

	var result: Dictionary
	if active_authority == _secondary_authority_id:
		result = _secondary.simulate_fixed_movement_tick(
			player_id,
			transport_session_id,
			ownership_epoch,
			input_sequence,
			intent,
			fixed_delta_seconds
		)
		if (
			bool(result.get("success", false))
			and bool(result.get("details", {}).get("changed", false))
		):
			note_product_seam_projection_change()
	else:
		result = super.simulate_fixed_movement_tick(
			player_id,
			transport_session_id,
			ownership_epoch,
			input_sequence,
			intent,
			fixed_delta_seconds
		)
	if not bool(result.get("success", false)):
		return result

	var crossed := _maybe_cross(player_id)
	if not bool(crossed.get("success", false)):
		_transfer_failures += 1
		return crossed
	var details: Dictionary = Dictionary(result.get("details", {})).duplicate(true)
	details["product_seam"] = get_product_seam_state(player_id)
	result["details"] = details
	return result


func get_player(logical_player_id: String) -> Dictionary:
	var player_id := logical_player_id.strip_edges().to_lower()
	if _active_authority(player_id) == _secondary_authority_id:
		return _secondary.get_player(player_id) if _secondary != null else {}
	return super.get_player(player_id)


func create_snapshot() -> Dictionary:
	var snapshot: Dictionary = super.create_snapshot()
	if _secondary == null or _seam_coordinators.is_empty():
		return snapshot
	var by_id: Dictionary = {}
	for player_value in snapshot.get("players", []):
		if player_value is Dictionary:
			var player: Dictionary = player_value
			by_id[String(player.get("logical_player_id", ""))] = player.duplicate(true)
	for player_id_value in _seam_coordinators:
		var player_id := String(player_id_value)
		var active := _active_authority(player_id)
		var player: Dictionary = (
			_secondary.get_player(player_id)
			if active == _secondary_authority_id
			else super.get_player(player_id)
		)
		if player.is_empty():
			by_id.erase(player_id)
		else:
			by_id[player_id] = player.duplicate(true)
	var ids := by_id.keys()
	ids.sort()
	var players: Array = []
	for player_id_value in ids:
		players.append(Dictionary(by_id[player_id_value]).duplicate(true))
	# R4.2-P0 repair: secondary-owned live rows were previously hashed raw,
	# bypassing the r31 wire-number fixed point used by ordinary snapshots.
	# Keep only the existing DTO projection, never normalize live authority.
	# Avoid a second full JSON round trip on the hot 20 Hz seam path.
	snapshot["players"] = PlayerStateSnapshot.normalize_wire_players(players)
	snapshot.erase("checksum")
	snapshot["checksum"] = SeamUtils.payload_hash(snapshot)
	return snapshot


func requires_immediate_join_persistence() -> bool:
	# A transport JOIN is intentionally transient. Durable player exports clear
	# connected/session fields, so blocking JOIN_ACK on a full-world fsync buys
	# no recoverable transport state. Canonical mutations remain sync-durable.
	return false


func _seam_transfers_quiescent() -> bool:
	for player_id_value in _seam_coordinators:
		var player_id := String(player_id_value)
		var decision: Dictionary = _seam_coordinators[player_id].snapshot()
		if String(decision.get("state", "")) != "ACTIVE":
			return false
	return true


func _active_ownership_record(player_id: String) -> Dictionary:
	if _active_authority(player_id) == _secondary_authority_id:
		return (
			_secondary.get_movement_ownership_record(player_id)
			if _secondary != null
			else {}
		)
	return _ownership.get_player(player_id) if _ownership != null else {}


func _validate_product_actor(
	logical_player_id: String,
	transport_session_id: String,
	ownership_epoch: int
) -> Dictionary:
	var player_id := logical_player_id.strip_edges().to_lower()
	if not product_mutation_allowed(player_id):
		return _failure("USER1_SEAM_GAMEPLAY_MUTATION_FROZEN")
	var active_authority := _active_authority(player_id)
	var authorized := _authorize_active(player_id, active_authority)
	if not bool(authorized.get("success", false)):
		return authorized
	var player: Dictionary = get_player(player_id)
	var ownership: Dictionary = _active_ownership_record(player_id)
	if player.is_empty() or ownership.is_empty():
		return _failure("PLAYER_NOT_FOUND")
	if (
		not bool(player.get("connected", false))
		or not bool(ownership.get("connected", false))
	):
		return _failure("PLAYER_NOT_CONNECTED")
	if (
		String(player.get("transport_session_id", "")) != transport_session_id
		or String(ownership.get("transport_session_id", "")) != transport_session_id
	):
		return _failure("STALE_PLAYER_SESSION")
	if (
		int(player.get("ownership_epoch", 0)) != ownership_epoch
		or int(ownership.get("ownership_epoch", 0)) != ownership_epoch
	):
		return _failure("STALE_PLAYER_OWNERSHIP_EPOCH")
	return _success({
		"player": player.duplicate(true),
		"ownership": ownership.duplicate(true),
		"active_authority_id": active_authority,
	})


func _product_actor_context(player: Dictionary) -> Dictionary:
	var position_value: Dictionary = Dictionary(player.get("position", {}))
	var position := Vector3(
		float(position_value.get("x", 0.0)),
		float(position_value.get("y", 0.0)),
		float(position_value.get("z", 0.0))
	)
	var yaw := float(player.get("orientation_yaw", 0.0))
	var view_direction := (-Basis(Vector3.UP, yaw).z).normalized()
	var interaction_origin := position + Vector3(0.0, 0.9, 0.0)
	return {
		"player_position": {"x": position.x, "y": position.y, "z": position.z},
		"interaction_origin": {
			"x": interaction_origin.x,
			"y": interaction_origin.y,
			"z": interaction_origin.z,
		},
		"view_direction": {
			"x": view_direction.x,
			"y": view_direction.y,
			"z": view_direction.z,
		},
		"orientation_yaw": yaw,
		"server_tick": _tick,
	}


func _build_remote_player_durable_state(snapshot: Dictionary = {}) -> Dictionary:
	var rows: Array = []
	var view: Dictionary = snapshot if not snapshot.is_empty() else create_snapshot()
	for player_value in view.get("players", []):
		if not player_value is Dictionary:
			continue
		var row: Dictionary = Dictionary(player_value).duplicate(true)
		row["connected"] = false
		row["transport_session_id"] = ""
		rows.append(row)
	var state := SeamUtils.finalize_json_checksum({
		"schema": "planet_simulator.player_registry_state.v1",
		"players": rows,
		"checksum": "",
	})
	var checked: Dictionary = _players.validate_durable_state(state)
	return state if bool(checked.get("success", false)) else {}


func _build_remote_ownership_durable_state(snapshot: Dictionary = {}) -> Dictionary:
	var rows: Array = []
	var view: Dictionary = snapshot if not snapshot.is_empty() else create_snapshot()
	for player_value in view.get("players", []):
		if not player_value is Dictionary:
			continue
		var player_id := String(player_value.get("logical_player_id", ""))
		var row: Dictionary = _active_ownership_record(player_id).duplicate(true)
		if row.is_empty():
			return {}
		row["connected"] = false
		row["transport_session_id"] = ""
		rows.append(row)
	rows.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return String(a.get("logical_player_id", "")) < String(b.get("logical_player_id", ""))
	)
	var ownership_report: Dictionary = _ownership.get_report()
	var state := SeamUtils.finalize_json_checksum({
		"schema": "planet_simulator.player_ownership_state.v1",
		"authority_owner_id": _authority_owner_id,
		"authority_epoch": _authority_epoch,
		"revision": int(ownership_report.get("revision", 0)),
		"server_tick": _tick,
		"players": rows,
		"checksum": "",
	})
	var checked: Dictionary = _ownership.validate_durable_state(state)
	return state if bool(checked.get("success", false)) else {}


# Additional seam fence: source lineage may change without creating a local
# gameplay command. B->A or A->B transfers invalidate a cached replay result.
func get_r31_replay_source_fence() -> Dictionary:
	var fence: Dictionary = super.get_r31_replay_source_fence()
	if fence.is_empty() or not _seam_transfers_quiescent():
		return {}
	fence["seam_transfer_serial"] = _transfer_serial
	fence["seam_coordinator_count"] = _seam_coordinators.size()
	return fence


func export_durable_state() -> Dictionary:
	if _seam_coordinators.is_empty():
		return super.export_durable_state()
	if not _seam_transfers_quiescent():
		return {}
	# R3.2: reuse one snapshot for both durable player/ownership rows.
	var durable_players_view: Dictionary = create_snapshot()
	var players_state := _build_remote_player_durable_state(durable_players_view)
	var ownership_state := _build_remote_ownership_durable_state(durable_players_view)
	if (
		players_state.is_empty()
		or ownership_state.is_empty()
		or _shared_items == null
		or _canonical_multiplayer_items == null
		or _resource_mining == null
	):
		return {}
	var state: Dictionary = {
		"schema": DURABLE_SCHEMA,
		"authority_owner_id": _authority_owner_id,
		"authority_epoch": _authority_epoch,
		"revision": _revision,
		"server_tick": _tick,
		"region_id": _region_id,
		"topology_adapter": _topology_adapter,
		"profile": _profile,
		"players": players_state,
		"ownership": ownership_state,
		"shared_item": _shared_items.export_durable_state(),
		"canonical_item_graph": _canonical_multiplayer_items.export_durable_state(),
		"resource_mining": _resource_mining.export_durable_state(),
		"checksum": "",
	}
	state = SeamUtils.finalize_json_checksum(state)
	var validated := validate_durable_state(state)
	return state if bool(validated.get("success", false)) else {}



# R3C.4 R3.1b P0 — independent *measurement* of the existing PRODUCT durable
# export, not a multi-frame exporter, cache, or second owner. This reproduces
# the same export_DTO fields and validation within one authoritative frame.
# Default export_durable_state() is left untouched.
func export_durable_state_r31b_profiled() -> Dictionary:
	var began_us: int = Time.get_ticks_usec()
	if _seam_coordinators.is_empty():
		var fallback: Dictionary = super.export_durable_state()
		return {
			"value": fallback,
			"stages": {
				"fallback_ms": float(Time.get_ticks_usec() - began_us) / 1000.0,
				"total_ms": float(Time.get_ticks_usec() - began_us) / 1000.0,
				"seam_coordinator_count": 0,
			},
		}
	if not _seam_transfers_quiescent():
		return {"value": {}, "stages": {"error": "SEAM_NOT_QUIESCENT"}}
	# One authoritative fixed tick for the entire periodic export. Cached
	# domains do NOT permit mutable player/ownership rows to span ticks.
	var frozen_tick: int = _tick
	var frozen_revision: int = _revision
	var frozen_transfer_serial: int = _transfer_serial
	var frozen_owner: String = _authority_owner_id
	var frozen_epoch: int = _authority_epoch
	var snapshot: Dictionary = create_snapshot()
	var after_snapshot_us: int = Time.get_ticks_usec()
	var players_state: Dictionary = _build_remote_player_durable_state(snapshot)
	var after_players_us: int = Time.get_ticks_usec()
	var ownership_state: Dictionary = _build_remote_ownership_durable_state(snapshot)
	var after_ownership_us: int = Time.get_ticks_usec()
	if (
		players_state.is_empty()
		or ownership_state.is_empty()
		or _shared_items == null
		or _canonical_multiplayer_items == null
		or _resource_mining == null
	):
		return {"value": {}, "stages": {"error": "REQUIRED_DOMAIN_MISSING"}}
	var item_fence: Dictionary = {}
	var resource_fence: Dictionary = {}
	if _r31bp1_chunk_cache != null:
		item_fence = _canonical_multiplayer_items.get_r31bp1_chunk_fence()
		resource_fence = _resource_mining.get_r31bp1_chunk_fence()
		if item_fence.is_empty() or resource_fence.is_empty():
			return {"value": {}, "stages": {"error": "R31BP1_SOURCE_FENCE_MISSING"}}
	var shared_state: Dictionary = _shared_items.export_durable_state()
	var after_shared_us: int = Time.get_ticks_usec()
	var item_state: Dictionary = _r31bp1_export_component(_canonical_multiplayer_items, "item_graph")
	var after_item_us: int = Time.get_ticks_usec()
	var resource_state: Dictionary = _r31bp1_export_component(_resource_mining, "resource_mining")
	var after_resource_us: int = Time.get_ticks_usec()
	if item_state.is_empty() or resource_state.is_empty():
		return {"value": {}, "stages": {"error": "R31BP1_COMPONENT_EXPORT_FAILED"}}
	var durable: Dictionary = {
		"schema": DURABLE_SCHEMA,
		"authority_owner_id": _authority_owner_id,
		"authority_epoch": _authority_epoch,
		"revision": _revision,
		"server_tick": _tick,
		"region_id": _region_id,
		"topology_adapter": _topology_adapter,
		"profile": _profile,
		"players": players_state,
		"ownership": ownership_state,
		"shared_item": shared_state,
		"canonical_item_graph": item_state,
		"resource_mining": resource_state,
		"checksum": "",
	}
	durable = SeamUtils.finalize_json_checksum(durable)
	var after_final_checksum_us: int = Time.get_ticks_usec()
	var validated: Dictionary = {}
	var p20_validation_stages: Dictionary = {}
	if _r31bp20_validation_attribution_enabled:
		var observed: Dictionary = validate_durable_state_p20_profiled(durable)
		validated = Dictionary(observed.get("validation", {}))
		p20_validation_stages = Dictionary(observed.get("stages", {}))
	else:
		validated = validate_durable_state(durable)
	var done_us: int = Time.get_ticks_usec()
	if _r31bp1_chunk_cache != null and (
		_tick != frozen_tick or _revision != frozen_revision
		or _transfer_serial != frozen_transfer_serial
		or _authority_owner_id != frozen_owner or _authority_epoch != frozen_epoch
		or not _seam_transfers_quiescent()
		or _canonical_multiplayer_items.get_r31bp1_chunk_fence() != item_fence
		or _resource_mining.get_r31bp1_chunk_fence() != resource_fence
	):
		return {"value": {}, "stages": {"error": "R31BP1_GLOBAL_SOURCE_FENCE_CHANGED"}}
	return {
		"value": durable if bool(validated.get("success", false)) else {},
		"stages": {
			"snapshot_ms": float(after_snapshot_us - began_us) / 1000.0,
			"players_ms": float(after_players_us - after_snapshot_us) / 1000.0,
			"ownership_ms": float(after_ownership_us - after_players_us) / 1000.0,
			"shared_item_ms": float(after_shared_us - after_ownership_us) / 1000.0,
			"item_graph_ms": float(after_item_us - after_shared_us) / 1000.0,
			"resource_ms": float(after_resource_us - after_item_us) / 1000.0,
			"final_checksum_ms": float(after_final_checksum_us - after_resource_us) / 1000.0,
			"validation_ms": float(done_us - after_final_checksum_us) / 1000.0,
			"r31bp20_validation_stages": p20_validation_stages.duplicate(true),
			"total_ms": float(done_us - began_us) / 1000.0,
			"seam_coordinator_count": _seam_coordinators.size(),
			"player_count": Array(snapshot.get("players", [])).size(),
			"valid": bool(validated.get("success", false)),
			"r31bp1_item_graph_cache_hit": _r31bp1_last_item_graph_hit,
			"r31bp1_resource_cache_hit": _r31bp1_last_resource_hit,
			"r31bp1_chunks_enabled": is_r31bp1_durable_chunks_enabled(),
		},
	}




func set_player_presentation(
	logical_player_id: String,
	transport_session_id: String,
	ownership_epoch: int,
	orientation_yaw: float,
	flashlight_enabled: bool,
	operation_id: String
) -> Dictionary:
	var player_id := logical_player_id.strip_edges().to_lower()
	if not product_mutation_allowed(player_id):
		return _failure("USER1_SEAM_GAMEPLAY_MUTATION_FROZEN")
	if _active_authority(player_id) == _primary_authority_id:
		return super.set_player_presentation(
			player_id,
			transport_session_id,
			ownership_epoch,
			orientation_yaw,
			flashlight_enabled,
			operation_id
		)
	# USER1 R4: same semantic fingerprint as the primary presentation path, so a
	# retry of one logical operation replays identically whether it is applied
	# while movement is owned by A or by B, and across a B->A handoff.
	# PresentationCommand stays a command-path/validation concept only; its
	# serialized routing metadata is not an idempotency key.
	var fingerprint := _presentation_replay_fingerprint(
		player_id,
		transport_session_id,
		ownership_epoch,
		orientation_yaw,
		flashlight_enabled
	)
	var replay := _replay(operation_id, fingerprint)
	if not replay.is_empty():
		return replay
	var actor := _validate_product_actor(
		player_id, transport_session_id, ownership_epoch
	)
	if not bool(actor.get("success", false)):
		return _record_failure(
			operation_id,
			fingerprint,
			String(actor.get("error_code", "PLAYER_OWNERSHIP_REJECTED"))
		)
	var before_revision := _revision
	var updated: Dictionary = _secondary.update_movement_presentation(
		player_id,
		transport_session_id,
		ownership_epoch,
		orientation_yaw,
		flashlight_enabled
	)
	if not bool(updated.get("success", false)):
		return _record_failure(
			operation_id,
			fingerprint,
			String(updated.get("error_code", "PLAYER_PRESENTATION_REJECTED"))
		)
	note_product_seam_projection_change()
	var player: Dictionary = Dictionary(updated.get("details", {}).get("player", {}))
	var delta := _create_delta(
		before_revision, "PLAYER_PRESENTATION_UPDATED", player, {}
	)
	var result := _success({
		"replay": false,
		"player": player.duplicate(true),
		"delta": delta,
		"snapshot": create_snapshot(),
	})
	_record(operation_id, fingerprint, result)
	return result


func handle_canonical_item_command(
	logical_player_id: String,
	transport_session_id: String,
	ownership_epoch: int,
	operation_id: String,
	command_type: String,
	payload: Dictionary
) -> Dictionary:
	var player_id := logical_player_id.strip_edges().to_lower()
	if not product_mutation_allowed(player_id):
		return _failure("USER1_SEAM_GAMEPLAY_MUTATION_FROZEN")
	if _active_authority(player_id) == _primary_authority_id:
		return super.handle_canonical_item_command(
			player_id,
			transport_session_id,
			ownership_epoch,
			operation_id,
			command_type,
			payload
		)
	if _canonical_multiplayer_items == null:
		return _failure("CANONICAL_ITEM_GRAPH_NOT_READY")
	var replay_lookup: Dictionary = _canonical_multiplayer_items.lookup_replay(
		player_id, ownership_epoch, operation_id, command_type, payload
	)
	if bool(replay_lookup.get("found", false)):
		return Dictionary(replay_lookup.get("result", {})).duplicate(true)
	var actor := _validate_product_actor(
		player_id, transport_session_id, ownership_epoch
	)
	if not bool(actor.get("success", false)):
		return _failure(
			String(actor.get("error_code", "PLAYER_OWNERSHIP_REJECTED"))
		)
	var result: Dictionary = _canonical_multiplayer_items.execute(
		player_id,
		ownership_epoch,
		operation_id,
		command_type,
		payload,
		_with_grip_recipient(
			_product_actor_context(Dictionary(actor.get("details", {}).get("player", {}))),
			command_type, payload
		)
	)
	if bool(result.get("success", false)) and not bool(result.get("replay", false)):
		_advance()
	return result


func handle_resource_mine(
	logical_player_id: String,
	transport_session_id: String,
	ownership_epoch: int,
	operation_id: String,
	payload: Dictionary
) -> Dictionary:
	var player_id := logical_player_id.strip_edges().to_lower()
	if not product_mutation_allowed(player_id):
		return _failure("USER1_SEAM_GAMEPLAY_MUTATION_FROZEN")
	if _active_authority(player_id) == _primary_authority_id:
		return super.handle_resource_mine(
			player_id,
			transport_session_id,
			ownership_epoch,
			operation_id,
			payload
		)
	if _resource_mining == null:
		return _failure("RESOURCE_MINING_NOT_READY")
	var actor := _validate_product_actor(
		player_id, transport_session_id, ownership_epoch
	)
	if not bool(actor.get("success", false)):
		return actor
	var player: Dictionary = Dictionary(
		actor.get("details", {}).get("player", {})
	)
	var position_value = player.get("position", {})
	if not position_value is Dictionary:
		return _failure("RESOURCE_OUT_OF_RANGE")
	var result: Dictionary = _resource_mining.mine(
		player_id,
		operation_id,
		payload,
		Dictionary(position_value)
	)
	if bool(result.get("success", false)) and not bool(result.get("replay", false)):
		_advance()
	return result


func preflight_canonical_server_output(
	operation_id: String,
	logical_player_id: String,
	definition_id: String,
	quantity: int,
	source_id: String = ""
) -> Dictionary:
	if not product_mutation_allowed(logical_player_id):
		return _failure("USER1_SEAM_GAMEPLAY_MUTATION_FROZEN")
	return super.preflight_canonical_server_output(
		operation_id,
		logical_player_id,
		definition_id,
		quantity,
		source_id
	)


func apply_canonical_server_output(
	operation_id: String,
	logical_player_id: String,
	definition_id: String,
	quantity: int,
	source_id: String = ""
) -> Dictionary:
	if not product_mutation_allowed(logical_player_id):
		return _failure("USER1_SEAM_GAMEPLAY_MUTATION_FROZEN")
	return super.apply_canonical_server_output(
		operation_id,
		logical_player_id,
		definition_id,
		quantity,
		source_id
	)


func product_mutation_allowed(logical_player_id: String = "") -> bool:
	var player_id := logical_player_id.strip_edges().to_lower()
	if player_id.is_empty():
		return _seam_transfers_quiescent()
	if not _seam_coordinators.has(player_id):
		return true
	return String(
		_seam_coordinators[player_id].snapshot().get("state", "")
	) == "ACTIVE"


func can_persist_product_state() -> bool:
	return _seam_transfers_quiescent()


# R3.2: quiescence-only probe. The one immediately following M6 export
# creates and validates the durable checkpoint itself; do not export twice.
func prepare_product_persistence_quiescence_only() -> Dictionary:
	if not _seam_transfers_quiescent():
		return _failure("USER1_SEAM_PERSISTENCE_TRANSFER_IN_FLIGHT")
	return _success({"quiescent": true, "remote_binding_count": _seam_coordinators.size()})


func prepare_product_persistence() -> Dictionary:
	if not _seam_transfers_quiescent():
		return _failure("USER1_SEAM_PERSISTENCE_TRANSFER_IN_FLIGHT")
	var durable := export_durable_state()
	if durable.is_empty():
		return _failure("USER1_SEAM_DURABLE_PROJECTION_FAILED")
	return _success({
		"quiescent": true,
		"primary_authority_id": _primary_authority_id,
		"remote_binding_count": _seam_coordinators.size(),
		"durable_state_checksum": String(durable.get("checksum", "")),
	})


func get_product_seam_state(logical_player_id: String) -> Dictionary:
	var player_id := logical_player_id.strip_edges().to_lower()
	var state: Dictionary = Dictionary(
		_seam_state.get(player_id, _initial_seam_state(player_id))
	).duplicate(true)
	if _seam_coordinators.has(player_id):
		var decision: Dictionary = _seam_coordinators[player_id].snapshot()
		var authority := String(
			decision.get("active_authority_id", _primary_authority_id)
		)
		state["active_authority_id"] = authority
		state["authority_epoch"] = int(
			decision.get("authority_epoch", state.get("authority_epoch", 1))
		)
		state["region_id"] = (
			SECONDARY_REGION
			if authority == _secondary_authority_id
			else PRIMARY_REGION
		)
		state["transfer_state"] = String(decision.get("state", "ACTIVE"))
	else:
		state["active_authority_id"] = _primary_authority_id
		state["region_id"] = PRIMARY_REGION
		state["transfer_state"] = "ACTIVE"
	state["canonical_state_owned"] = false
	state["decision_owner"] = "SM1_AUTHORITY_TRANSFER_COORDINATOR"
	state["item_graph_owner"] = "PRIMARY_PRODUCT_M4"
	return ProductSeamState.create(state)


func get_report() -> Dictionary:
	var report: Dictionary = super.get_report()
	var seam_states: Dictionary = {}
	for player_id_value in _seam_state:
		var player_id := String(player_id_value)
		seam_states[player_id] = get_product_seam_state(player_id)
	report["user1_product_seam"] = {
		"enabled": true,
		"primary_authority": _primary_authority_id,
		"secondary_authority": _secondary_authority_id,
		"enter_x_m": SEAM_ENTER_X_M,
		"return_x_m": SEAM_RETURN_X_M,
		"active_binding_count": _seam_coordinators.size(),
		"persistence_quiescent": can_persist_product_state(),
		"product_mutation_allowed": product_mutation_allowed(),
		"transfer_serial": _transfer_serial,
		"transfer_failures": _transfer_failures,
		"transfers": _transfer_log.duplicate(true),
		"players": seam_states,
		"secondary": (
			_secondary.product_seam_authority_report()
			if _secondary != null
			else {}
		),
		"canonical_state_owned": false,
	}
	return report


func shutdown() -> Dictionary:
	_seam_coordinators.clear()
	_seam_sessions.clear()
	_seam_last_operation.clear()
	if _secondary != null:
		_secondary.shutdown()
		_secondary = null
	_secondary_port = null
	_primary_port = null
	return super.shutdown()


func _maybe_cross(player_id: String) -> Dictionary:
	var authority := _active_authority(player_id)
	var player := get_player(player_id)
	if player.is_empty():
		return _failure("USER1_SEAM_PLAYER_NOT_FOUND")
	var x := float(Dictionary(player.get("position", {})).get("x", 0.0))
	var distance := range_distance(x, float(player.position.get("z", 0.0))) if _earth_range else x
	var exit_threshold := RANGE_MARGIN if _earth_range else SEAM_ENTER_X_M
	var return_threshold := -RANGE_MARGIN if _earth_range else SEAM_RETURN_X_M
	if authority == _primary_authority_id and distance >= exit_threshold:
		var prepared := _ensure_seam_binding(player_id)
		if not bool(prepared.get("success", false)):
			return prepared
		return _perform_transfer(player_id, _secondary_authority_id, false)
	if authority == _secondary_authority_id and distance < return_threshold:
		return _perform_transfer(player_id, _primary_authority_id, true)
	return _success({"crossed": false})


func _ensure_seam_binding(player_id: String) -> Dictionary:
	if _seam_coordinators.has(player_id):
		return _success({"reused": true})
	var player := super.get_player(player_id)
	if player.is_empty():
		return _failure("USER1_SEAM_PRIMARY_PLAYER_REQUIRED")
	var session_id := String(player.get("transport_session_id", ""))
	var ownership_epoch := int(player.get("ownership_epoch", 0))
	var last_operation_id := String(_seam_last_operation.get(player_id, ""))
	if (
		session_id.is_empty()
		or ownership_epoch < 1
		or last_operation_id.is_empty()
	):
		return _failure("USER1_SEAM_PLAYER_BINDING_INCOMPLETE")

	var state: Dictionary = Dictionary(
		_seam_state.get(player_id, _initial_seam_state(player_id))
	)
	var coordinator = SM1Coordinator.new()
	var configured: Dictionary = coordinator.configure(
		_primary_authority_id,
		int(state.get("authority_epoch", 1)),
		{
			"logical_player_id": player_id,
			"player_entity_id": String(player.get("player_entity_id", "")),
			"last_input_sequence": int(player.get("last_input_sequence", 0)),
			"last_operation_id": last_operation_id,
		}
	)
	if not bool(configured.get("success", false)):
		return configured

	var primary_bound: Dictionary = _primary_port.bind_player(
		player_id,
		session_id,
		ownership_epoch,
		coordinator
	)
	if not bool(primary_bound.get("success", false)):
		return primary_bound
	var secondary_bound: Dictionary = _secondary_port.bind_player(
		player_id,
		session_id,
		ownership_epoch,
		coordinator
	)
	if not bool(secondary_bound.get("success", false)):
		var primary_release: Dictionary = _primary_port.release_binding(player_id)
		if not bool(primary_release.get("success", false)):
			return _failure(
				"USER1_SEAM_BIND_ROLLBACK_FAILED",
				{
					"secondary_cause": secondary_bound,
					"primary_release_cause": primary_release,
				}
			)
		return secondary_bound
	_seam_coordinators[player_id] = coordinator
	return _success({"bound": true})


func _perform_transfer(
	player_id: String,
	target_authority: String,
	release_after: bool
) -> Dictionary:
	if not _seam_coordinators.has(player_id):
		return _failure("USER1_SEAM_COORDINATOR_REQUIRED")
	var coordinator = _seam_coordinators[player_id]
	var decision: Dictionary = coordinator.snapshot()
	var source_authority := String(decision.get("active_authority_id", ""))
	var source_epoch := int(decision.get("authority_epoch", 0))
	if (
		source_authority not in [_primary_authority_id, _secondary_authority_id]
		or target_authority not in [_primary_authority_id, _secondary_authority_id]
		or source_authority == target_authority
	):
		return _failure("USER1_SEAM_TRANSFER_TUPLE_INVALID")

	var source_port = (
		_primary_port
		if source_authority == _primary_authority_id
		else _secondary_port
	)
	var target_port = (
		_primary_port
		if target_authority == _primary_authority_id
		else _secondary_port
	)
	var source_service = (
		self
		if source_authority == _primary_authority_id
		else _secondary
	)
	var before: Dictionary = source_service.get_player(player_id)
	if before.is_empty():
		return _failure("USER1_SEAM_SOURCE_PLAYER_REQUIRED")

	_transfer_serial += 1
	var transfer_id := "transfer/user1/%s/%06d" % [
		player_id.sha256_text().left(12),
		_transfer_serial,
	]
	var begun: Dictionary = coordinator.begin_transfer(
		transfer_id,
		source_authority,
		target_authority,
		source_epoch
	)
	if not bool(begun.get("success", false)):
		return begun

	var manifest := _build_carry_manifest(
		player_id,
		transfer_id,
		source_authority,
		target_authority,
		source_epoch,
		source_epoch + 1,
		before
	)
	var exported: Dictionary = source_port.prepare_export(
		player_id,
		transfer_id,
		manifest
	)
	if not bool(exported.get("success", false)):
		_abort_transfer_before_commit(player_id, source_authority, transfer_id)
		return exported
	var packet: Dictionary = Dictionary(
		exported.get("details", {}).get("packet", {})
	)
	var staged: Dictionary = target_port.stage_export(player_id, packet)
	if not bool(staged.get("success", false)):
		_abort_transfer_before_commit(player_id, source_authority, transfer_id)
		return staged

	var shadow: Dictionary = Dictionary(
		staged.get("details", {}).get("shadow_report", {})
	)
	var warm_report := _build_warm_report(
		transfer_id,
		shadow,
		String(manifest.get("manifest_checksum", ""))
	)
	var warm: Dictionary = coordinator.validate_warm_target(
		transfer_id,
		target_authority,
		warm_report
	)
	if not bool(warm.get("success", false)):
		_abort_transfer_before_commit(player_id, source_authority, transfer_id)
		return warm

	var committed: Dictionary = coordinator.commit_ownership(
		transfer_id,
		source_authority,
		target_authority,
		source_epoch,
		source_epoch + 1
	)
	if not bool(committed.get("success", false)):
		_abort_transfer_before_commit(player_id, source_authority, transfer_id)
		return committed
	var token := String(committed.get("details", {}).get("commit_token", ""))
	var source_retired: Dictionary = source_port.retire_source(
		player_id,
		transfer_id,
		token
	)
	if not bool(source_retired.get("success", false)):
		return source_retired
	var coordinator_retired: Dictionary = coordinator.retire_source(
		transfer_id,
		source_authority,
		token
	)
	if not bool(coordinator_retired.get("success", false)):
		return coordinator_retired
	var coordinator_activated: Dictionary = coordinator.activate_target(
		transfer_id,
		target_authority,
		source_epoch + 1,
		token
	)
	if not bool(coordinator_activated.get("success", false)):
		return coordinator_activated
	var target_activated: Dictionary = target_port.activate_target(
		player_id,
		transfer_id,
		token
	)
	if not bool(target_activated.get("success", false)):
		return target_activated

	var after: Dictionary = (
		super.get_player(player_id)
		if target_authority == _primary_authority_id
		else _secondary.get_player(player_id)
	)
	if (
		after.is_empty()
		or String(after.get("player_entity_id", ""))
			!= String(before.get("player_entity_id", ""))
		or String(after.get("transport_session_id", ""))
			!= String(before.get("transport_session_id", ""))
		or int(after.get("ownership_epoch", 0))
			!= int(before.get("ownership_epoch", -1))
		or int(after.get("last_input_sequence", -1))
			!= int(before.get("last_input_sequence", -2))
	):
		return _failure("USER1_SEAM_IDENTITY_CONTINUITY_FAILED")

	var state: Dictionary = Dictionary(
		_seam_state.get(player_id, _initial_seam_state(player_id))
	).duplicate(true)
	state["active_authority_id"] = target_authority
	state["authority_epoch"] = source_epoch + 1
	state["region_id"] = (
		PRIMARY_REGION
		if target_authority == _primary_authority_id
		else SECONDARY_REGION
	)
	state["crossings"] = int(state.get("crossings", 0)) + 1
	if target_authority == _secondary_authority_id:
		state["secondary_entries"] = int(state.get("secondary_entries", 0)) + 1
	if target_authority == _primary_authority_id:
		state["roundtrips"] = int(state.get("roundtrips", 0)) + 1
	state["last_transfer_id"] = transfer_id
	_seam_state[player_id] = state

	_transfer_log.append({
		"transfer_id": transfer_id,
		"logical_player_id": player_id,
		"source_authority_id": source_authority,
		"target_authority_id": target_authority,
		"source_epoch": source_epoch,
		"target_epoch": source_epoch + 1,
		"player_entity_id": String(after.get("player_entity_id", "")),
		"last_input_sequence": int(after.get("last_input_sequence", 0)),
		"item_graph_transferred": false,
	})
	if _transfer_log.size() > 64:
		_transfer_log.pop_front()

	# The primary service owns the external product snapshot revision. Handoff
	# itself is an observable state transition even before the next movement.
	note_product_seam_projection_change()

	if release_after:
		var released := _release_roundtrip_binding(player_id)
		if not bool(released.get("success", false)):
			return released
	return _success({
		"crossed": true,
		"transfer_id": transfer_id,
		"state": get_product_seam_state(player_id),
	})


func _abort_transfer_before_commit(
	player_id: String,
	source_authority: String,
	transfer_id: String
) -> Dictionary:
	if not _seam_coordinators.has(player_id):
		return _success({"replay": true})
	var coordinator = _seam_coordinators[player_id]
	var aborted: Dictionary = coordinator.abort_before_commit(
		transfer_id,
		source_authority
	)
	if not bool(aborted.get("success", false)):
		return aborted
	var source_port = (
		_primary_port
		if source_authority == _primary_authority_id
		else _secondary_port
	)
	var target_port = (
		_secondary_port
		if source_authority == _primary_authority_id
		else _primary_port
	)
	# discard_aborted_stage requires the coordinator to be ACTIVE on the source,
	# therefore cleanup intentionally happens after SM1 abort.
	target_port.discard_aborted_stage(player_id, transfer_id)
	source_port.discard_aborted_stage(player_id, transfer_id)
	if source_authority == _primary_authority_id:
		var primary_release: Dictionary = _primary_port.release_binding(player_id)
		if not bool(primary_release.get("success", false)):
			return primary_release
		var secondary_release: Dictionary = _secondary_port.release_binding(player_id)
		if not bool(secondary_release.get("success", false)):
			return secondary_release
		_seam_coordinators.erase(player_id)
	return _success({
		"aborted": true,
		"source_authority_id": source_authority,
		"persistence_quiescent": _seam_coordinators.is_empty(),
	})


func _force_player_primary(player_id: String) -> Dictionary:
	if not _seam_coordinators.has(player_id):
		return _success({"replay": true})
	if _active_authority(player_id) == _secondary_authority_id:
		return _perform_transfer(player_id, _primary_authority_id, true)
	return _release_roundtrip_binding(player_id)


func _force_all_primary() -> Dictionary:
	# This is intentionally global only for shutdown/full recovery. Ordinary
	# transport LEAVE must call _force_player_primary for its own identity.
	var players := _seam_coordinators.keys().duplicate()
	for player_id_value in players:
		var returned := _force_player_primary(String(player_id_value))
		if not bool(returned.get("success", false)):
			return returned
	return _success({"quiescent": true})


func _release_roundtrip_binding(player_id: String) -> Dictionary:
	if not _seam_coordinators.has(player_id):
		return _success({"replay": true})
	if _active_authority(player_id) != _primary_authority_id:
		return _failure("USER1_SEAM_RELEASE_REQUIRES_PRIMARY")
	var primary_release: Dictionary = _primary_port.release_binding(player_id)
	if not bool(primary_release.get("success", false)):
		return primary_release
	var secondary_release: Dictionary = _secondary_port.release_binding(player_id)
	if not bool(secondary_release.get("success", false)):
		return secondary_release
	_seam_coordinators.erase(player_id)
	return _success({"released": true, "persistence_quiescent": true})


func _authorize_active(player_id: String, authority_id: String) -> Dictionary:
	if not _seam_coordinators.has(player_id):
		return (
			_success()
			if authority_id == _primary_authority_id
			else _failure("USER1_SEAM_PRIMARY_EXPECTED")
		)
	var decision: Dictionary = _seam_coordinators[player_id].snapshot()
	return _seam_coordinators[player_id].authorize_write(
		authority_id,
		int(decision.get("authority_epoch", 0))
	)


func _active_authority(player_id: String) -> String:
	if not _seam_coordinators.has(player_id):
		return _primary_authority_id
	return String(
		_seam_coordinators[player_id].snapshot().get(
			"active_authority_id",
			_primary_authority_id
		)
	)


func _build_carry_manifest(
	player_id: String,
	transfer_id: String,
	source_authority: String,
	target_authority: String,
	source_epoch: int,
	target_epoch: int,
	player: Dictionary
) -> Dictionary:
	var last_operation_id := String(_seam_last_operation.get(player_id, ""))
	var manifest := {
		"schema": "distributed_world_simulator.user1_product_carry_manifest.v1",
		"logical_player_id": player_id,
		"player_entity_id": String(player.get("player_entity_id", "")),
		"last_input_sequence": int(player.get("last_input_sequence", 0)),
		"last_operation_id": last_operation_id,
		"closure_view": {
			"carried_operations": [last_operation_id],
			"canonical_item_graph_owner": "PRIMARY_PRODUCT_M4",
			"item_graph_transferred": false,
		},
		"transfer_id": transfer_id,
		"source_authority_id": source_authority,
		"target_authority_id": target_authority,
		"source_epoch": source_epoch,
		"target_epoch": target_epoch,
		"captured_after_source_freeze": true,
	}
	if _earth_range:
		manifest.closure_view["carried_ids"] = _canonical_multiplayer_items.earth_carried_ids(player_id)
	manifest["manifest_checksum"] = _manifest_checksum(manifest)
	return manifest


func _build_warm_report(
	transfer_id: String,
	shadow_report: Dictionary,
	manifest_checksum: String
) -> Dictionary:
	var shadow_checksum := String(shadow_report.get("checksum", ""))
	var payload := {
		"schema": Carry.WARM_SCHEMA,
		"transfer_id": transfer_id,
		"p6_shadow_checksum": shadow_checksum,
		"carrying_manifest_checksum": manifest_checksum,
	}
	var result := shadow_report.duplicate(true)
	result["schema"] = Carry.WARM_SCHEMA
	result["checksum"] = SeamUtils.payload_hash(payload)
	result["previous_warm_checksum"] = shadow_checksum
	result["p6_shadow_checksum"] = shadow_checksum
	result["carrying_manifest_checksum"] = manifest_checksum
	result["transfer_id"] = transfer_id
	result["derived_only"] = true
	return result


func _manifest_checksum(manifest: Dictionary) -> String:
	var payload := manifest.duplicate(true)
	payload.erase("manifest_checksum")
	return SeamUtils.payload_hash(payload)


func _initial_seam_state(player_id: String) -> Dictionary:
	return {
		"logical_player_id": player_id,
		"transport_session_id": String(_seam_sessions.get(player_id, "")),
		"active_authority_id": _primary_authority_id,
		"authority_epoch": 1,
		"region_id": PRIMARY_REGION,
		"transfer_state": "ACTIVE",
		"crossings": 0,
		"secondary_entries": 0,
		"roundtrips": 0,
		"last_transfer_id": "",
	}

# Only the private M3 link calls this after checking the transport binding
# and owner generation. Identity, ownership, inventory and revisions remain
# local. Use the same registry gate and SM1 transfer as ordinary movement.
func project_earth_motion(actor: String, motion: Dictionary, activate: bool) -> bool:
	var row := get_player(actor)
	if not row.get("connected", false) or not product_mutation_allowed(actor):
		return false
	var remote := _active_authority(actor) == _secondary_authority_id
	var changed := false
	for field in ["position", "velocity", "orientation_yaw", "last_input_sequence"]:
		if row[field] != motion[field]:
			row[field] = motion[field]
			changed = true
	if changed:
		row.state_revision += 1
		var registry = _secondary._players if remote else _players
		if not registry.upsert(row).get("success", false):
			return false
		if remote:
			_secondary._revision += 1
		note_product_seam_projection_change()
	if activate:
		return _maybe_cross(actor).get("success", false)
	return true


func bind_spatial_link(link) -> void:
	bind_spatial_movement(link.movement("A"))
	_secondary.bind_spatial_movement(link.movement("B"))
