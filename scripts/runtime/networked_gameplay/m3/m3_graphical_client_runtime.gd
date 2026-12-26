extends "res://scripts/runtime/networked_gameplay/m3/m3_graphical_client_runtime_p2.gd"

signal resource_mining_updated(snapshot: Dictionary)
signal product_seam_updated(state: Dictionary)
signal earth_house_frame(packet: Dictionary)
signal fragment_frame(packet: Dictionary)
signal loose_frame(role: String, packet: Dictionary)
signal load_result(packet: Dictionary)
var loose_stats := {}
var _loose_pending := {}
var _loose_sequences := {}
var loose_generation := 0


var _a_items := {}


func _item_view(rows: Dictionary, from_a: bool) -> void:
	if earth_soil == null:
		return
	if from_a:
		_a_items = rows
		rows = earth_soil.item_status.duplicate()
	for id in _a_items:
		if not rows.has(id):
			# Local releases on A must render before the B echo. An old pose
			# cannot resurrect something already picked up or destroyed.
			if not _item_graph_snapshot.get("items",[]).any(func(row):
					return row.item_id==id and row.location.kind=="WORLD"):
				continue
		if _a_items[id].lease >= rows.get(id,{}).get("lease",0):
			rows[id] = _a_items[id]
	earth_soil.receive_objects(rows)


func request_load(mode: String,pitch := 0.0) -> bool:
	if outside == null or not _joined:
		return false
	var client = outside if exterior else self
	_earth_strike_serial += 1
	var angle := clampi(roundi(pitch*1000.),-1550,1550) if mode=="throw" else 0
	var proof := Reset.proof(get_local_player_id(),client._transport_session_id,_earth_strike_serial,mode,true,angle)
	if proof.is_empty():
		return false
	return client._send_on_channel("EARTH_LOAD",{"scope":mode,"serial":_earth_strike_serial,"proof":proof,"pitch_mrad":angle},
		RealtimeChannelPolicy.CONTROL,"RELIABLE_ORDERED",false)


func _loose_frame(role: String, packet: Dictionary) -> void:
	const Blocks = preload("res://scripts/world/earth/earth_loose_bodies.gd")
	var batch := int(packet.get("batch",0))
	var pages := int(packet.pages)
	var index := int(packet.page)
	var size := int(packet.get("size",packet.count))
	if batch < -1 or batch>=Blocks.MAX_BATCHES or size<0 or size>Blocks.COUNT or (batch<0 and size!=0):
		return
	if pages!=maxi(1,ceili(float(size)/Blocks.PER_PAGE)) or index<0 or index>=pages:
		return
	var entries := mini(Blocks.PER_PAGE,size-index*Blocks.PER_PAGE)
	if packet.poses.length()!=entries*24 or packet.generation<loose_generation:
		return
	if packet.generation>loose_generation:
		loose_generation = packet.generation
		loose_stats.clear()
		_loose_pending.clear()
		_loose_sequences.clear()
	# A busy batch cannot invalidate the pages of another one.
	var key := role+str(batch)
	if packet.seq<=_loose_sequences.get(key,0):
		return
	if not _loose_pending.has(key) or packet.seq>_loose_pending[key].seq:
		_loose_pending[key] = {"seq":packet.seq,"size":size,"seen":{}}
	var current: Dictionary = _loose_pending[key]
	if current.seq!=packet.seq or current.size!=size or current.seen.has(index):
		return
	current.seen[index] = true
	var complete: bool = current.seen.size()==pages
	if complete:
		_loose_pending.erase(key)
		_loose_sequences[key] = packet.seq
	if packet.seq>=loose_stats.get(role,{}).get("seq",0):
		var stats := packet.duplicate()
		stats.erase("poses")
		loose_stats[role] = stats
	# Each page carries absolute poses with stable IDs and ownership epochs.
	# Absence only means retirement once the whole batch has arrived.
	packet = packet.duplicate()
	packet["entries"] = entries
	packet["complete"] = complete
	loose_frame.emit(role,packet)


signal earth_swing(event: Dictionary)
signal earth_probe_event(event: Dictionary)
signal vehicle_packet(packet: Dictionary)
signal workshop_changed
var workshop_frame := {}
var _workshop_stream := preload("res://scripts/construction/workshop/snapshot_stream.gd").new()


func workshop_edit(args: Array, revision: int) -> bool:
	if not _joined or workshop_frame.is_empty():
		return false
	return _send_on_channel("WORKSHOP_EDIT",{"args":args,"rev":revision},
		RealtimeChannelPolicy.CONTROL,"RELIABLE_ORDERED",false)

signal regional_replica_updated(snapshot: Dictionary)


# A second ordinary NX6 client has its own ENet connection, replica, input
# history, prediction clock and reconciliation. No reconnect on crossing.
class Outside extends "res://scripts/runtime/networked_gameplay/m3/m3_graphical_client_runtime_p2.gd":
	var main
	var meter := {}
	var sampled := 0
	var stream := EarthMeter.Stream.new()

	func link_stats(now: int) -> Dictionary:
		return stream.read(now,_boundary,SERVER_PEER_ID)

	func _reset_extended_reconnect_replica_state() -> void:
		meter.clear()
		stream = EarthMeter.Stream.new()
		_movement_monitor = EarthMeter.Movement.new()
		super._reset_extended_reconnect_replica_state()

	func _handle_message(payload: Dictionary) -> void:
		stream.record(payload.get("type",""),Time.get_ticks_msec())
		match payload.get("type",""):
			"EARTH_DIG","EARTH_DIG_MISS":
				main._handle_message(payload)
			"EARTH_GRAPH":
				main._region_graph(payload)
			"COMMAND_RESULT":
				if main._async_pending_operations.has(payload.operation_id) or main._awaited_command_ids.has(payload.operation_id):
					main._handle_message(payload)
				else:
					super._handle_message(payload)
			"EARTH_FRAGMENTS":
				main.fragment_frame.emit(payload)
			"EARTH_A_ITEMS":
				main._item_view(payload.objects,true)
			"EARTH_LOAD_RESULT":
				main.load_result.emit(payload)
			"EARTH_LOOSE":
				main._loose_frame("A",payload)
			"EARTH_OWNER":
				if _joined:
					main._accept_owner(payload, "A")
			"EARTH_PERF":
				sampled = Time.get_ticks_msec()
				meter = {"input_queue":payload.get("input_queue",{}),"fps":int(payload.fps),"peak_ms":int(payload.peak_ms),"steps_hz":int(payload.get("steps_hz",-1)),
					"items":payload.get("items",{}),"active_bodies":int(payload.get("active_bodies",-1))}
			"KART_FRAME","KART_BASE","KART_NOTE":
				if _joined and main.exterior:
					main._vehicle(payload)
			"PRODUCT_SEAM_STATE","RESOURCE_SNAPSHOT":
				pass
			_:
				super._handle_message(payload)


var outside: Outside
var m4_clock := {"A":0,"B":0}
var exterior := false
var owner_epoch := 0
var _presentation_epoch := 0
var _presentation_source := 0
var _presentation_offset := 0
var pair_token := ""
var bound_sessions := {}


func _process(delta: float) -> void:
	super._process(delta)
	if outside == null:
		return
	for link in [self, outside]:
		if link._joined and link._transport_session_id != bound_sessions.get(link):
			if link._send_on_channel("EARTH_PAIR", {"token":pair_token}, RealtimeChannelPolicy.CONTROL,"RELIABLE_ORDERED",false):
				bound_sessions[link] = link._transport_session_id


func _accept_owner(packet: Dictionary, source: String) -> void:
	if outside == null or packet.region != source or packet.epoch <= owner_epoch:
		return
	owner_epoch = int(packet.epoch)
	exterior = source == "A"
	var active = outside if exterior else self
	active._movement_monitor = EarthMeter.Movement.new()
	active._adopt_authoritative_input_sequence(int(packet.input))
	active._input_history.clear()
	active._pending_input_batch_dirty = false
	active._prediction_last_network_intent.clear()
	var seed: Dictionary = active.get_snapshot().duplicate(true)
	for row in seed.get("players", []):
		if row.logical_player_id == _logical_player_id:
			row.position = packet.pose
			row.last_input_sequence = packet.input
	active._initialize_prediction_from_snapshot(seed)
	print("[regions] client ", _logical_player_id, " on ", source, " epoch=", owner_epoch)


func _send_on_channel(kind: String,data: Dictionary,channel: String,delivery: String,track: bool) -> bool:
	if kind=="ITEM_COMMAND" and outside!=null:
		data = data.duplicate()
		data["m3_epoch"] = owner_epoch
		if exterior:
			data["ownership_epoch"] = outside._ownership_epoch
			return outside._send_on_channel(kind,data,channel,delivery,false)
	return super._send_on_channel(kind,data,channel,delivery,track)


func _poll_blocking_once() -> void:
	if exterior and outside!=null:
		outside._poll_blocking_once()
	super._poll_blocking_once()


func _region_graph(packet: Dictionary) -> void:
	if not _joined or outside==null:
		return
	for region in ["A","B"]:
		if packet.clock[region]<m4_clock[region]:
			return
	if packet.clock==m4_clock and not _item_graph_snapshot.is_empty():
		return
	m4_clock = packet.clock
	_accept_item_snapshot(packet.snapshot)


func _vehicle(payload: Dictionary) -> void:
	if outside != null:
		payload["m3_epoch"] = owner_epoch
	vehicle_packet.emit(payload)


func _region_view(snapshot: Dictionary, from_outside: bool) -> void:
	if from_outside != exterior:
		return
	# The two ENet sessions have independent tick origins. Reset only the
	# presentation timeline when a confirmed handoff changes the source.
	# Never mutate the canonical snapshot, player identity or wire epoch.
	var epoch := int(snapshot.get("authority_epoch",0))
	if epoch <= 0:
		return
	if owner_epoch != _presentation_source:
		_presentation_source = owner_epoch
		_presentation_offset = maxi(0,_presentation_epoch+1-epoch)
	var view := snapshot.duplicate()
	view.authority_epoch = epoch+_presentation_offset
	_presentation_epoch = maxi(_presentation_epoch,view.authority_epoch)
	regional_replica_updated.emit(view)


func _outside_pose(actor: String, pose: Dictionary) -> void:
	if exterior:
		avatar_pose_received.emit(actor,pose)


func send_avatar_pose(pose: Dictionary) -> bool:
	if outside != null and outside.is_ready():
		outside.send_avatar_pose(pose)
	return super.send_avatar_pose(pose)


func _reconcile_prediction_from_snapshot(snapshot: Dictionary) -> void:
	# While A owns the player, B still replicates its last transfer pose.
	# Do not publish it on the shared prediction signal. _accept_owner
	# reseeds B from the handoff before it resumes local prediction.
	if not exterior:
		super._reconcile_prediction_from_snapshot(snapshot)


func _outside_prediction(predicted: Dictionary, shown: Dictionary, report: Dictionary) -> void:
	if exterior:
		prediction_updated.emit(predicted,shown,report)


func advance_local_prediction(intent: Dictionary, frame_delta_seconds: float) -> Dictionary:
	if exterior:
		return outside.advance_local_prediction(intent,frame_delta_seconds)
	return super.advance_local_prediction(intent,frame_delta_seconds)


func submit_movement_intent_nonblocking(intent: Dictionary, client_tick: int = 0) -> Dictionary:
	if exterior:
		return outside.submit_movement_intent_nonblocking(intent,client_tick)
	return super.submit_movement_intent_nonblocking(intent,client_tick)


func get_prediction_presentation_player(frame_delta_seconds: float = 0.0) -> Dictionary:
	if exterior:
		return outside.get_prediction_presentation_player(frame_delta_seconds)
	return super.get_prediction_presentation_player(frame_delta_seconds)


func get_predicted_local_player() -> Dictionary:
	if exterior:
		return outside.get_predicted_local_player()
	return super.get_predicted_local_player()


func get_player(logical_player_id: String) -> Dictionary:
	var row := super.get_player(logical_player_id)
	if exterior and logical_player_id == _logical_player_id and not row.is_empty():
		# Keep the original gameplay identity and M4 transport binding.
		var active := outside.get_player(logical_player_id)
		if not active.is_empty():
			for field in ["position","velocity","orientation_yaw","last_input_sequence"]:
				row[field] = active[field]
	return row


func stop() -> Dictionary:
	if outside != null and outside._configured:
		outside.stop()
	return super.stop()


func send_vehicle(kind: String,data: Dictionary) -> bool:
	if not _joined or OS.get_environment("DWS_EARTH_KART")!="1":
		return false
	if exterior:
		if kind=="KART_DRIVE":
			return outside._send_on_channel(kind,data,RealtimeChannelPolicy.INPUT,"UNRELIABLE_SEQUENCED",false)
		return outside._send_on_channel(kind,data,RealtimeChannelPolicy.CONTROL,"RELIABLE_ORDERED",false)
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
var _world_stream := EarthMeter.Stream.new()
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


const SkyClock = preload("res://scripts/world/earth/earth_sky_clock.gd")
var sky_clock_state := {}


func request_sky_edit(op: String, value: int) -> bool:
	if not _joined or earth_soil == null:
		return false
	_earth_strike_serial += 1
	var signature := SkyClock.proof(get_local_player_id(), _transport_session_id, _earth_strike_serial, op, value)
	if signature.is_empty():
		return false
	return _send_on_channel("EARTH_SKY_EDIT", {"op":op, "value":value, "serial":_earth_strike_serial, "proof":signature},
		RealtimeChannelPolicy.CONTROL, "RELIABLE_ORDERED", false)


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
	var destination = outside if exterior and outside!=null and tool=="shovel" else self
	return destination._send_on_channel("EARTH_STRIKE", {"pitch":pitch, "serial":_earth_strike_serial, "tool":tool,"sight":sight,"m3_epoch":owner_epoch},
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
	workshop_frame.clear()
	_workshop_stream.clear()
	probe_mode = -1
	probe_result.clear()
	last_reset.clear()
	sky_clock_state = {}
	last_teleport.clear()
	_teleport_serial = 0
	earth_frames.clear()
	pending_timber.clear()
	m4_clock = {"A":0,"B":0}
	_a_items.clear()
	_loose_pending.clear()
	loose_generation = 0
	_loose_sequences.clear()
	loose_stats.clear()
	_earth_sample.clear()
	_world_stream = EarthMeter.Stream.new()
	if OS.has_environment("DWS_M3_PAIR_CLIENT"):
		_movement_monitor = EarthMeter.Movement.new()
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
		earth_soil = preload("res://scripts/world/earth/earth_regional_terrain.gd").new() if OS.has_environment("DWS_M3_PAIR_CLIENT") else preload("res://scripts/world/earth/earth_excavation.gd").new()
		hill.setup(earth_soil)
		moon_soil = preload("res://scripts/world/moon_range/terrain.gd").new()
		MoonSite.configure(moon_hill,moon_soil)
		moon_soil.rigid_items = true
	_resource_mining_snapshot.clear()
	_resource_snapshot_updates = 0
	_resource_delta_updates = 0
	_resource_rejections = 0
	_resource_resync_pending = false
	_resource_resync_requests_sent = 0
	_product_seam_state.clear()
	_product_seam_updates = 0
	_product_seam_rejections = 0
	var started := super.setup(config)
	var port := int(OS.get_environment("DWS_M3_PAIR_CLIENT"))
	if started.success and port > 0 and earth_mvp:
		_movement_monitor = EarthMeter.Movement.new()
		pair_token = Crypto.new().generate_random_bytes(16).hex_encode()
		outside = Outside.new()
		outside.main = self
		outside._movement_monitor = EarthMeter.Movement.new()
		outside.prediction_updated.connect(_outside_prediction)
		replica_updated.connect(_region_view.bind(false))
		outside.replica_updated.connect(_region_view.bind(true))
		outside.avatar_pose_received.connect(_outside_pose)
		outside._prediction_lead_limit_ticks = 8
		add_child(outside)
		var params := config.duplicate(true)
		params.port = port
		params.result_file = ""
		params.debug_logging = false
		var joined := outside.setup(params)
		if not joined.success:
			return joined
	return started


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
	var now := Time.get_ticks_msec()
	var sample := _earth_sample.duplicate() if _joined and now-_sample_ms < EarthMeter.STALE_MS else {}
	if outside != null:
		sample["links"] = {"A":outside.link_stats(now),"B":_world_stream.read(now,_boundary,SERVER_PEER_ID)}
		sample["loose"] = loose_stats
		sample["pending_batches"] = _loose_pending.size()
		sample["m4"] = m4_clock
		sample["region"] = "A" if exterior else "B"
		sample["epoch"] = owner_epoch
		sample["outside"] = outside.meter if now-outside.sampled < EarthMeter.STALE_MS else {}
		var active = outside if exterior else self
		var movement: Dictionary = active._movement_monitor.read(now)
		var queue: Dictionary = (sample.outside if exterior else sample).get("input_queue",{})
		if queue.get("epoch",-1)==owner_epoch:
			movement["queue"] = queue
		sample["movement"] = movement
	return sample


func _handle_message(payload: Dictionary) -> void:
	var message_type := String(payload.get("type", ""))
	if outside!=null:
		_world_stream.record(message_type,Time.get_ticks_msec())
	match message_type:
		"WORKSHOP_STATE":
			if _joined and OS.get_environment("DWS_EARTH_WORKSHOP")=="1":
				var complete := _workshop_stream.accept(payload)
				if not complete.is_empty():
					workshop_frame = preload("res://scripts/network/contracts/network_contract_utils.gd").canonicalize(complete).value
					workshop_changed.emit()
		"EARTH_OWNER":
			if _joined:
				_accept_owner(payload, "B")
		"AVATAR_POSE_V1":
			if not exterior:
				super._handle_message(payload)
		"KART_FRAME","KART_BASE","KART_NOTE":
			if _joined and not exterior:
				_vehicle(payload)
		"EARTH_PERF":
			if earth_soil!=null and _joined:
				_sample_ms = Time.get_ticks_msec()
				_earth_sample = {"input_queue":payload.get("input_queue",{}),"fps":int(payload.fps),"peak_ms":int(payload.peak_ms),"steps_hz":int(payload.get("steps_hz",-1)),
					"building_fps":int(payload.get("building_fps",-1)),
					"building_peak_ms":int(payload.get("building_peak_ms",-1)),
					"items":payload.get("items",{}),"local_active":int(payload.get("local_active",-1)),
					"active_bodies":int(payload.active_bodies),
					"moving":int(payload.moving),"parked":int(payload.parked)}
		"EARTH_TELEPORT_RESULT":
			if earth_soil == null or _teleport_serial == 0 or payload.get("serial") != _teleport_serial:
				return
			_teleport_serial = 0
			last_teleport = payload.duplicate(true)
			earth_teleport_result.emit(last_teleport)
		"EARTH_SKY_STATE":
			if payload.has_all(["tick", "elapsed", "scale", "revision"]):
				sky_clock_state = payload.duplicate()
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
		"EARTH_GRAPH":
			_region_graph(payload)
		"EARTH_FRAGMENTS":
			fragment_frame.emit(payload)
		"EARTH_LOAD_RESULT":
			load_result.emit(payload)
		"EARTH_LOOSE":
			_loose_frame("B",payload)
		"EARTH_OBJECTS":
			if moon_soil != null and payload.get("moon_objects") is Dictionary:
				moon_soil.receive_objects(payload.moon_objects)
			elif earth_soil != null and payload.get("objects") is Dictionary:
				_item_view(payload.objects,false)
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
				if payload.has("timber_boxes_um") and earth_soil != null:
					var boxes := []
					for row in payload.timber_boxes_um:
						boxes.append(earth_soil.decode_timber(row))
					earth_soil.timber_obstacles = boxes
				elif payload.has("wood") and earth_swing.get_connections().is_empty():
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
