extends RefCounted

# Adapter between the gateway's world-level plans and per-observer spatial
# requests. The caller supplies world bounds in the shared reference frame.
const Planner = preload("res://scripts/network/gateway/runtime/eg4_view_planner.gd")
const Interest = preload("res://scripts/network/gateway/runtime/eg4_interest_aggregator.gd")
const Ghost = preload("res://scripts/network/contracts/ghost_replica_state.gd")
var interest := Interest.new()
var sessions := {}
var revision := 0


func subscribe(snapshot: Dictionary, home: String, frame: String, origin_by_player: Dictionary,
		world: String, authority: String, bounds: Rect2) -> Dictionary:
	revision += 1
	var requests := {}
	for player in origin_by_player:
		var pos: Vector2 = origin_by_player[player]
		if not bounds.has_point(pos):
			continue
		var session := "gateway-session/visibility/" + String(player).to_lower()
		var view := Planner.plan_view(snapshot, {"gateway_session_id":session, "home_world_id":home,
			"reference_frame_id":frame, "interest_revision":revision, "expected_graph_revision":snapshot.graph_revision})
		if not view.success:
			return {"error":view.error_code}
		for entry in view.details.entries:
			if entry.world_id == world and entry.source_role == "PROJECTION":
				requests[session] = player
	for session in sessions:
		if not requests.has(session):
			var withdrawn := interest.withdraw_client_demand(session)
			if not withdrawn.success:
				return {"error":withdrawn.error_code}
	for session in requests:
		var demand := interest.set_client_demand({"gateway_session_id":session,
			"graph_revision":snapshot.graph_revision, "interest_revision":revision,
			"worlds":[{"world_id":world, "source_authority_id":authority}]})
		if not demand.success:
			return {"error":demand.error_code}
	sessions = requests
	interest.run_maintenance_cycle()
	var plan := interest.plan_for_world(world)
	var observers := {}
	if plan.success:
		for session in plan.details.plan.subscriber_sessions:
			if not requests.has(session):
				return {"error":"expired subscriber"}
			var player: String = requests[session]
			observers[player] = origin_by_player[player]
	if observers.size() != requests.size():
		return {"error":"incomplete plan"}
	return {"observers":observers}


# Source side. One payload per (entity, representation), even for a crowd.
static func collect(index: RefCounted, observers: Dictionary) -> Array:
	var groups := {}
	for player in observers:
		var rows: Dictionary = index.query(observers[player], player)
		for id in rows:
			var row: Dictionary = rows[id]
			var key := [id, row.lod]
			var group: Dictionary = groups.get_or_add(key, {"state":row, "recipients":[]})
			group.recipients.append(player)
	return groups.values()


# Gateway side. Recheck recipients against this tick's demand and share a
# single read-only representation per receiving world, never with bystanders.
static func distribute(groups: Array, observers: Dictionary, source: String) -> Dictionary:
	var clients := {}
	var shared := {}
	for group in groups:
		var row: Dictionary = group.state
		if row.get("publisher", row.owner) != source:
			return {"error":"invalid publisher"}
		for player in group.recipients:
			if not observers.has(player):
				return {"error":"unsubscribed recipient"}
			var rows: Dictionary = clients.get_or_add(player, {})
			if rows.has(row.id):
				return {"error":"duplicate projection"}
			rows[row.id] = row
			if not shared.has(row.id) or observers[player].distance_to(row.pos) < shared[row.id].distance:
				shared[row.id] = {"row":row, "distance":observers[player].distance_to(row.pos)}
	var copies := {}
	for id in shared:
		copies[id] = shared[id].row
	return {"clients":clients, "copies":copies}


# Build the disposable read-only store at the receiving authority. It is
# deliberately separate from Authority.slots and cannot execute commands.
static func replicas(rows: Dictionary, world: String, tick: int) -> Dictionary:
	var result := {}
	for id in rows:
		var s: Dictionary = rows[id]
		var ghost := Ghost.create(world + "/" + id, id, s.owner, s.epoch, s.seq,
			JSON.stringify(s).sha256_text(), world, tick, tick + 2)
		if not Ghost.validate(ghost).success:
			return {"error":"invalid ghost"}
		result[id] = {"metadata":ghost, "state":s}
	return result
