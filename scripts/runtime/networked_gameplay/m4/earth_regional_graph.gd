extends RefCounted
## Each M3 executes native M4 commands and commits through its own M6 writer.
## The opposite inventory is a read model for presentation / reach checks.
## Only a transaction involving a foreign root needs a reservation.
const TABLES := ["_inventories","_items","_containers","_mounts","_open_containers"]
var link
var host
var graph
var role: String
var other: String
var clock := {"A":0,"B":0}
var pending := {}
var loan := {}
var external := {}
# Populated only during the synchronous callback for an A-granted timber action.
var _timber_grant := {}
var root := ""
var saved := 0
var _started := 0
var dirty := true
var next_save := 0
var last_world := {}
var _publish_via_b := false
const Store = preload("res://scripts/world/earth/earth_regional_store.gd")


func setup(regions,folder: String) -> void:
	link = regions
	host = link.host
	role = link.role
	other = "A" if role == "B" else "B"
	graph = host._service.get_canonical_item_graph_port()
	# The legacy outpost remains available to construction and mining.
	graph.spatial_executor = null
	graph.regional_receipts = true
	root = folder.path_join("regional-"+role)
	if DirAccess.make_dir_recursive_absolute(root)!=OK:
		_fail("REGIONAL_DIRECTORY")
		return
	if host._recovered:
		var image := Store.latest(root,role)
		if image.is_empty() or not restore(image):
			_fail("REGIONAL_RECOVERY_MISMATCH")


static func same_checkpoint_value(a: Variant, b: Variant) -> bool:
	if a is Dictionary and b is Dictionary:
		if a.size() != b.size():
			return false
		for key in a:
			if not b.has(key) or not same_checkpoint_value(a[key], b[key]):
				return false
		return true
	if a is Array and b is Array:
		if a.size() != b.size():
			return false
		for i in a.size():
			if not same_checkpoint_value(a[i], b[i]):
				return false
		return true
	if a is float and b is int:
		return a == b and int(a) == b
	if a is int and b is float:
		return a == b and a == int(b)
	return typeof(a) == typeof(b) and a == b


func restore(image: Dictionary) -> bool:
	# M6 owns replay and the last committed graph including the read cache.
	# Never roll it back to an older physical image or reissue a pending lease.
	if image.revision!=graph._revision or not image.departing.is_empty():
		return false
	for table in ["items","inventories","mounts","containers"]:
		var rows: Dictionary = graph.get("_"+table)
		for id in image[table]:
			# M6 JSON decodes integral values as floats. Compare the same
			# representation while preserving fractional differences.
			if not same_checkpoint_value(rows.get(id), image[table][id]):
				return false
	var space = link.items.space
	var world: Dictionary = graph.earth_world_items()
	for id in image.world.bodies:
		if not world.has(id):
			return false
	# Older A checkpoints omit the station read model. Never infer missing
	# contents by reseeding: a chest may have been emptied or destroyed.
	# B holds those roots and can publish the merged version after the patch.
	_publish_via_b = role == "A" and not image.get("station_replica",false)
	saved = image.serial
	clock = image.clock
	link.generations = image.leases
	link.items.epochs = image.epochs
	for id in world:
		if not image.remote.has(id) and not image.world.bodies.has(id):
			continue
		if not space.bodies.has(id):
			space._spawn(id,world[id])
		if image.remote.has(id):
			link.items._shadow(id)
		elif image.world.bodies.has(id):
			var row: Array = image.world.bodies[id]
			var body: RigidBody3D = space.bodies[id].body
			body.transform = row[0]
			space.project_body(id)
			body.linear_velocity = row[1]
			body.angular_velocity = row[2]
			body.sleeping = row[3]
	link.items.fragments.accept(link.items,image.world.fragments)
	return true


func close() -> void:
	graph = null
	host = null
	link = null


func busy() -> bool:
	return not host._p1b_item_pending.is_empty() or not host._r3c2_postcommit_pending.is_empty() or (
		host._outpost != null and not host._outpost.pending.is_empty())


func pinned(actor: String) -> bool:
	return busy() or (not pending.is_empty() and actor in [pending.actor,pending.target]) or loan.get("actor","")==actor


func owns_world(id: String) -> bool:
	if role == "A":
		return link.items.space.bodies.has(id)
	return not link.items.remote.has(id)


func _reject(peer: String,op: String,code: String) -> void:
	host._reject_uncommitted_command(peer,op,"ITEM_COMMAND",code)


func submit(peer: String,session: String,packet: Dictionary) -> void:
	var actor: String = host._peer_to_player.get(peer,"")
	var op := str(packet.get("operation_id","")).strip_edges()
	var kind := str(packet.get("command_type","")).strip_edges()
	var payload = packet.get("payload")
	if actor.is_empty() or host._peer_to_session.get(peer)!=session or not host._is_peer_compatible(peer,session):
		return
	if not payload is Dictionary or not host._is_canonical_operation_id(op):
		_reject(peer,op,"INVALID_ITEM_COMMAND")
		return
	var epoch = packet.get("m3_epoch",-1)
	if typeof(epoch) not in [TYPE_INT,TYPE_FLOAT] or not link.owns(actor) or epoch!=link.generations.get(actor,0):
		_reject(peer,op,"REGION_ACTOR_RETIRED")
		return
	var id := str(payload.get("item_id",""))
	var target := str(payload.get("recipient","")) if kind=="grip.give" else ""
	var world: bool = graph._items.get(id,{}).get("location",{}).get("kind")=="WORLD"
	var conflict: bool = not loan.is_empty() and (actor==loan.actor or (not id.is_empty() and id==loan.item)
		or (not target.is_empty() and target==loan.actor))
	if not pending.is_empty() or busy() or conflict:
		_reject(peer,op,"P1A_WAIT_PRIOR_PERIODIC")
		return
	var portable := str(payload.get("container_id","")).begins_with("container/cargo/") and kind in ["container.open","inventory.move_slot","item.drop"]
	var cid := str(payload.get("container_id",""))
	var mobile: bool = (kind in ["item.mount","item.detach"] and str(payload.get("mount_id","")).begins_with("grid/earth/buggy/")) or graph._mounted_chest(cid)
	if role=="A" and world and graph._items[id].definition_id == "item/earth/chest":
		_reject(peer,op,"REGION_FIXTURE_OUT_OF_RANGE")
		return
	if role=="A" and not mobile and not portable and (str(payload.get("target_container_id","")).begins_with("container/earth/station/") or kind in ["container.open","container.strike","item.mount","item.detach"] or
			payload.get("source")=="external" or str(payload.get("container_id","")).begins_with("container/earth/station/")):
		_reject(peer,op,"REGION_FIXTURE_OUT_OF_RANGE")
		return
	_started = Time.get_ticks_usec()
	pending = {"actor":actor,"op":op,"kind":kind,"peer":peer,"session":session,"packet":packet,
		"id":id,"target":target,"remote":false}
	if graph.earth_contact_operation==op:
		pending.damage = graph.earth_probe_damage
	var recipient: bool = not target.is_empty() and not link.owns(target)
	if recipient or (world and not owns_world(id)):
		if link.wire.failed or Time.get_ticks_msec()-link.last_receive>link.FRESH_MS:
			_cancel("REGION_CONTACT_UNAVAILABLE")
			return
		pending.remote = true
		pending.until = Time.get_ticks_msec()+1200
		link.wire.send({"op":"graph","kind":"reserve","operation":op,
			"actor":target if recipient else "","item":id if world else "",
			"target_epoch":link.generations.get(target,0),
			"lease":link.items.epochs.get(id,-1) if role=="B" else host._earth_soil.item_status.get(id,{}).get("lease",-1)})
		return
	_execute()


func capture(tx: Dictionary) -> void:
	tx.before = {}
	for key in TABLES:
		tx.before[key] = graph.get(key).duplicate(true)
	tx.revision = graph._revision


func reserve_timber(peer: String, session: String, actor: String, packet: Dictionary) -> bool:
	if role != "B" or link.owns(actor) or link.departing.has(actor) or not link._live(actor):
		return false
	var epoch: int = link.generations.get(actor,0)
	if packet.get("m3_epoch") != epoch or link.bindings[actor].session != session:
		return false
	if not pending.is_empty() or not loan.is_empty() or busy() or link.wire.failed:
		return false
	var op := "timber/" + Crypto.new().generate_random_bytes(12).hex_encode()
	pending = {"actor":actor,"target":"","peer":peer,"session":session,"op":op,
		"timber":true,"epoch":epoch,"packet":packet,"remote":true,"until":Time.get_ticks_msec()+1200}
	link.wire.send({"op":"graph","kind":"reserve","operation":op,"actor":actor,"item":"",
		"target_epoch":epoch,"timber_token":link.bindings[actor].token})
	return true


func may_harvest(actor: String) -> bool:
	return link.owns(actor) or _timber_grant.get("actor","") == actor


func _execute_timber() -> void:
	var tx := pending
	if Time.get_ticks_msec() > tx.until or link.generations.get(tx.actor) != tx.epoch or link.owns(tx.actor) or (
			link.departing.has(tx.actor) or not link._live(tx.actor) or link.bindings[tx.actor].session != tx.session):
		_cancel("REGION_ACTOR_RETIRED")
		return
	# The ordered graph stream delivers any outstanding receipts and the new
	# harvest before release. No client-supplied amount enters this path.
	pending = {}
	_timber_grant = tx
	host._earth_strike(tx.peer,tx.session,tx.packet)
	_timber_grant = {}
	link.wire.send({"op":"graph","kind":"release","operation":tx.op})


func capture_external(actor: String,op: String) -> bool:
	# Legacy station recipes can also produce or consume inventory rows.
	if not may_harvest(actor) or not pending.is_empty() or not loan.is_empty() or busy():
		return false
	external = {"op":op,"actor":actor,"remote":false,"prior":{}}
	for key in graph._ledger:
		external.prior[key] = true
	capture(external)
	return true


func _execute() -> void:
	var tx := pending
	if host._peer_to_session.get(tx.peer)!=tx.session or not link.owns(tx.actor):
		_cancel("REGION_ACTOR_RETIRED")
		return
	capture(tx)
	if tx.has("damage"):
		graph.earth_contact_operation = tx.op
		graph.earth_probe_damage = tx.damage
	host._regional_execute(tx.peer,tx.session,tx.packet)
	if tx.has("damage"):
		graph.earth_contact_operation = ""
		graph.earth_probe_damage = 0
	if not pending.is_empty() and host._p1b_item_pending.is_empty():
		# Validation failed or this was a replay. No second publication.
		_unlock()


func _unlock() -> void:
	if pending.get("remote",false):
		link.wire.send({"op":"graph","kind":"release","operation":pending.op})
	pending = {}


func _cancel(reason: String) -> void:
	var tx := pending
	_unlock()
	if host._peer_to_session.get(tx.peer)==tx.session:
		if tx.get("timber",false):
			host._timber_busy(tx.peer)
		else:
			_reject(tx.peer,tx.op,reason)


func committed(operation: String) -> bool:
	if pending.is_empty() and external.get("op")==operation:
		pending = external
		external = {}
	if pending.get("op")!=operation or not pending.has("before"):
		return true
	var tx := pending
	if graph._revision==tx.revision:
		_unlock()
		return true
	var patch := {}
	for key in TABLES:
		var rows: Dictionary = graph.get(key)
		var old: Dictionary = tx.before[key]
		var changed := {}
		for id in old:
			if not rows.has(id):
				changed[id] = null
		for id in rows:
			if old.get(id)!=rows[id]:
				changed[id] = rows[id]
		if not changed.is_empty():
			patch[key] = changed
	clock[role] += 1
	var receipts := {}
	for key in (graph._ledger.keys() if tx.has("prior") else [operation]):
		if not tx.get("prior",{}).has(key) and graph._ledger.has(key):
			var receipt: Dictionary = graph._ledger[key].duplicate(true)
			receipt.result.erase("snapshot")
			receipts[key] = receipt
	var message := {"op":"graph","kind":"commit","operation":operation,
		"version":clock[role],"patch":patch,"receipts":receipts,"reserved":tx.remote,
		"advance":graph._revision-tx.revision,"seen":clock[other]}
	if not _timber_grant.is_empty():
		message["timber_lease"] = _timber_grant.op
	var created: Dictionary = link.items.graph_changed(patch.get("_items",{}),true,{})
	message["releases"] = created
	if _publish_via_b:
		message["publish_merged"] = true
	_invalidate()
	if not save(true):
		return false
	link.wire.send(message)
	if OS.get_environment("DWS_INV_TIMING") == "1":
		print("INV_COMMIT ",Time.get_ticks_usec()-_started," ",operation)
	print("[region-graph] commit ",role," ",tx.actor," ",operation," version=",clock[role])
	_unlock()
	publish()
	return true


func _invalidate() -> void:
	dirty = true
	if host._outpost!=null:
		host._outpost.sessions.clear()
		host._spatial_link.projection_dirty = true


func publish() -> void:
	if _publish_via_b:
		return
	var view := {"clock":clock.duplicate(),"snapshot":graph.create_snapshot()}
	for peer in host._peer_to_player:
		host._send_on_channel(peer,"EARTH_GRAPH",view,host.RealtimeChannelPolicy.ITEM,"RELIABLE_ORDERED")


func _apply(message: Dictionary) -> void:
	if message.version<=clock[other]:
		return
	if message.has("timber_lease") and (not loan.has("timber_token") or loan.operation != message.timber_lease):
		link.wire.failed = true
		return
	if message.version!=clock[other]+1 or (message.reserved and loan.get("operation")!=message.operation):
		link.wire.failed = true
		return
	for key in TABLES:
		var rows: Dictionary = graph.get(key)
		var changes: Dictionary = message.patch.get(key,{})
		for id in changes:
			if changes[id]==null:
				rows.erase(id)
			else:
				rows[id] = changes[id]
	graph._revision += message.advance
	graph._tick += message.advance
	graph._ledger.merge(message.receipts,true)
	graph._note_replay_projection_mutation()
	# A passive mirror can receive M4 changes without any movement input.
	# Schedule its M6 checkpoint before it can restart from a stale read cache.
	if host.has_method("note_regional_inventory_update"):
		host.note_regional_inventory_update()
	clock[other] = message.version
	link.items.graph_changed(message.patch.get("_items",{}),false,message.releases)
	_invalidate()
	if message.reserved:
		loan = {}
	if message.reserved or message.has("timber_lease"):
		if not save(true):
			return
	# Concurrent edits and restored A journals require a merged snapshot.
	if message.seen<clock[role] or (role=="B" and message.get("publish_merged",false)):
		publish()


func accept(message: Dictionary) -> void:
	# Ordered with the player and rigid-body handoffs on this same stream.
	match message.kind:
		"commit":
			_apply(message)
		"reserve":
			var grant: bool = pending.is_empty() and loan.is_empty() and not busy()
			if message.actor!="":
				grant = grant and link.owns(message.actor) and link._live(message.actor) and (
					message.target_epoch==link.generations.get(message.actor,0))
			if message.has("timber_token"):
				grant = grant and role == "A" and link._match(message.actor,message.timber_token)
			if message.item!="":
				grant = grant and owns_world(message.item) and (
					message.lease==link.items.epochs.get(message.item,-2)
					and graph._items.get(message.item,{}).get("location",{}).get("kind")=="WORLD")
			if grant:
				loan = message
			link.wire.send({"op":"graph","kind":"grant","operation":message.operation,"ok":grant})
		"grant":
			if pending.get("op")==message.operation and pending.has("until") and not pending.has("before"):
				if message.ok and pending.get("timber",false):
					_execute_timber()
				elif message.ok:
					_execute()
				else:
					_cancel("REGION_CONTACT_BUSY")
		"release":
			if loan.get("operation")==message.operation:
				loan = {}
		"contact":
			var actor: String = message.actor
			if not link.owns(actor) or not link._match(actor,message.token) or message.epoch!=link.generations.get(actor,0):
				return
			var binding: Dictionary = link.bindings[actor]
			var row: Dictionary = host._service.get_player(actor)
			host._commit_contact(binding.peer,binding.session,row.ownership_epoch,message.serial,message.id,message.damage)


func poll() -> void:
	if pending.has("until") and not pending.has("before") and Time.get_ticks_msec()>pending.until:
		_cancel("REGION_CONTACT_TIMEOUT")
	if not busy() and Time.get_ticks_msec()>=next_save:
		next_save = Time.get_ticks_msec()+1000
		save(false)


func save(force: bool) -> bool:
	# Regional snapshots contain owned roots only. M6 keeps its transactional
	# replay log and the local read cache in the process-private world root.
	var bodies := {}
	for id in link.items.space.bodies:
		var body: RigidBody3D = link.items.space.bodies[id].body
		if not link.items.remote.has(id):
			bodies[id] = [body.transform,body.linear_velocity,body.angular_velocity,body.sleeping,link.items.epochs.get(id,0)]
	var actors := {}
	for actor in link.bindings:
		if link.owns(actor) and link._live(actor):
			actors[actor] = link._pose(actor)
			actors[actor].erase("token")
	var fragments = link.items.fragments
	var rows := []
	for entry in fragments.bodies.values():
		var state: Dictionary = entry.state.duplicate()
		var body: RigidBody3D = entry.body
		state.at = body.transform
		state.velocity = body.linear_velocity
		state.spin = body.angular_velocity
		state.sleeping = body.sleeping
		rows.append(state)
	var physical := {"actors":actors,"bodies":bodies,
		"fragments":{"generation":fragments.generation,"rows":rows}}
	if not force and not dirty and physical==last_world:
		return true
	var inventories := {}
	var items := {}
	var containers := {}
	var mounts := {}
	# Follow ownership edges to a fixed point. This includes nested containers
	# and mounted children, even when their original depositor has left.
	for actor in graph._inventories:
		if link.owns(actor) or link.departing.has(actor):
			inventories[actor] = graph._inventories[actor]
			for id in inventories[actor].inventory:
				items[id] = graph._items[id]
	for id in graph._items:
		var row: Dictionary = graph._items[id]
		if row.location.kind=="WORLD" and owns_world(id):
			items[id] = row
	for mid in graph._mounts:
		if mid.begins_with("grid/earth/buggy/"):
			var entry: Dictionary = graph._mounts[mid]
			mounts[mid] = entry
			if not entry.item_id.is_empty():
				items[entry.item_id] = graph._items[entry.item_id]
	var previous := -1
	while previous!=items.size():
		previous = items.size()
		for cid in graph._containers:
			var row: Dictionary = graph._containers[cid]
			if items.has(row.get("owner_item_id","")):
				containers[cid] = row
				for id in row.slots:
					items[id] = graph._items[id]
		for mid in graph._mounts:
			var row: Dictionary = graph._mounts[mid]
			if items.has(row.get("parent_item_id","")):
				mounts[mid] = row
				if not row.item_id.is_empty():
					items[row.item_id] = graph._items[row.item_id]
	var data := {"version":2,"role":role,"serial":saved+1,"clock":clock,"leases":link.generations,
		"station_replica":not _publish_via_b,
		"epochs":link.items.epochs,"remote":link.items.remote,"departing":link.departing,"revision":graph._revision,
		"world":physical,"inventories":inventories,"items":items,"containers":containers,"mounts":mounts}
	if not Store.write(root,data):
		return _fail("REGIONAL_STATE_WRITE")
	saved += 1
	last_world = physical
	dirty = false
	return true


func _fail(code: String) -> bool:
	host._enter_persistence_failure(code)
	return false
