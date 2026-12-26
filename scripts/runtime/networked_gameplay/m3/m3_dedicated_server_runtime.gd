extends "res://scripts/runtime/networked_gameplay/m3/m3_dedicated_server_runtime_p2.gd"

# P1-B R2: V0 resource resync readers also respect ITEM commit visibility.
const P1B_MAX_RESOURCE_RESYNC_WAITERS := 32
var _durable_construction: Dictionary = {}
var _p1b_resource_resync_waiters: Dictionary = {}

const ResourceMiningDelta = preload(
	"res://scripts/runtime/networked_gameplay/p3/resource_mining_delta.gd"
)
const V0P4EarthOutpostAuthority = preload(
	"res://scripts/construction/mvp/v0_p4_mvp_earth_outpost_authority.gd"
)
const V0P4ConstructionBridge = preload(
	"res://scripts/runtime/networked_gameplay/m3/m3_construction_replication_bridge.gd"
)
const Live2PressureInputBuffer = preload(
	"res://scripts/runtime/networked_gameplay/m3/live2_pressure_input_buffer.gd"
)
const Live2Diagnostics = preload(
	"res://scripts/runtime/networked_gameplay/m3/live2_bounded_diagnostics.gd"
)

var _resource_commands := 0
var _resource_rejections := 0
var _resource_deltas_published := 0
var _resource_snapshots_published := 0
var _resource_delta_build_failures := 0
var _resource_resync_requests := 0
var _v0_p4_composition_report: Dictionary = {}
var _v0_p4_legacy_prebind_ignored := false
var _v0_p4_publication_batches := 0
var _v0_p4_item_snapshot_fallbacks := 0
var _v0_p4_construction_snapshot_fallbacks := 0
var _v0_p4_replay_publications_suppressed := 0
var _live2_diagnostics = Live2Diagnostics.new()


# Optional Earth workers own movement and the connected outpost aggregate.
# M3 is still the only transport and M6 persistence gateway.
var _outpost = null
var _spatial_link = null
var _earth_houses = null
const Logging = preload("res://scripts/world/earth/earth_logging.gd")
var _logging: Logging
var _timber_sent := {}

# The client has no native trunk bodies. Send the same chart boxes used
# for movement, including removals and a fresh baseline for each session.
func _publish_timber() -> void:
	for peer in _timber_sent.keys():
		if not _peer_to_player.has(peer):
			_timber_sent.erase(peer)
	for peer in _peer_to_player:
		var pos: Dictionary = _service.get_player(_peer_to_player[peer]).get("position", {})
		if pos.is_empty():
			continue
		var wire := []
		for box: AABB in _earth_soil.timber_obstacles:
			var center := box.get_center()
			if absf(center.x-pos.x) <= 72 and absf(center.z-pos.z) <= 72:
				wire.append(_earth_soil.encode_timber(box))
		var state := [_peer_to_session.get(peer),wire]
		if state != _timber_sent.get(peer,[]) and _send(peer,"EARTH_SWING",{"timber_boxes_um":wire}):
			_timber_sent[peer] = state


var _workshop = null
var _earth_soil = null
var _kart_server = null
const MoonSite = preload("res://scripts/world/moon_range/site.gd")
var _moon_soil = null
var _moon_objects = null
var _moon_hill := preload("res://scripts/world/earth/hill/hill_session.gd").new()

func _setup_moon(path: String) -> bool:
	# Separate physics space prevents contacts between the two test ranges.
	var space := SubViewport.new()
	space.own_world_3d = true
	space.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(space)
	var parent := Node3D.new()
	space.add_child(parent)
	var ground := preload("res://scripts/world/earth/earth_terrain_collider.gd").new()
	parent.add_child(ground)
	ground.setup()
	_moon_soil = preload("res://scripts/world/moon_range/terrain.gd").new()
	_moon_soil.rebuilt.connect(func(changes): ground.rebuild(changes,_moon_soil.tiles))
	_earth_houses.Movement.moon_floor = _moon_soil
	if not MoonSite.configure(_moon_hill,_moon_soil,parent,path+".moon"):
		return false
	_moon_objects = preload("res://scripts/world/earth/earth_fabric_space.gd").new()
	parent.add_child(_moon_objects)
	_moon_objects.setup(_moon_soil,ground)
	_moon_objects.changed.connect(_broadcast_moon_objects)
	return true


func _broadcast_moon_objects(packet: Dictionary) -> void:
	for peer in _peer_to_player:
		_send_objects(peer,{"moon_objects":packet.objects})

var _hill := preload("res://scripts/world/earth/hill/hill_session.gd").new()


func _hill_broadcast(frames: Array) -> void:
	for packet in frames:
		for peer in _peer_to_player:
			_send_dig(peer,packet)


func _hill_players(lunar := false) -> Array:
	var players := []
	for player in _peer_to_player.values():
		var current: Dictionary = _service.get_player(player)
		if current.has("position"):
			var p: Dictionary = current.position
			if lunar == MoonSite.contains(p.x):
				players.append(_moon_soil.map.point(p.x,p.y,p.z) if lunar else _earth_soil.map.point(p.x,p.y,p.z))
	return players


var _migrated_stock := {}


# The source atomically saves its edit and a pending receipt. M4 stores the
# receipt identity with the actor. A restart between saves can safely retry it.
func note_regional_inventory_update() -> void:
	_service._advance()
	_movement_checkpoint_dirty = true


func _deliver_harvest(source, actor: String) -> bool:
	if _fatal_persistence_failure or _hill.save_error:
		return false
	if not source.outbox.has(actor):
		return true
	var graph = source.inventory_graph
	var receipt: Dictionary = source.outbox[actor]
	var op: String = "harvest/" + receipt.op
	if graph._inventories[actor].get("harvest_" + receipt.source) == receipt.op:
		source.outbox.erase(actor)
		return true
	if earth_regions != null and not earth_regions.graph.capture_external(actor, op):
		return false
	if not _service.apply_earth_harvest(actor, receipt):
		_enter_persistence_failure("EARTH_HARVEST_CONFLICT")
		return false
	if not _persist_checkpoint("", "EARTH_HARVEST").success:
		_enter_persistence_failure("EARTH_HARVEST_WRITE")
		return false
	if earth_regions != null:
		if not earth_regions.graph.committed(op):
			return false
	else:
		_broadcast_item_snapshot("EARTH_HARVEST")
	source.outbox.erase(actor)
	return true


func _prepare_harvest(actor: String) -> bool:
	if _logging == null or _logging.inventory_graph == null:
		return true
	if _fatal_persistence_failure or not _logging.inventory_graph._inventories.has(actor):
		return false
	if earth_regions != null:
		var channel = earth_regions.graph
		if not channel.may_harvest(actor) or channel.busy() or not channel.pending.is_empty() or not channel.loan.is_empty():
			return false
	for source in [_logging, _hill]:
		if not _deliver_harvest(source, actor):
			return false
		if not _migrated_stock.has(actor):
			source.migrate_stock(actor)
			if not _deliver_harvest(source, actor):
				return false
	_migrated_stock[actor] = true
	return true


func _hill_action(actor: String, peer: String, row: Dictionary, pitch: float, serial: int, tool: String) -> bool:
	var lunar := MoonSite.contains(row.position.x)
	var session = _moon_hill if lunar else _hill
	if not lunar and not _prepare_harvest(actor):
		_send(peer,"EARTH_DIG_MISS",{"reject":"BUSY"})
		return true
	var result: Dictionary = session.act(_moon_soil if lunar else _earth_soil,actor,row,pitch,serial,tool,_hill_players(lunar))
	if result.is_empty():
		return false
	if result.has("reject"):
		_send(peer,"EARTH_DIG_MISS",{"reject":"HILL","notice":result.reject})
		return true
	if not lunar and not _deliver_harvest(session, actor):
		return true
	print("[hill] ",result)
	_hill_broadcast(session.frames())
	return true


var _earth_reset := preload("res://scripts/world/earth/earth_reset.gd").new()


var _earth_meter := preload("res://scripts/world/earth/earth_frame_meter.gd").new()


func _send_earth_meter(peer: String,data: Dictionary) -> void:
	var sample := data.duplicate()
	var actor: String = _peer_to_player[peer]
	if earth_regions!=null and earth_regions.owns(actor) and _peer_input_buffers.has(peer):
		var report: Dictionary = _peer_input_buffers[peer].get_report(_server_tick)
		sample["input_queue"] = {"epoch":earth_regions.generations.get(actor,0),
			"pending":report.pending,"capacity":FixedTickInputBuffer.MAX_PENDING_INPUTS,
			"full":report.queue_full_rejected,"oldest_ticks":report.oldest_queue_age_ticks}
	_send_on_channel(peer,"EARTH_PERF",sample,RealtimeChannelPolicy.TELEMETRY,"UNRELIABLE_SEQUENCED")


func _process(delta: float) -> void:
	if earth_regions != null:
		earth_regions.poll()
	super._process(delta)
	if earth_regions != null and earth_regions.role == "A":
		if _earth_meter.tick(Time.get_ticks_usec(),_fixed_ticks_simulated):
			var exterior: Dictionary = _earth_meter.sample.duplicate()
			exterior["items"] = earth_regions.items.stats()
			exterior["active_bodies"] = exterior.items.get("active",0)
			for peer in _peer_to_player:
				_send_earth_meter(peer,exterior)
		return
	if _earth_houses==null or not _earth_meter.tick(Time.get_ticks_usec(),_fixed_ticks_simulated) or _peer_to_player.is_empty():
		return
	var sample := _earth_meter.server_sample(_earth_houses)
	sample["steps_hz"] = _earth_meter.sample.steps_hz
	if earth_regions != null:
		sample["items"] = earth_regions.items.stats()
		sample["local_active"] = sample.items.get("active",0)
	var link = _earth_houses.region
	if link.ready and Time.get_ticks_msec()-link.sampled<2000 and not link.meter.is_empty():
		sample["building_fps"] = link.meter.fps
		sample["building_peak_ms"] = link.meter.peak_ms
		sample.active_bodies += link.meter.active_bodies
		sample.moving = link.meter.moving
		sample.parked = link.meter.parked
	for peer in _peer_to_player:
		_send_earth_meter(peer,sample)


func _teleport_reply(peer: String, serial: int, result: Dictionary) -> void:
	result["serial"] = serial
	_send_on_channel(peer,"EARTH_TELEPORT_RESULT",result,RealtimeChannelPolicy.CONTROL,"RELIABLE_ORDERED")


func _request_teleport(peer: String, session: String, payload: Dictionary) -> void:
	if _earth_houses == null or not _is_peer_compatible(peer, session):
		return
	if not _peer_to_player.has(peer) or _peer_to_session.get(peer) != session:
		return
	var actor: String = _peer_to_player[peer]
	var row: Dictionary = _service.get_player(actor)
	if not row.get("connected",false) or row.get("transport_session_id") != session:
		return
	var gate = _spatial_link.teleport
	if not gate.valid_integer(payload.get("serial"), 1, 2147483647):
		return
	var error: String = gate.queue(peer, session, actor, payload)
	if not error.is_empty():
		_teleport_reply(peer, payload.serial, {"error":error})


func _prepare_teleports() -> void:
	var pending: Dictionary = _spatial_link.teleport.pending
	var focuses := []
	for actor in pending.keys():
		var job: Dictionary = pending[actor]
		if _peer_to_session.get(job.peer) != job.session or _peer_to_player.get(job.peer) != actor:
			pending.erase(actor)
		elif earth_regions != null and not earth_regions.owns(actor):
			if not earth_regions.recall_for_teleport(actor,job):
				_teleport_reply(job.peer, job.serial, {"error":"BUSY"})
				pending.erase(actor)
		elif not _service.product_mutation_allowed(actor) or not _p1b_item_pending.is_empty() or not _outpost.pending.is_empty():
			_teleport_reply(job.peer, job.serial, {"error":"BUSY"})
			pending.erase(actor)
		elif job.body == "earth":
			focuses.append(job.feet)
	if focuses.is_empty():
		return
	for actor in _peer_to_player.values():
		var row: Dictionary = _service.get_player(actor)
		if not row.is_empty() and not MoonSite.contains(row.position.x):
			focuses.append(_earth_soil.map.point(row.position.x,row.position.y,row.position.z))
	_focus_soil(focuses)


func _finish_teleports() -> void:
	var pending: Dictionary = _spatial_link.teleport.pending
	for actor in pending.keys():
		var job: Dictionary = pending[actor]
		if job.has("recall_until") and not job.has("result") and earth_regions != null and not earth_regions.owns(actor):
			continue
		pending.erase(actor)
		var row: Dictionary = _service.get_player(actor)
		if row.get("transport_session_id") != job.session or _peer_to_session.get(job.peer) != job.session:
			continue
		var result: Dictionary = job.get("result", {"error":"BUSY"})
		if result.has("position"):
			var distance: float = _service.range_distance(result.position.x, result.position.z)
			var region: String = _spatial_link.teleport.confirmed_region(
				_service.get_product_seam_state(actor), distance, _service.RANGE_MARGIN)
			var confirmed: bool = row.get("position") == result.position
			if not confirmed and row.has("position"):
				# The authority transfer round-trips geographic doubles through JSON.
				# Both charts need an absolute tolerance, including distant Earth slopes.
				var delta := Vector3(row.position.x-result.position.x,
					row.position.y-result.position.y,row.position.z-result.position.z)
				confirmed = delta.length() < .0001
			if region.is_empty() or not confirmed:
				result = {"error":"BUSY"}
			else:
				result["region_id"] = region
				result["worker"] = "C" if job.body == "moon" else ("A" if region.ends_with("/b") else "B")
		_teleport_reply(job.peer, job.serial, result)


func _reset_result(peer: String, packet: Dictionary) -> void:
	_send_on_channel(peer,"EARTH_RESET_RESULT",packet,RealtimeChannelPolicy.RESYNC,"RELIABLE_ORDERED")


func _switch_surface(key: String) -> String:
	if not _spatial_link.teleport.pending.is_empty():
		return "BUSY"
	# A spectator may be anywhere. Actors and loose bodies must not be
	# undercut or lifted by replacing the field underneath them.
	var points := _hill_players(false)
	if _logging != null and key != _earth_soil.map.relief.key:
		_logging.add_surface_contacts(points)
	for entry in _earth_houses.objects.bodies.values():
		points.append(entry.body.position)
	if _kart_server != null:
		for car in (_kart_server.cars if "cars" in _kart_server else [_kart_server]):
			var q: Dictionary = car.rig.state
			points.append(_earth_soil.map.point(q.x,0,q.z))
	for p: Vector3 in points:
		if Vector2(p.x,p.z+60.).length() > 122. or absf(p.y) > 128.:
			return "SURFACE_BUSY"
	var error: String = _earth_soil.switch_surface(key)
	if error.is_empty():
		_views.clear()
		var frames: Array = _earth_soil.join_frames()
		for packet in frames:
			_earth_houses.region.terrain(packet)
		if earth_regions != null:
			earth_regions.refresh_ground()
		for other in _peer_to_player:
			for packet in frames:
				_send_dig(other,packet)
	return error


func _request_reset(peer: String, session: String, payload: Dictionary) -> void:
	if _earth_houses == null or not _is_peer_compatible(peer,session):
		return
	if not _peer_to_player.has(peer) or _peer_to_session.get(peer) != session:
		return
	var actor: String = _peer_to_player[peer]
	var row: Dictionary = _service.get_player(actor)
	if not row.get("connected",false) or row.get("transport_session_id") != session:
		return
	var error := _earth_reset.authorize(actor,session,payload)
	if error.is_empty():
		if _fatal_persistence_failure or not _service.product_mutation_allowed(actor) or not _p1b_item_pending.is_empty() or not _outpost.pending.is_empty():
			error = "BUSY"
		elif String(payload.scope).begins_with("hill"):
			var lunar := MoonSite.contains(row.position.x)
			var site = _moon_hill if lunar else _hill
			if lunar and site.Reset.GRAVITY.has(payload.scope):
				error = "DENIED"
			elif not site.reset(_moon_soil if lunar else _earth_soil,payload.scope,_hill_players(lunar)):
				error = "OCCUPIED" if site.occupied else "STORE"
			else:
				_hill_broadcast(site.frames())
		elif MoonSite.contains(row.position.x):
			error = "DENIED"
		elif not _earth_houses.region.ready or not _earth_houses.region.resetting.is_empty():
			error = "BUSY"
		elif earth_regions!=null and payload.scope!="buildings" and not earth_regions.surface_confirmed():
			error = "BUSY"
		elif _earth_reset.is_surface(payload.scope):
			error = _switch_surface(String(payload.scope).trim_prefix("surface "))
		else:
			var previous: Dictionary = _earth_soil.field.cuts
			if payload.scope!="buildings" and not _earth_soil.reset_terrain():
				error = "STORE"
			else:
				var link = _earth_houses.region
				if earth_regions != null and payload.scope != "buildings":
					earth_regions.wire.send({"op":"terrain_reset","surface":_earth_soil.map.relief.key})
					earth_regions.refresh_ground()
				link.resetting = {"scope":payload.scope,"serial":payload.serial,"previous":previous,"peer":peer}
				_earth_houses.probes.active.clear()
				link.hits.clear()
				link.command({"op":"reset","scope":payload.scope,"serial":payload.serial})
				return
	if not error.is_empty():
		_reset_result(peer,{"error":error})
		return
	_finish_range_reset(payload)


func _building_owner_lost() -> void:
	var job: Dictionary = _earth_houses.region.resetting
	if not job.is_empty():
		_reset_result(job.peer,{"error":"BUSY"})
	push_warning("EARTH_BUILDING_OWNER_LOST: projections frozen")


func _broadcast_swing(event: Dictionary) -> void:
	for other in _peer_to_player:
		_send(other,"EARTH_SWING",event)


func _finish_range_reset(payload: Dictionary) -> void:
	# Ordered after the new house frames and every previous cut. Any new
	# dig is delivered after this barrier, starting again with revision one.
	for other in _peer_to_player:
		if not String(payload.scope).begins_with("hill") and not _earth_reset.is_surface(payload.scope):
			var target: Dictionary = _service.get_player(_peer_to_player[other])
			if target.has("position") and not MoonSite.contains(target.position.x):
				_spatial_link.reset_actors[_peer_to_player[other]] = payload.scope
		_reset_result(other,{"scope":payload.scope,"serial":payload.serial})
	print("[earth_reset] ",payload.scope," ",payload.serial)


func _sample_excavation(mm: Vector3, actor: String, version: int) -> Dictionary:
	var center := mm * 0.001
	var position: Vector3 = _earth_soil.map.inverse(center)
	var boundary: float = _service.range_distance(position.x,position.z)
	# Split the overlapping brush by sample ownership at the tape. Movement
	# hysteresis does not move the boundary between the two owners of matter.
	var radius: float = (center - _earth_soil.map.CENTER).length()
	var margin: float = 1.01 * _earth_soil.map.SEA_R / maxf(1.0,radius)
	var split := absf(boundary) <= margin
	var sides := ["A","B"] if split else ["B" if boundary <= 0.0 else "A"]
	var rect := Vector3(_service.RANGE_CENTRE.x,_service.RANGE_CENTRE.y,_service.RANGE_HALF_SIZE)
	var cuts: Array = _earth_soil.field.local_cuts(center)
	var result := {}
	for side in sides:
		var args := [mm,cuts,side if split else "",rect,_earth_soil.map.relief.key]
		var reply: Dictionary = _spatial_link.call_worker({"op":"earth_cut","actor":actor,
			"region":"B" if side == "A" else "A","x":position.x,"base":version,
			"input":Marshalls.raw_to_base64(var_to_bytes(args))})
		if not reply.get("removed") is Dictionary:
			_enter_persistence_failure("EARTH_CUT_UNAVAILABLE")
			return {"error":true}
		for id in reply.removed:
			result[id] = result.get(id,0) + int(reply.removed[id])
	return result


func _send_dig(peer: String, packet: Dictionary) -> void:
	if not _send_on_channel(peer, "EARTH_DIG", packet, RealtimeChannelPolicy.RESYNC, "RELIABLE_ORDERED"):
		push_error("EARTH_DIG_SEND_FAILED")


func _dig(actor: String, peer: String, row: Dictionary, pitch: float, serial: int) -> void:
	if _earth_houses!=null and (not _earth_houses.region.ready or not _earth_houses.region.resetting.is_empty()):
		_send(peer,"EARTH_DIG_MISS",{"reject":"BUSY"})
		return
	var packet: Dictionary = _earth_soil.dig(actor, row, pitch, serial)
	if packet.is_empty():
		return
	if packet.has("reject"):
		_send(peer, "EARTH_DIG_MISS", packet)
		return
	if _earth_houses!=null:
		_earth_houses.region.terrain(packet)
	if earth_regions!=null:
		if earth_regions.role=="A":
			earth_regions.wire.send({"op":"outside_cut","packet":packet})
		else:
			earth_regions.ground_change(packet)
	print("[earth_dig] ", JSON.stringify(_earth_soil.last), " mesh=", _earth_soil.checksum)
	for other in _peer_to_player:
		_send_dig(other, packet)


# Each viewer has independent LOD per tower. A full snapshot must precede
# deltas when a viewer approaches, even if the tower has stopped moving.
const TOWER_NEAR_M := 60.0
const TOWER_FAR_M := 72.0
var _distant := {}
var _preview_due := {}


static func _tower_distant(player: Vector3, site: Vector3, was_far: bool) -> bool:
	var radius := TOWER_NEAR_M if was_far else TOWER_FAR_M
	return player.distance_squared_to(site)>radius*radius


func _update_tower_interest(peer: String, joining: bool) -> void:
	if joining or not _distant.has(peer):
		_distant[peer] = {}
		_preview_due.erase(peer)
	var pos: Dictionary = _service.get_player(_peer_to_player[peer]).get("position",{})
	if pos.is_empty():
		return
	var player := Vector3(pos.x,pos.y,pos.z)
	var levels: Dictionary = _distant[peer]
	for i in _earth_houses.towers.frames.size():
		var frame = _earth_houses.towers.frames[i]
		var site: int = _earth_houses.Row.FIRST+i
		var far := _tower_distant(player,frame.position,levels.get(site,false))
		if levels.get(site,false)==far:
			continue
		levels[site] = far
		if _preview_due.has(peer):
			_preview_due[peer].erase(site)
		if not joining and frame.stream.revision>0:
			_send_house_frame(peer,{"stats":frame.stream.stats} if far else frame.stream.snapshot())


func _range_interest() -> void:
	for old in _distant.keys():
		if not _peer_to_player.has(old):
			_distant.erase(old)
			_preview_due.erase(old)
	for peer in _peer_to_player:
		_update_tower_interest(peer,false)


func _send_house_frame(peer: String, packet: Dictionary) -> void:
	if packet.is_empty():
		return
	var site := int(packet.stats.site)
	if _distant.get(peer,{}).get(site,false):
		var now := Time.get_ticks_msec()
		if not _preview_due.has(peer):
			_preview_due[peer] = {}
		if packet.stats.phase and now<_preview_due[peer].get(site,0):
			return
		_preview_due[peer][site] = now+150
		packet = _earth_houses.region.previews[site]
	_send_on_channel(peer, "EARTH_HOUSE_FRAME", packet, RealtimeChannelPolicy.RESYNC, "RELIABLE_ORDERED")


func _send_objects(peer: String, packet: Dictionary) -> void:
	_send_on_channel(peer, "EARTH_OBJECTS", packet, RealtimeChannelPolicy.RESYNC, "RELIABLE_ORDERED")


func _broadcast_objects(packet: Dictionary) -> void:
	if earth_regions != null:
		earth_regions.object_view(packet)
	if earth_regions==null:
		_earth_houses.region.command({"op":"supports","packet":packet})
	for peer in _peer_to_player:
		_send_objects(peer, packet)


func _broadcast_house_frame(packet: Dictionary) -> void:
	for peer in _peer_to_player:
		_send_house_frame(peer, packet)


func _broadcast_probe(packet: Dictionary) -> void:
	for peer in _peer_to_player:
		_send(peer, "EARTH_PROBE", packet)


# A periodic checkpoint can occupy the writer for several ticks. Defer the
# input before raycast/impulse, never retry damage on a remembered item ID.
var _waiting_picks := {}


func _pick_busy() -> bool:
	if not _p1b_item_pending.is_empty() or not _outpost.pending.is_empty():
		return true
	return _p1b_item_async_enabled and (not _gate_can_accept() or _movement_checkpoint_writer.is_busy()
			or _p1b_item_async_owner.get_report().get("phase") != "IDLE")


func _resume_picks() -> void:
	for peer in _waiting_picks.keys():
		var request: Dictionary = _waiting_picks[peer]
		if (Time.get_ticks_msec() > request.until or _peer_to_session.get(peer) != request.session
				or _peer_to_player.get(peer) != request.actor):
			_waiting_picks.erase(peer)
			continue
		if _pick_busy():
			continue
		_waiting_picks.erase(peer)
		var row: Dictionary = _service.get_player(request.actor)
		# Only Earth swings can enter this queue. A transfer can preserve yaw and epoch.
		if (row.get("ownership_epoch") == request.epoch and row.get("orientation_yaw") == request.yaw
				and not MoonSite.contains(row.position.x)):
			_earth_strike(peer,request.session,request.payload)


func _timber_busy(peer: String) -> void:
	_send(peer,"EARTH_DIG_MISS",{"reject":"BUSY","notice":"Древесина занята. Повторите действие"})


func _earth_strike(peer: String, session: String, payload: Dictionary) -> void:
	var outside_dig: bool = earth_regions!=null and earth_regions.role=="A" and payload.get("tool")=="shovel"
	if (_earth_houses==null and not outside_dig) or not _is_peer_compatible(peer, session):
		return
	# A queued swing re-enters here without passing through the wire handler.
	if _kart_server != null and _kart_server.driving(session):
		return
	if not _peer_to_player.has(peer) or _peer_to_session.get(peer) != session:
		return
	var actor: String = _peer_to_player[peer]
	var row: Dictionary = _service.get_player(actor)
	if not row.get("connected", false) or row.get("transport_session_id") != session:
		return
	if not _service.product_mutation_allowed(actor):
		return
	var pitch = payload.get("pitch")
	var serial = payload.get("serial")
	if typeof(pitch) not in [TYPE_FLOAT, TYPE_INT] or not is_finite(pitch) or absf(pitch) > 1.55:
		return
	if typeof(serial) not in [TYPE_INT, TYPE_FLOAT] or not is_finite(serial) or serial < 1 or serial > 2147483647 or serial != int(serial):
		return
	var tool = payload.get("tool", "")
	if earth_regions!=null and tool=="shovel":
		if not earth_regions.owns(actor) or payload.get("m3_epoch")!=earth_regions.generations.get(actor,0):
			return
		if earth_regions.role=="A":
			if (not MoonSite.contains(row.position.x) and not earth_regions.graph.busy()
					and preload("res://scripts/world/earth/earth_sight.gd").valid(payload.get("sight",[]))
					and _service.get_canonical_item_graph_port().earth_shovel_selected(actor)):
				_dig(actor,peer,row,pitch,int(serial))
			return
	if MoonSite.contains(row.position.x):
		# On-site test tools. No Earth item is minted or consumed.
		if tool in ["shovel","pickaxe","fill","ram"]:
			if not _hill_action(actor,peer,row,pitch,int(serial),tool):
				var stroke: Dictionary = _moon_soil.excavate(actor,row,pitch,int(serial),tool,_hill_players(true))
				if stroke.has("reject"):
					_send(peer,"EARTH_DIG_MISS",stroke)
				elif not stroke.is_empty():
					_hill_broadcast([stroke])
		return
	var sight = payload.get("sight",[])
	if not preload("res://scripts/world/earth/earth_sight.gd").valid(sight):
		return
	if not _earth_houses.region.resetting.is_empty():
		return
	if tool == "pickaxe" and _pick_busy():
		if (_service.get_canonical_item_graph_port().earth_pick_selected(actor)
				and (not _waiting_picks.has(peer) or serial > _waiting_picks[peer].payload.serial)):
			_waiting_picks[peer] = {"session":session,"actor":actor,"epoch":row.ownership_epoch,
				"yaw":row.orientation_yaw,"until":Time.get_ticks_msec()+580,
				"payload":{"pitch":pitch,"serial":serial,"tool":tool,"sight":sight}}
		return
	if tool == "probe":
		if _service.get_canonical_item_graph_port().earth_hand_ids(actor).is_empty():
			_earth_houses.probes.request(actor,row,pitch,int(serial),payload,_earth_soil)
		return
	if not _p1b_item_pending.is_empty() or not _outpost.pending.is_empty():
		return
	if actor == _earth_houses.probes.ADMIN and _earth_houses.probes.mode >= 0:
		return
	if tool in ["axe","saw","gather","wall"] and _logging != null:
		if tool in ["gather","wall"] or _service.get_canonical_item_graph_port().earth_axe_selected(actor):
			if tool in ["gather","wall"]:
				if earth_regions != null and not earth_regions.graph.may_harvest(actor):
					if not earth_regions.graph.reserve_timber(peer,session,actor,payload):
						_timber_busy(peer)
					return
				if not _prepare_harvest(actor):
					_timber_busy(peer)
					return
			var notice := _logging.act(actor,row,pitch,int(serial),sight,_earth_soil,tool=="saw",tool,_hill_players())
			if not notice.is_empty():
				if tool in ["gather","wall"]:
					if not _deliver_harvest(_logging, actor):
						return
					if _logging.inventory_graph == null:
						_send(peer,"EARTH_SWING",{"wood":_logging.inventory(actor)})
					_send(peer,"EARTH_SWING",{"actor":actor,"site":-1,"notice":notice})
				else:
					for other in _peer_to_player:
						_send(other,"EARTH_SWING",{"actor":actor,"site":-1,"notice":notice,"axe":true})
		return
	if tool in ["shovel","fill","ram"]:
		if _service.get_canonical_item_graph_port().earth_shovel_selected(actor) and not _hill_action(actor,peer,row,pitch,int(serial),tool) and tool == "shovel":
			_dig(actor, peer, row, pitch, int(serial))
		return
	# The active region routes item mutations. Both sides share the
	# same Earth collision space and equipped-tool checks.
	if tool != "pickaxe" or not _service.get_canonical_item_graph_port().earth_pick_selected(actor):
		return
	if _hill_action(actor,peer,row,pitch,int(serial),tool):
		return
	var event: Dictionary = _earth_houses.strike(actor, row, pitch, int(serial), sight)
	if not event.is_empty():
		var id := str(event.get("item",""))
		if id.begins_with("item/") or id.begins_with("container/earth/station/"):
			_commit_contact(peer,session,row.ownership_epoch,int(serial),id,0)
		for other in _peer_to_player:
			_send(other, "EARTH_SWING", event)


func _authorize_round(shot: Dictionary) -> bool:
	var actor: String = _earth_houses.probes.ADMIN
	var row: Dictionary = _service.get_player(actor)
	return (not _fatal_persistence_failure and row.get("connected",false)
			and row.get("transport_session_id") == shot.session and row.get("ownership_epoch") == shot.epoch
			and _service.product_mutation_allowed(actor)
			and _service.get_canonical_item_graph_port().earth_hand_ids(actor).is_empty())


func _probe_contact(shot: Dictionary, id: String, amount: int) -> bool:
	if _pick_busy():
		return false
	for peer in _peer_to_player:
		if _peer_to_player[peer] == _earth_houses.probes.ADMIN and _peer_to_session.get(peer) == shot.session:
			_commit_contact(peer,shot.session,shot.epoch,shot.serial,id,amount)
			return true
	return false


func _commit_contact(peer: String, session: String, epoch: int, serial: int, id: String, damage: int) -> void:
	var actor: String = _peer_to_player.get(peer,"")
	if earth_regions!=null and not earth_regions.owns(actor):
		if earth_regions._live(actor):
			earth_regions.wire.send({"op":"graph","kind":"contact","actor":actor,
				"epoch":earth_regions.generations.get(actor,0),"token":earth_regions.bindings[actor].token,
				"serial":serial,"id":id,"damage":damage})
		return
	var graph = _service.get_canonical_item_graph_port()
	var source := "probe" if damage else "strike"
	var operation := "operation/earth/%s/%s/%d" % [source,session.sha256_text(),serial]
	graph.earth_contact_operation = operation
	graph.earth_probe_damage = damage
	_handle_item_command(peer,session,{"operation_id":operation,"command_type":"item.strike",
		"m3_epoch":earth_regions.generations.get(actor,0) if earth_regions!=null else 0,
		"ownership_epoch":epoch,"payload":{"item_id":id}})
	graph.earth_contact_operation = ""
	graph.earth_probe_damage = 0


func setup(config: Dictionary) -> Dictionary:
	var enabled := OS.has_environment("DWS_SPATIAL_PORT")
	var region := OS.get_environment("DWS_M3_PAIR_ROLE")
	if OS.get_environment("DWS_EARTH_MVP") == "1" and not enabled and region != "A":
		return _failure("EARTH_MVP_TWO_WORKERS_REQUIRED")
	if enabled and (not config.get("product_seam_enabled", false) or not config.get("persistence_root", "")):
		return _failure("SPATIAL_PRODUCT_SEAM_REQUIRED")
	var result := super.setup(config)
	if result.success and not region.is_empty():
		earth_regions = preload("res://scripts/world/earth/earth_regions.gd").new()
		# Bound catch-up work of the local rigid-body solver. Network movement
		# retains its independent fixed-tick clock.
		Engine.max_physics_steps_per_frame = 2
		earth_regions.folder = String(config.persistence_root)
		if not earth_regions.open(self):
			stop()
			return _failure("EARTH_REGIONAL_LINK_FAILED")
		if region == "A":
			_earth_soil = preload("res://scripts/world/earth/earth_regional_terrain.gd").new()
			var startup_profile := OS.get_environment("DWS_EARTH_SURFACE")
			if not _earth_soil.start(OS.get_environment("DWS_EARTH_VOXEL_ROOT"),region,
					startup_profile if startup_profile != "" else _earth_soil.Relief.DEFAULT):
				stop()
				return _failure("EARTH_VOXEL_STORE_INVALID")
			earth_regions.Move.earth_floor = _earth_soil
			if not earth_regions.setup_items(null):
				stop()
				return _failure("EARTH_REGION_PHYSICS_LINK_FAILED")
			_setup_earth_fleet()
			earth_regions.kart = _kart_server
			return result
	if enabled and result.success:
		_spatial_link = preload("res://scripts/runtime/networked_gameplay/spatial_lab/earth_link.gd").new()
		if not _spatial_link.open():
			stop()
			return _failure("SPATIAL_LINK_REQUIRED")
		_service.bind_spatial_link(_spatial_link if earth_regions == null else earth_regions)
		_outpost = preload("res://scripts/runtime/networked_gameplay/spatial_lab/earth_outpost_port.gd").new()
		_outpost.bind(self, _spatial_link)
		if OS.get_environment("DWS_EARTH_MVP") == "1":
			_earth_houses = load("res://scripts/world/earth/earth_buildings.gd").new()
			add_child(_earth_houses)
			if OS.has_environment("DWS_PLANET_HOST"):
				add_child(load("res://scripts/world/planetary/streaming/mvp_host.gd").new())
			var link := preload("res://scripts/world/earth/earth_building_link.gd").new()
			if not link.open():
				stop()
				return _failure("EARTH_BUILDING_OWNER_REQUIRED")
			_earth_houses.region = link
			link.swing.connect(_broadcast_swing)
			link.reset_done.connect(_finish_range_reset)
			link.lost.connect(_building_owner_lost)
			_earth_houses.setup(true)
			_earth_houses.changed.connect(_broadcast_house_frame)
			_earth_soil = preload("res://scripts/world/earth/earth_excavation.gd").new()
			var path := OS.get_environment("DWS_EARTH_VOXEL_ROOT")
			if path.is_empty():
				path = String(config.persistence_root).path_join("earth-excavation")
			var profile := OS.get_environment("DWS_EARTH_SURFACE")
			if profile.is_empty():
				profile = _earth_soil.Relief.DEFAULT
			if earth_regions!=null:
				_earth_soil = preload("res://scripts/world/earth/earth_regional_terrain.gd").new()
			if not (_earth_soil.start(path,region,profile) if earth_regions!=null else _earth_soil.open(path,profile)):
				stop()
				return _failure("EARTH_VOXEL_STORE_INVALID")
			if earth_regions==null:
				_earth_soil.sample_region = _sample_excavation
			_earth_houses.Movement.earth_floor = _earth_soil
			_earth_houses.bind_terrain(_earth_soil)
			for packet in _earth_soil.join_frames():
				link.terrain(packet)
			_earth_houses.enable_objects()
			_logging = Logging.new()
			_logging.set_surface(_earth_soil.map.relief)
			_earth_soil.surface_changed.connect(_logging.set_surface)
			_earth_houses.add_child(_logging)
			_earth_houses.objects.logging = _logging
			_logging.storage_failed.connect(_enter_persistence_failure.bind("EARTH_TIMBER_STORE_WRITE"))
			if not _logging.open(path):
				stop()
				return _failure("EARTH_TIMBER_STORE_INVALID")
			if earth_regions != null:
				if not earth_regions.setup_items(_earth_houses.objects,link):
					stop()
					return _failure("EARTH_REGION_PHYSICS_LINK_FAILED")
				link.fragments.connect(earth_regions.items.export_fragments)

			if OS.get_environment("DWS_EARTH_WORKSHOP")=="1":
				_workshop = preload("res://scripts/construction/workshop/server.gd").new()
				add_child(_workshop)
				_workshop.storage_failed.connect(_enter_persistence_failure.bind("EARTH_WORKSHOP_STORE_WRITE"))
				if not _workshop.start(_earth_houses,path):
					stop()
					return _failure("EARTH_WORKSHOP_STORE_INVALID")
			if not _hill.setup(_earth_soil,_earth_houses.objects,path):
				stop()
				return _failure("EARTH_HILL_STORE_INVALID")
			if OS.get_environment("DWS_EARTH_MVP") == "1":
				_logging.inventory_graph = _service.get_canonical_item_graph_port()
				_hill.inventory_graph = _logging.inventory_graph
			if not _setup_moon(path):
				stop()
				return _failure("MOON_HILL_STORE_INVALID")
			_spatial_link.teleport.objects = _earth_houses.objects
			_earth_houses.probes.authorize = _authorize_round
			_earth_houses.probes.commit_hit = _probe_contact
			_setup_earth_fleet()
			_spatial_link.kart = _kart_server
			_earth_houses.probes.kart = _kart_server
			_earth_houses.probes.event.connect(_broadcast_probe)
			_earth_houses.objects.changed.connect(_broadcast_objects)
	return result

func _setup_earth_fleet() -> void:
	if OS.get_environment("DWS_EARTH_KART")=="1":
		if OS.get_environment("DWS_DUEL")=="1":
			_kart_server = preload("res://scripts/research/vehicles/earth_fleet.gd").new()
		else:
			_kart_server = preload("res://scripts/research/vehicles/earth_kart_server.gd").new()
		add_child(_kart_server)
		_kart_server.start(self)


func _run_fixed_tick(server_tick: int) -> void:
	if _spatial_link == null:
		super._run_fixed_tick(server_tick)
		if earth_regions != null:
			if _kart_server != null:
				_kart_server.advance(server_tick)
			earth_regions.after_tick(server_tick)
		return
	if _fatal_persistence_failure:
		return
	_spatial_link.tick = server_tick
	if not _spatial_link.teleport.pending.is_empty():
		_prepare_teleports()
		if _fatal_persistence_failure:
			return
	super._run_fixed_tick(server_tick)
	if not _spatial_link.teleport.pending.is_empty() and not _fatal_persistence_failure and not _spatial_link.failed:
		_finish_teleports()
	if _earth_houses != null and _p1b_item_pending.is_empty() and _outpost.pending.is_empty():
		var graph = _service.get_canonical_item_graph_port()
		if _logging != null and _logging.inventory_graph != null:
			for actor in _peer_to_player.values():
				if not _migrated_stock.has(actor) or _logging.outbox.has(actor) or _hill.outbox.has(actor):
					if _service.product_mutation_allowed(actor):
						_prepare_harvest(actor)
		var mask: int = graph.earth_station_mask()
		if _earth_houses.region.station_mask!=mask:
			_earth_houses.region.station_mask = mask
			_earth_houses.region.command({"op":"station","mask":mask})
		_earth_houses.objects.station.sync(mask)
		_earth_houses.objects.reconcile(graph.earth_world_items())
		if _moon_objects != null:
			_moon_objects.reconcile(graph.earth_world_items(true))
		var probes = _earth_houses.probes
		if probes.mode >= 0:
			var owner: Dictionary = _service.get_player(probes.ADMIN)
			if not owner.get("connected",false) or MoonSite.contains(owner.position.x) or owner.get("transport_session_id") != probes.session or not graph.earth_hand_ids(probes.ADMIN).is_empty():
				probes.stow()
	if not _waiting_picks.is_empty() and not _fatal_persistence_failure and not _spatial_link.failed:
		_resume_picks()
	if _earth_houses!=null:
		_range_interest()
	if server_tick % 4 == 0 and _earth_houses != null:
		if _logging != null:
			var contacts := _hill_players()
			if _kart_server != null:
				for car in (_kart_server.cars if "cars" in _kart_server else [_kart_server]):
					var q: Dictionary = car.rig.state
					contacts.append(_earth_soil.map.point(q.x,0,q.z))
			_logging.update_players(contacts)
			_earth_soil.timber_obstacles = _logging.obstacles(_earth_soil.map)
			for cell in _logging.falling:
				if not _logging.falling[cell].freeze:
					_logging.changes.append(_logging.tree_packet(cell))
			for change in _logging.changes:
				for other in _peer_to_player:
					_send(other,"EARTH_SWING",{"wood":change})
			_logging.changes.clear()
		_publish_timber()
		_hill_broadcast(_hill.motion())
		_hill_broadcast(_moon_hill.motion())
	if _kart_server!=null:
		_kart_server.advance(server_tick)
	if earth_regions != null:
		earth_regions.after_tick(server_tick)
	if server_tick % 6 == 0 and not _spatial_link.failed:
		_send_spatial_frame(server_tick)
	if _spatial_link.failed:
		# Never run an unfenced local fallback for an unavailable supervisor.
		_enter_persistence_failure("SPATIAL_LINK_LOST")

# An expiring camera interest loads at most one additional page window
# per connected actor. It grants no physical presence or tool reach.
var _views := {}


func _observe_surface(peer: String, session: String, payload: Dictionary) -> void:
	if _earth_soil == null or not _peer_to_player.has(peer) or _peer_to_session.get(peer) != session:
		return
	if not _is_peer_compatible(peer, session):
		return
	var actor: String = _peer_to_player[peer]
	var now := Time.get_ticks_msec()
	if now < _views.get(actor,{}).get("time",-300) + 300:
		return
	var xyz = payload.get("point")
	if not xyz is Array or xyz.size() != 3:
		return
	for v in xyz:
		if typeof(v) not in [TYPE_FLOAT,TYPE_INT] or not is_finite(v):
			return
	var point := Vector3(xyz[0],xyz[1],xyz[2])
	var radial: Vector3 = point - _earth_soil.map.CENTER
	if absf(radial.length() - _earth_soil.map.RADIUS) > 12000.:
		return
	var up := radial.normalized()
	var floor_point: Vector3 = _earth_soil.map.CENTER + up * (_earth_soil.map.RADIUS + _earth_soil.map.surface(up))
	_views[actor] = {"session":session, "time":now, "point":floor_point}


func _focus_soil(focuses: Array) -> void:
	for peer in _peer_to_player:
		var view: Dictionary = _views.get(_peer_to_player[peer],{})
		if not view.is_empty() and _peer_to_session.get(peer) == view.session and Time.get_ticks_msec()-view.time < 1300:
			focuses.append(view.point)
	_earth_houses.add_focus(focuses)
	_service.get_canonical_item_graph_port().add_earth_item_focus(focuses)
	match _earth_soil.focus(focuses):
		"error":
			_enter_persistence_failure("EARTH_VOXEL_PAGE_INVALID")
			return
		"changed":
			if earth_regions != null:
				earth_regions.refresh_ground()
			var pages: Array = _earth_soil.join_frames()
			for page in pages:
				_earth_houses.region.terrain(page)
			for peer in _peer_to_player:
				for packet in pages:
					_send_dig(peer,packet)


func _send_spatial_frame(server_tick: int) -> void:
	if earth_regions==null and _p1b_item_pending.is_empty() and _outpost.pending.is_empty() and not _outpost.sync_sessions():
		_spatial_link.failed = true
		return
	var actors := {}
	var focuses := []
	for logical_id in _peer_to_player.values():
		var row: Dictionary = _service.get_player(logical_id)
		if row.is_empty():
			continue
		var seam: Dictionary = _service.get_product_seam_state(logical_id)
		actors[logical_id] = {
			"x": row.position.x, "z": row.position.z, "seq": row.last_input_sequence,
			"region": "B" if seam.region_id == "region/user1/b" else "A",
			"entity": row.player_entity_id, "session_epoch": row.ownership_epoch,
		}
		if OS.get_environment("DWS_EARTH_MVP") == "1":
			if MoonSite.contains(row.position.x):
				actors[logical_id]["body"] = "moon"
			else:
				focuses.append(_earth_soil.map.point(row.position.x,row.position.y,row.position.z))
			actors[logical_id]["crossings"] = seam.get("crossings", 0)
			if _p1b_item_pending.is_empty() and _outpost.pending.is_empty():
				actors[logical_id]["carried"] = _service.get_canonical_item_graph_port().earth_carried_ids(logical_id)
	if _earth_soil != null:
		_focus_soil(focuses)
		if _fatal_persistence_failure:
			return
	var request := {"op": "frame", "tick": server_tick, "actors": actors}
	if _kart_server!=null:
		if _kart_server.has_method("regional_rows"):
			request.vehicles = _kart_server.regional_rows()
		else:
			request.vehicle = _kart_server.regional_row()
	# Refresh only on committed command results. Do not publish the tentative
	# item graph of an in-flight asynchronous mutation.
	if _spatial_link.projection_dirty and _p1b_item_pending.is_empty():
		var items: Dictionary = _service.create_canonical_item_graph_snapshot()
		var build: Dictionary = _construction_bridge.get_snapshot_packet() if _construction_bridge != null else {}
		request["view"] = {"items": items.get("checksum", ""),
			"construction": build.get("state_bundle", {}).get("checksum", "")}
		_spatial_link.projection_dirty = false
	if not _spatial_link.call_worker(request).get("committed", false):
		_spatial_link.failed = true

func set_construction_bridge(bridge) -> Dictionary:
	# Compatibility quarantine for the legacy SimulatorApp Earth prebind.
	# P4.4 must bind Construction only after the canonical gameplay service has
	# been set up/recovered, so the old fixture bridge is validated but never
	# installed as the live M3 bridge. The real P4 bridge is created below in
	# _setup_v0_p4_live_composition() before transport start.
	if _configured:
		return _failure("M3_CONSTRUCTION_BRIDGE_MUST_BE_SET_BEFORE_SETUP")
	if bridge == null or not bridge.has_method("connect_player") or not bridge.has_method("submit_player_command"):
		return _failure("M3_CONSTRUCTION_BRIDGE_INVALID")
	_v0_p4_legacy_prebind_ignored = true
	return _success({"deferred_to_v0_p4_live_composition": true})


func _setup_v0_p4_live_composition(config: Dictionary) -> Dictionary:
	_v0_p4_composition_report = {
		"enabled": false,
		"bound_before_clients": false,
		"single_item_graph_identity": false,
		"fixture_material_truth_present": false,
	}
	var world_id := String(config.get("world_id", "")).strip_edges().to_lower()
	if world_id != "earth":
		return _success({"v0_p4_construction": _v0_p4_composition_report.duplicate(true)})
	if not bool(config.get("enable_v0_p4_construction", true)):
		return _success({"v0_p4_construction": _v0_p4_composition_report.duplicate(true)})
	if _construction_bridge != null:
		return _failure("V0_P4_CONSTRUCTION_BRIDGE_ALREADY_BOUND")
	if _service == null or not _service.has_method("get_canonical_item_graph_port"):
		return _failure("V0_P4_CANONICAL_GAMEPLAY_SERVICE_REQUIRED")
	var canonical_item_graph = _service.get_canonical_item_graph_port()
	if canonical_item_graph == null:
		return _failure("V0_P4_CANONICAL_ITEM_GRAPH_REQUIRED")
	if (
		not canonical_item_graph.has_method("preflight_server_construction_consume")
		or not canonical_item_graph.has_method("apply_server_construction_consume")
	):
		return _failure("V0_P4_CANONICAL_ITEM_GRAPH_NOT_CONSTRUCTION_CAPABLE")
	var repository_root := String(config.get("construction_repository_root", "")).strip_edges()
	if repository_root.is_empty():
		var persistence_root := String(config.get("persistence_root", "")).strip_edges()
		if not persistence_root.is_empty():
			repository_root = "%s/v0-p4-construction-m0" % persistence_root
		else:
			repository_root = "user://v0-p4-construction/runtime-%d-%d" % [
				OS.get_process_id(),
				get_instance_id(),
			]
	var saved: Dictionary = {}
	if _persistence_enabled:
		saved = _recovery_authority.construction_checkpoint()
		repository_root = repository_root.path_join("m6-workspace")
		var prepared := V0P4EarthOutpostAuthority.prepare_workspace(repository_root, saved)
		if not prepared.get("success", false):
			return prepared
	var authority_result: Dictionary = V0P4EarthOutpostAuthority.create_gateway(
		canonical_item_graph,
		_authority_owner_id,
		_authority_epoch,
		repository_root
	)
	if not bool(authority_result.get("success", false)):
		return authority_result
	var details: Dictionary = Dictionary(authority_result.get("details", {}))
	if not bool(details.get("single_item_graph_identity", false)):
		return _failure("V0_P4_CANONICAL_ITEM_GRAPH_IDENTITY_MISMATCH")
	if bool(details.get("fixture_material_truth_present", true)):
		return _failure("V0_P4_FIXTURE_MATERIAL_TRUTH_FORBIDDEN")
	if _persistence_enabled:
		if not saved.is_empty():
			var restored := V0P4EarthOutpostAuthority.restore_checkpoint(details, saved)
			if not restored.get("success", false):
				return restored
		if not _service.construction_ledger_matches(saved.get("gateway", {})):
			return _failure("M6_CONSTRUCTION_REPLAY_MISMATCH")
		_durable_construction = details
	var construction_bridge = V0P4ConstructionBridge.new()
	var bridge_setup: Dictionary = construction_bridge.setup(details.get("gateway"))
	if not bool(bridge_setup.get("success", false)):
		return bridge_setup
	_construction_bridge = construction_bridge
	_v0_p4_composition_report = {
		"enabled": true,
		"bound_before_clients": true,
		"single_item_graph_identity": true,
		"fixture_material_truth_present": false,
		"legacy_prebind_ignored": _v0_p4_legacy_prebind_ignored,
		"repository_root": repository_root,
		"construct_id": String(details.get("construct_id", "")),
		"build_plan_id": String(details.get("build_plan_id", "")),
		"p4_construction_consume_ready": true,
		"resource_mining_bound_to_same_service": (
			_service.has_method("get_resource_mining_port")
			and _service.get_resource_mining_port() != null
		),
	}
	return _success({"v0_p4_construction": _v0_p4_composition_report.duplicate(true)})


func _setup_network_condition_simulator(config: Dictionary) -> Dictionary:
	# P4.4 reuses the existing M3 setup seam that already runs after M6 recovery
	# and before Boundary.start_server(). This keeps Construction bound to the
	# recovered canonical M4 owner without changing the generic P2 runtime.
	var composition: Dictionary = _setup_v0_p4_live_composition(config)
	if not bool(composition.get("success", false)):
		return composition
	return super._setup_network_condition_simulator(config)


func get_v0_p4_composition_report() -> Dictionary:
	return _v0_p4_composition_report.duplicate(true)


func _ensure_input_buffer(peer_id: String, logical_id: String):
	# The live Earth product opts into pressure compaction. Other compositions
	# retain the accepted NX3 default FIFO implementation without modification.
	if not bool(_v0_p4_composition_report.get("enabled", false)):
		return super._ensure_input_buffer(peer_id, logical_id)
	if _peer_input_buffers.has(peer_id):
		return _peer_input_buffers[peer_id]
	var buffer = Live2PressureInputBuffer.new()
	var configured: Dictionary = buffer.configure(_last_processed_input_sequence(logical_id))
	if not bool(configured.get("success", false)):
		return null
	_peer_input_buffers[peer_id] = buffer
	return buffer


func _send_result(peer_id: String, operation_id: String, command_type: String, result: Dictionary, item_graph_delta: Dictionary = {}) -> bool:
	if not bool(result.get("success", false)):
		var queue: Dictionary = {}
		var buffer = _peer_input_buffers.get(peer_id)
		if buffer != null:
			queue = buffer.get_report(_server_tick)
			queue["capacity"] = FixedTickInputBuffer.MAX_PENDING_INPUTS
		var recorded: Dictionary = _live2_diagnostics.record_rejection({
			"peer_id": peer_id,
			"player_id": String(_peer_to_player.get(peer_id, "")),
			"operation_id": operation_id,
			"command_type": command_type,
			"error_code": String(result.get("error_code", "COMMAND_REJECTED")),
			"stage": _last_movement_rejection_stage if command_type == "PLAYER_INPUT" else "COMMAND",
			"server_tick": _server_tick,
			"queue": queue,
		})
		if bool(recorded.get("should_log", false)):
			_debug_event("COMMAND_REJECTED", recorded.get("entry", {}))
	if _spatial_link != null and result.get("success", false) and command_type != "PLAYER_INPUT":
		_spatial_link.projection_dirty = true
	# Diagnostics never rewrite the canonical result or suppress its delivery.
	return super._send_result(peer_id, operation_id, command_type, result, {} if earth_regions!=null else item_graph_delta)


func _broadcast_item_delta(delta: Dictionary, excluded_peer_id: String, reason: String) -> void:
	if earth_regions==null:
		super._broadcast_item_delta(delta,excluded_peer_id,reason)


func _handle_message(peer_id: String, session_id: String, payload: Dictionary) -> void:
	var started_us := Time.get_ticks_usec()
	_handle_v0_message(peer_id, session_id, payload)
	_live2_diagnostics.observe_handler(
		String(payload.get("type", "")),
		float(Time.get_ticks_usec() - started_us) / 1000.0
	)


var _tower_retry := {}


func _handle_v0_message(peer_id: String, session_id: String, payload: Dictionary) -> void:
	var message_type := String(payload.get("type", ""))
	if message_type=="WORKSHOP_EDIT":
		if _workshop!=null:
			_workshop.receive(self,peer_id,session_id,payload)
		return

	if earth_regions != null:
		if earth_regions.role=="A" and message_type=="EARTH_STRIKE" and payload.get("tool")=="shovel":
			if _is_peer_compatible(peer_id,session_id):
				_earth_strike(peer_id,session_id,payload)
			return
		if message_type=="ITEM_COMMAND":
			if _is_peer_compatible(peer_id,session_id):
				_handle_item_command(peer_id,session_id,payload)
			return
		if message_type == "EARTH_LOAD":
			earth_regions.items.request(peer_id, session_id, payload)
			return
		if message_type == "EARTH_PAIR":
			earth_regions.bind_client(peer_id,session_id,String(payload.get("token","")))
			return
		if message_type in ["PLAYER_INPUT","PLAYER_INPUT_BATCH","MOVE","KART_ENTER","KART_LEAVE","KART_DRIVE"]:
			if not earth_regions.owns(_peer_to_player.get(peer_id,"")):
				return
		if earth_regions.role == "A" and message_type not in [
			"COMPATIBILITY_HELLO","JOIN","LEAVE","PLAYER_INPUT","PLAYER_INPUT_BATCH",
			"KART_ENTER","KART_LEAVE","KART_SYNC","KART_DRIVE","AVATAR_POSE_V1"]:
			return
	if _kart_server!=null:
		if message_type in ["KART_ENTER","KART_LEAVE","KART_SYNC","KART_DRIVE"]:
			_kart_server.receive(peer_id,session_id,payload)
			if (message_type == "KART_ENTER" and _kart_server.driving(session_id)
					and _waiting_picks.get(peer_id,{}).get("session") == session_id):
				_waiting_picks.erase(peer_id)
			return
		if message_type == "EARTH_TELEPORT" and _kart_server.driving(session_id):
			return
	if message_type == "EARTH_VIEW":
		_observe_surface(peer_id,session_id,payload)
		return
	if message_type == "EARTH_HOUSE_RESYNC":
		if _earth_houses==null or not _peer_to_player.has(peer_id) or not _is_peer_compatible(peer_id,session_id):
			return
		var site := int(payload.get("site",-1))
		var i: int = site-_earth_houses.Row.FIRST
		if i<0 or i>=_earth_houses.towers.frames.size():
			return
		var key := str(_peer_to_player[peer_id])+"/"+str(site)
		var now := Time.get_ticks_msec()
		if now>=_tower_retry.get(key,0):
			_tower_retry[key] = now+900
			_send_house_frame(peer_id,_earth_houses.towers.frames[i].stream.snapshot())
		return
	if message_type == "EARTH_TELEPORT":
		_request_teleport(peer_id,session_id,payload)
		return
	if message_type == "EARTH_RESET":
		_request_reset(peer_id,session_id,payload)
		return
	if message_type == "EARTH_STRIKE":
		_earth_strike(peer_id, session_id, payload)
		return
	if message_type == "RESOURCE_COMMAND" or message_type == "RESOURCE_RESYNC_REQUEST":
		if not _is_peer_compatible(peer_id, session_id):
			_reject_pre_handshake_message(peer_id, payload)
			return
		if message_type == "RESOURCE_COMMAND":
			_handle_resource_command(peer_id, session_id, payload)
		else:
			_handle_resource_resync_request(peer_id, session_id, payload)
		return

	super._handle_message(peer_id, session_id, payload)


func _publish_join_replica_extensions(peer_id: String) -> void:
	# Admission may complete from the deferred queue, outside this dispatcher.
	# Keep resources on the same reliable RESYNC stream after a successful ACK.
	_send_resource_snapshot(peer_id, "PLAYER_JOINED")
	if earth_regions != null:
		earth_regions.items.fragments.join(earth_regions.items,peer_id)
		earth_regions.graph.dirty = true

	if _workshop!=null:
		_workshop.publish(self,peer_id,"",0,true)
	if _kart_server!=null:
		_kart_server.send(peer_id,true)
	if _earth_houses != null:
		_send(peer_id,"EARTH_PROBE",_earth_houses.probes.state())
		_send_objects(peer_id,_earth_houses.objects.snapshot())
		if _moon_objects != null:
			_send_objects(peer_id,{"moon_objects":_moon_objects.snapshot().objects})
		if _logging != null:
			if _logging.inventory_graph == null:
				_send(peer_id,"EARTH_SWING",{"wood":_logging.inventory(_peer_to_player.get(peer_id,""))})
			for change in _logging.snapshot():
				_send(peer_id,"EARTH_SWING",{"wood":change})
		_update_tower_interest(peer_id,true)
		for frame in _earth_houses.join_frames():
			_send_house_frame(peer_id, frame)
		for packet in _earth_soil.join_frames():
			_send_dig(peer_id, packet)
		for packet in _moon_soil.join_frames():
			_send_dig(peer_id,packet)
		if _moon_hill.h.revision > 0:
			for packet in _moon_hill.frames():
				_send_dig(peer_id,packet)
		if _hill.h.revision > 0:
			for packet in _hill.frames():
				_send_dig(peer_id,packet)


func _reject_construction_id_collision(peer_id: String, operation_id: String, kind: String) -> bool:
	if not _persistence_enabled or _service == null or not _service.has_method("is_construction_operation"):
		return false
	if not _service.is_construction_operation(operation_id):
		return false
	_reject_uncommitted_command(peer_id, operation_id, kind, "OPERATION_REPLAY_CONFLICT")
	return true


func _handle_item_command(peer_id: String, session_id: String, payload: Dictionary) -> void:
	if earth_regions != null:
		earth_regions.graph.submit(peer_id,session_id,payload)
		return
	_regional_execute(peer_id,session_id,payload)


func _regional_execute(peer_id: String,session_id: String,payload: Dictionary) -> void:
	if str(payload.get("command_type","")).strip_edges() == "container.strike" and (_earth_houses != null or earth_regions != null):
		_reject_uncommitted_command(peer_id,str(payload.get("operation_id","")),"ITEM_COMMAND","EARTH_CONTACT_REQUIRED")
		return
	if _peer_to_player.has(peer_id) and _peer_to_session.get(peer_id) == session_id:
		var id := String(payload.get("operation_id", "")).strip_edges()
		if _reject_construction_id_collision(peer_id, id, "ITEM_COMMAND"):
			return
		# Loose items share M4 identity. Mounts and station fixtures remain Earth-only.
		var kind := String(payload.get("command_type","")).strip_edges()
		if _moon_soil != null and kind in ["item.place","item.mount","item.detach","container.open"]:
			var row: Dictionary = _service.get_player(_peer_to_player[peer_id])
			if row.has("position") and MoonSite.contains(row.position.x):
				_reject_uncommitted_command(peer_id,id,"ITEM_COMMAND","MOON_WORLD_ITEM_UNAVAILABLE")
				return
		if _spatial_link != null and OS.get_environment("DWS_EARTH_DISTRICTS") == "1" and payload.get("command_type") == "item.district":
			_handle_district(peer_id, id, payload)
			return
	super._handle_item_command(peer_id, session_id, payload)


# Opt-in local warehouse operations. The server supplies identity and epoch.
# The spatial directory persists these receipts independently of M6.
func _handle_district(peer: String, operation: String, request: Dictionary) -> void:
	var actor: String = _peer_to_player[peer]
	var body = request.get("payload")
	var epoch := int(_player_ownership_epochs.get(actor, 0))
	if not _is_canonical_operation_id(operation) or not operation.begins_with("operation/district/") or not body is Dictionary:
		_send_result(peer, operation, "item.district", _failure("INVALID_DISTRICT_COMMAND"))
		return
	if epoch <= 0 or request.get("ownership_epoch") != epoch or not _service.product_mutation_allowed(actor):
		_send_result(peer, operation, "item.district", _failure("DISTRICT_SESSION"))
		return
	if not _gate_can_accept() or not _p1b_item_pending.is_empty() or not _outpost.pending.is_empty():
		_send_result(peer, operation, "item.district", _failure("P1A_WAIT_PRIOR_PERIODIC"))
		return
	var index = body.get("index", 0)
	if typeof(index) not in [TYPE_INT, TYPE_FLOAT] or index < 0 or index >= 10 or int(index) != index:
		_send_result(peer, operation, "item.district", _failure("INVALID_DISTRICT_COMMAND"))
		return
	var answer: Dictionary = _spatial_link.call_worker({"op": "district", "actor": actor, "operation": operation,
		"key": str(body.get("key", "")), "page": str(body.get("page", "")), "action": str(body.get("action", "")),
		"index": int(index)})
	if not answer.get("success", false):
		_send_result(peer, operation, "item.district", _failure(answer.get("reject", "DISTRICT_UNAVAILABLE")))
		return
	super._send_result(peer, operation, "item.district", _success(answer))


func _replay_construction(
	peer_id: String, session_id: String, logical_id: String, epoch: int,
	operation_id: String, command: Dictionary
) -> void:
	# The transport and current owner are authenticated before this call. M6
	# matched the entire old command plus actor. Never re-submit its stale session.
	var saved: Dictionary = _recovery_authority.construction_checkpoint()
	for row in saved.get("gateway", {}).get("terminal_commands", []):
		if row.command_id != command.command_id or row.command_checksum != command.checksum:
			continue
		var result: Dictionary = row.result.duplicate(true)
		result["replay"] = true
		var receipt := _success({"result": result, "replay": true,
			"snapshot_packet": _construction_bridge.get_snapshot_packet()})
		if _gate_preflight_success_result(operation_id, peer_id, session_id, logical_id, epoch, receipt):
			if _send_result(peer_id, operation_id, "CONSTRUCTION_COMMAND", receipt):
				_mark_operation_delivered(operation_id)
			_v0_p4_replay_publications_suppressed += 1
		return
	_enter_persistence_failure("M6_CONSTRUCTION_REPLAY_MISMATCH")


func _construction_durability_allowed() -> bool:
	return not _persistence_enabled or (
		not _durable_construction.is_empty() and _recovery_authority != null
		and _recovery_coordinator != null and _durable_ack_gate != null
	)


func _commit_construction(
	peer_id: String, session_id: String, logical_id: String, epoch: int,
	operation_id: String, command: Dictionary, submitted: Dictionary
) -> bool:
	var captured := V0P4EarthOutpostAuthority.capture_checkpoint(_durable_construction)
	if not captured.get("success", false):
		_enter_persistence_failure(String(captured.get("error_code", "M6_CONSTRUCTION_CAPTURE_FAILED")))
		return false
	_recovery_authority.stage_construction(captured.state)
	_service.record_construction(operation_id, logical_id, command)
	return _persist_command_result(
		operation_id, "CONSTRUCTION_COMMAND", logical_id, submitted, peer_id, session_id, epoch
	)


func _handle_construction_command(peer_id: String, session_id: String, payload: Dictionary) -> void:
	var operation_id := String(payload.get("operation_id", "")).strip_edges()
	if not _peer_to_player.has(peer_id) or String(_peer_to_session.get(peer_id, "")) != session_id:
		_send_result(peer_id, operation_id, "CONSTRUCTION_COMMAND", _failure("STALE_TRANSPORT_SESSION"))
		return
	if _construction_bridge == null:
		_send_result(peer_id, operation_id, "CONSTRUCTION_COMMAND", _failure("M3_CONSTRUCTION_NOT_ENABLED"))
		return
	var command_value = payload.get("command", {})
	if not command_value is Dictionary:
		_send_result(peer_id, operation_id, "CONSTRUCTION_COMMAND", _failure("CONSTRUCTION_COMMAND_REQUIRED"))
		return
	if not _gate_can_accept():
		_reject_uncommitted_command(peer_id, operation_id, "CONSTRUCTION_COMMAND",
			_gate_reject_code())
		return
	if not _construction_durability_allowed():
		_reject_uncommitted_command(peer_id, operation_id, "CONSTRUCTION_COMMAND",
			"M3_CONSTRUCTION_DURABILITY_CONTRACT_REQUIRED")
		return
	var logical_id := String(_peer_to_player.get(peer_id, ""))
	if (
		_service != null
		and _service.has_method("product_mutation_allowed")
		and not bool(_service.product_mutation_allowed(logical_id))
	):
		_send_result(
			peer_id,
			operation_id,
			"CONSTRUCTION_COMMAND",
			_failure("USER1_SEAM_GAMEPLAY_MUTATION_FROZEN")
		)
		_rejections += 1
		return
	var epoch := _stored_ownership_epoch(logical_id, 0)
	if _persistence_enabled:
		if not _is_canonical_operation_id(operation_id) or epoch <= 0:
			_reject_uncommitted_command(peer_id, operation_id, "CONSTRUCTION_COMMAND", "INVALID_CONSTRUCTION_IDENTITY")
			return
		var previous: Dictionary = _service.construction_replay(operation_id, logical_id, command_value)
		if not previous.is_empty() and not previous.get("success", false):
			_send_result(peer_id, operation_id, "CONSTRUCTION_COMMAND", previous)
			return
		if not previous.is_empty():
			_replay_construction(peer_id, session_id, logical_id, epoch, operation_id, command_value)
			return
	if earth_regions!=null and not earth_regions.graph.capture_external(logical_id,operation_id):
		_reject_uncommitted_command(peer_id,operation_id,"CONSTRUCTION_COMMAND","REGION_STATION_BUSY")
		return
	var stage_context := _stall_context(peer_id, operation_id, "CONSTRUCTION_COMMAND")
	var before_probe := _stall_enter("CONSTRUCTION:BEFORE_ITEM_SNAPSHOT", stage_context)
	var before_item_snapshot: Dictionary = _service.create_canonical_item_graph_snapshot()
	_stall_exit(before_probe)
	var submit_probe := _stall_enter("CONSTRUCTION:GATEWAY_SUBMIT", stage_context)
	var submitted: Dictionary
	if _outpost != null:
		submitted = _outpost.submit({"kind": "build", "actor": logical_id,
			"operation": operation_id, "payload": command_value})
	else:
		submitted = _construction_bridge.submit_player_command(logical_id, Dictionary(command_value))
	_stall_exit(submit_probe)
	if not bool(submitted.get("success", false)):
		_send_result(peer_id, operation_id, "CONSTRUCTION_COMMAND", submitted)
		_rejections += 1
		return

	var gateway_result: Dictionary = Dictionary(submitted.get("details", {}).get("result", {}))
	var replay := bool(gateway_result.get("replay", false))
	if replay and _persistence_enabled:
		# A terminal command under another outer operation id is not a receipt.
		_reject_uncommitted_command(peer_id, operation_id, "CONSTRUCTION_COMMAND", "OPERATION_REPLAY_CONFLICT")
		return
	if replay:
		_send_result(peer_id, operation_id, "CONSTRUCTION_COMMAND", submitted)
		_v0_p4_replay_publications_suppressed += 1
		_write_report("READY", false)
		return

	if _persistence_enabled and not _commit_construction(
		peer_id, session_id, logical_id, epoch, operation_id, command_value, submitted
	):
		_send_result(peer_id, operation_id, "CONSTRUCTION_COMMAND", _failure("M6_DURABLE_COMMIT_FAILED"))
		return
	if not _gate_preflight_success_result(operation_id, peer_id, session_id, logical_id, epoch, submitted):
		return

	# The cross-domain commit has succeeded at this point. From here onward all
	# failures are replication failures and must recover with authoritative
	# snapshots; they must never turn the committed build into a rejection.
	var after_probe := _stall_enter("CONSTRUCTION:AFTER_ITEM_SNAPSHOT", stage_context)
	var after_item_snapshot: Dictionary = _service.create_canonical_item_graph_snapshot()
	_stall_exit(after_probe)
	var item_delta: Dictionary = {}
	var item_snapshot_fallback_required := false
	var delta_probe := _stall_enter("CONSTRUCTION:ITEM_DELTA_BUILD", stage_context)
	var item_delta_result: Dictionary = CanonicalItemGraphDelta.create(
		before_item_snapshot,
		after_item_snapshot
	)
	_stall_exit(delta_probe)
	if not bool(item_delta_result.get("success", false)):
		item_snapshot_fallback_required = true
		_item_graph_delta_build_failures += 1
		_v0_p4_item_snapshot_fallbacks += 1
		_last_error_code = "V0_P4_CONSTRUCTION_ITEM_DELTA_BUILD_FAILED"
	else:
		item_delta = Dictionary(item_delta_result.get("details", {}).get("delta", {})).duplicate(true)

	var submitted_details: Dictionary = Dictionary(submitted.get("details", {}))
	var event_packet: Dictionary = Dictionary(submitted_details.get("event_packet", {})).duplicate(true)
	var construction_snapshot: Dictionary = Dictionary(submitted_details.get("snapshot_packet", {})).duplicate(true)
	var construction_snapshot_fallback_required := bool(
		submitted_details.get("event_fallback_required", false)
	) or event_packet.is_empty()
	if construction_snapshot_fallback_required:
		_v0_p4_construction_snapshot_fallbacks += 1
		_last_error_code = "V0_P4_CONSTRUCTION_EVENT_BUILD_FAILED"

	var send_probe := _stall_enter("CONSTRUCTION:RESULT_SEND", stage_context)
	var result_sent := _send_result(
		peer_id,
		operation_id,
		"CONSTRUCTION_COMMAND",
		submitted,
		{} if item_snapshot_fallback_required else item_delta
	)
	_stall_exit(send_probe)
	_gate_after_result_enqueue(operation_id, peer_id, session_id, logical_id, epoch, submitted, result_sent)
	var replication_probe := _stall_enter("CONSTRUCTION:REPLICATION", stage_context)
	if item_snapshot_fallback_required:
		_broadcast_item_snapshot("V0_P4_CONSTRUCTION_ITEM_DELTA_FALLBACK")
	else:
		_broadcast_item_delta(item_delta, peer_id, "construction.build")

	if construction_snapshot_fallback_required:
		if construction_snapshot.is_empty() and _construction_bridge.has_method("get_snapshot_packet"):
			construction_snapshot = _construction_bridge.get_snapshot_packet()
		_broadcast_v0_p4_construction_snapshot(
			construction_snapshot,
			"V0_P4_CONSTRUCTION_EVENT_FALLBACK"
		)
	else:
		_broadcast_v0_p4_construction_event(event_packet)

	_v0_p4_publication_batches += 1
	_capture_two_connected_checksum()
	_stall_exit(replication_probe)
	if result_sent:
		_mark_operation_delivered(operation_id)
	_write_report("READY", false)


func _broadcast_v0_p4_construction_event(event_packet: Dictionary) -> void:
	if event_packet.is_empty():
		return
	for peer_id_value in _peer_to_player.keys():
		if _send_on_channel(
			String(peer_id_value),
			"CONSTRUCTION_EVENT",
			event_packet,
			RealtimeChannelPolicy.RESYNC,
			"RELIABLE_ORDERED"
		):
			_broadcasts += 1
			_construction_events_published += 1


func _broadcast_v0_p4_construction_snapshot(snapshot_packet: Dictionary, reason: String) -> void:
	if snapshot_packet.is_empty():
		_last_error_code = "V0_P4_CONSTRUCTION_SNAPSHOT_FALLBACK_MISSING"
		return
	var payload := snapshot_packet.duplicate(true)
	payload["reason"] = reason
	for peer_id_value in _peer_to_player.keys():
		if _send_on_channel(
			String(peer_id_value),
			"CONSTRUCTION_SNAPSHOT",
			payload,
			RealtimeChannelPolicy.RESYNC,
			"RELIABLE_ORDERED"
		):
			_broadcasts += 1
			_construction_snapshots_published += 1


func _handle_resource_command(peer_id: String, session_id: String, payload: Dictionary) -> void:
	_resource_commands += 1
	var operation_id := String(payload.get("operation_id", "")).strip_edges()
	if not _peer_to_player.has(peer_id) or String(_peer_to_session.get(peer_id, "")) != session_id:
		_send_result(peer_id, operation_id, "resource.mine", _failure("STALE_TRANSPORT_SESSION"))
		_resource_rejections += 1
		return
	if not _is_canonical_operation_id(operation_id):
		_reject_uncommitted_command(
			peer_id,
			operation_id,
			"resource.mine",
			"OPERATION_ID_REQUIRED" if operation_id.is_empty() else "INVALID_OPERATION_ID"
		)
		_resource_rejections += 1
		return
	var command_payload_value = payload.get("payload", {})
	if not command_payload_value is Dictionary:
		_reject_uncommitted_command(
			peer_id,
			operation_id,
			"resource.mine",
			"INVALID_RESOURCE_COMMAND"
		)
		_resource_rejections += 1
		return
	if _reject_construction_id_collision(peer_id, operation_id, "resource.mine"):
		return
	if _service == null or not _service.has_method("handle_resource_mine"):
		_send_result(peer_id, operation_id, "resource.mine", _failure("RESOURCE_MINING_NOT_READY"))
		_resource_rejections += 1
		return
	# V0-P3 mining is also a canonical mutation. Never let it race an
	# unresolved ITEM generation or steal that worker's completion.
	if not _gate_can_accept():
		_reject_uncommitted_command(peer_id, operation_id, "resource.mine",
			_gate_reject_code())
		_resource_rejections += 1
		return

	var logical_id := String(_peer_to_player.get(peer_id, ""))
	if earth_regions!=null and not earth_regions.graph.capture_external(logical_id,operation_id):
		_reject_uncommitted_command(peer_id,operation_id,"resource.mine","REGION_STATION_BUSY")
		return
	var stage_context := _stall_context(peer_id, operation_id, "resource.mine")
	var before_probe := _stall_enter("RESOURCE:BEFORE_SNAPSHOTS", stage_context)
	var before_item_snapshot: Dictionary = _service.create_canonical_item_graph_snapshot()
	var before_resource_snapshot: Dictionary = _service.create_resource_mining_snapshot()
	_stall_exit(before_probe)
	var execute_probe := _stall_enter("RESOURCE:EXECUTE", stage_context)
	var result: Dictionary = _service.handle_resource_mine(
		logical_id,
		session_id,
		int(payload.get("ownership_epoch", 0)),
		operation_id,
		Dictionary(command_payload_value)
	)
	_stall_exit(execute_probe)
	var persist_probe := _stall_enter("RESOURCE:PERSIST_RESULT", stage_context)
	var resource_epoch := int(payload.get("ownership_epoch", 0))
	var persisted_result := _persist_command_result(
		operation_id, "resource.mine", logical_id, result,
		peer_id, session_id, resource_epoch
	)
	_stall_exit(persist_probe)
	if not persisted_result:
		_send_result(peer_id, operation_id, "resource.mine", _failure("M6_DURABLE_COMMIT_FAILED"))
		return

	var item_delta: Dictionary = {}
	var item_fallback_required := false
	var resource_delta: Dictionary = {}
	var resource_fallback_required := false
	if bool(result.get("success", false)) and not _is_replay_result(result):
		var after_probe := _stall_enter("RESOURCE:AFTER_SNAPSHOTS", stage_context)
		var after_item_snapshot: Dictionary = _service.create_canonical_item_graph_snapshot()
		var item_delta_result: Dictionary = CanonicalItemGraphDelta.create(
			before_item_snapshot,
			after_item_snapshot
		)
		if not bool(item_delta_result.get("success", false)):
			item_fallback_required = true
			_item_graph_delta_build_failures += 1
			_last_error_code = "ITEM_GRAPH_DELTA_BUILD_FAILED"
		else:
			item_delta = Dictionary(item_delta_result.get("details", {}).get("delta", {})).duplicate(true)

		var after_resource_snapshot: Dictionary = _service.create_resource_mining_snapshot()
		_stall_exit(after_probe)
		var delta_probe := _stall_enter("RESOURCE:DELTA_BUILD", stage_context)
		var resource_delta_result: Dictionary = ResourceMiningDelta.create(
			before_resource_snapshot,
			after_resource_snapshot
		)
		_stall_exit(delta_probe)
		if not bool(resource_delta_result.get("success", false)):
			resource_fallback_required = true
			_resource_delta_build_failures += 1
			_last_error_code = "RESOURCE_DELTA_BUILD_FAILED"
		else:
			resource_delta = Dictionary(
				resource_delta_result.get("details", {}).get("delta", {})
			).duplicate(true)

	if not _gate_preflight_success_result(operation_id, peer_id, session_id, logical_id, resource_epoch, result):
		return
	var send_probe := _stall_enter("RESOURCE:RESULT_SEND", stage_context)
	var result_sent := _send_result(peer_id, operation_id, "resource.mine", result, item_delta)
	_gate_after_result_enqueue(operation_id, peer_id, session_id, logical_id, resource_epoch, result, result_sent)
	_stall_exit(send_probe)
	if _fatal_persistence_failure:
		return
	if bool(result.get("success", false)):
		if not _is_replay_result(result):
			var replication_probe := _stall_enter("RESOURCE:REPLICATION", stage_context)
			if item_fallback_required:
				_broadcast_item_snapshot("RESOURCE_MINE_ITEM_DELTA_FALLBACK")
			else:
				_broadcast_item_delta(item_delta, peer_id, "resource.mine")
			if resource_fallback_required:
				_broadcast_resource_snapshot("RESOURCE_DELTA_BUILD_FALLBACK")
			else:
				_broadcast_resource_delta(resource_delta)
			_broadcast_snapshot("RESOURCE_MINED", RealtimeChannelPolicy.RESYNC, "RELIABLE_ORDERED")
			_capture_two_connected_checksum()
			_stall_exit(replication_probe)
	else:
		_rejections += 1
		_resource_rejections += 1
	if result_sent:
		_mark_operation_delivered(operation_id)
	_write_report("READY", false)


func _handle_resource_resync_request(
	peer_id: String,
	session_id: String,
	_payload: Dictionary
) -> void:
	if not _peer_to_player.has(peer_id) or String(_peer_to_session.get(peer_id, "")) != session_id:
		return
	_resource_resync_requests += 1
	if not _p1b_item_pending.is_empty():
		if (
			_p1b_resource_resync_waiters.has(peer_id)
			or _p1b_resource_resync_waiters.size() < P1B_MAX_RESOURCE_RESYNC_WAITERS
		):
			_p1b_resource_resync_waiters[peer_id] = session_id
		else:
			_last_error_code = "P1B_RESOURCE_RESYNC_QUEUE_FULL"
		return
	_send_resource_snapshot(peer_id, "EXPLICIT_RESYNC")


func _send_resource_snapshot(peer_id: String, reason: String) -> bool:
	if not _p1b_item_pending.is_empty():
		return false
	if _service == null or not _service.has_method("create_resource_mining_snapshot"):
		return false
	var snapshot: Dictionary = _service.create_resource_mining_snapshot()
	if snapshot.is_empty():
		return false
	var sent := _send_on_channel(
		peer_id,
		"RESOURCE_SNAPSHOT",
		{"reason": reason, "snapshot": snapshot},
		RealtimeChannelPolicy.RESYNC,
		"RELIABLE_ORDERED"
	)
	if sent:
		_resource_snapshots_published += 1
	return sent


# Drop session-scoped read-only resync waiters on an explicit shutdown.
# Canonical replay/outbox is separate and remains durable.
func stop() -> Dictionary:
	if is_instance_valid(_workshop):
		_workshop.free()
		_workshop = null
	_p1b_resource_resync_waiters.clear()
	# Drain the M6 writer before closing the worker's commit channel.
	var stopped := super.stop()
	if earth_regions != null:
		earth_regions.close()
		earth_regions = null
	if _spatial_link != null:
		_spatial_link.close()
		_spatial_link = null
		_outpost = null
	return stopped


func _p1b_flush_resource_resync_waiters() -> void:
	if not _p1b_item_pending.is_empty() or _p1b_resource_resync_waiters.is_empty():
		return
	var queued: Dictionary = _p1b_resource_resync_waiters.duplicate(true)
	_p1b_resource_resync_waiters.clear()
	for peer_value in queued.keys():
		var peer_id := String(peer_value)
		if String(_peer_to_session.get(peer_id, "")) != String(queued[peer_id]):
			continue
		_send_resource_snapshot(peer_id, "P1B_AFTER_ITEM_COMMIT")


func _broadcast_resource_snapshot(reason: String) -> void:
	for peer_id_value in _peer_to_player.keys():
		if _send_resource_snapshot(String(peer_id_value), reason):
			_broadcasts += 1


func _broadcast_resource_delta(delta: Dictionary) -> void:
	if delta.is_empty():
		return
	for peer_id_value in _peer_to_player.keys():
		if _send_on_channel(
			String(peer_id_value),
			"RESOURCE_DELTA",
			{"delta": delta},
			RealtimeChannelPolicy.ITEM,
			"RELIABLE_ORDERED"
		):
			_broadcasts += 1
			_resource_deltas_published += 1


func get_report() -> Dictionary:
	var report: Dictionary = super.get_report()
	report["v0_p3_resource_mining"] = {
		"resource_commands": _resource_commands,
		"resource_rejections": _resource_rejections,
		"resource_deltas_published": _resource_deltas_published,
		"resource_snapshots_published": _resource_snapshots_published,
		"resource_delta_build_failures": _resource_delta_build_failures,
		"resource_resync_requests": _resource_resync_requests,
		"snapshot": (
			_service.create_resource_mining_snapshot()
			if _service != null and _service.has_method("create_resource_mining_snapshot")
			else {}
		),
	}
	report["v0_p4_live_composition"] = _v0_p4_composition_report.duplicate(true)
	report["v0_p4_post_commit_publication"] = {
		"publication_batches": _v0_p4_publication_batches,
		"item_snapshot_fallbacks": _v0_p4_item_snapshot_fallbacks,
		"construction_snapshot_fallbacks": _v0_p4_construction_snapshot_fallbacks,
		"replay_publications_suppressed": _v0_p4_replay_publications_suppressed,
	}
	report["live2_r3_diagnostics"] = _live2_diagnostics.get_report()
	return report

func _persist_command_result(
	operation_id: String, command_type: String, logical_player_id: String,
	result: Dictionary, peer_id: String = "", session_id: String = "", ownership_epoch: int = 0
) -> bool:
	if not super._persist_command_result(operation_id, command_type, logical_player_id,
		result, peer_id, session_id, ownership_epoch):
		return false
	if _outpost!=null and not _outpost.confirm(operation_id):
		return false
	if earth_regions!=null and result.get("success",false) and not _is_replay_result(result):
		return earth_regions.graph.committed(operation_id)
	return true


func _on_item_durable_commit(operation: String) -> bool:
	if earth_regions!=null and not earth_regions.graph.committed(operation):
		return false
	return _outpost == null or _outpost.confirm(operation)
