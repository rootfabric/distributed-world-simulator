extends RefCounted
## M3 accepts projections from its own regional worker. The channel is
## polled, never awaited. Loss of the writer freezes the last good geometry.
const Channel = preload("earth_building_channel.gd")
var wire := Channel.new()
var expected_pid := 0
var station_mask := -1
var ready := false
var last_serial := 0
var last_frame := -1
var meter := {}
var sampled := 0
var hits := {}
var resetting := {}
var supports := {}
var previews := {}
signal fragments(rows: Array, reset: bool)
signal dynamics(message: Dictionary)
signal swing(event: Dictionary)
signal reset_done(payload: Dictionary)
signal lost


func open(prefix := "DWS_BUILDING_") -> bool:
	var key := OS.get_environment(prefix+"KEY")
	expected_pid = int(OS.get_environment(prefix+"PID"))
	var port := int(OS.get_environment(prefix+"PORT"))
	if key.length()!=64 or expected_pid<=0 or port<=0:
		return false
	var socket := StreamPeerTCP.new()
	if socket.connect_to_host("127.0.0.1",port)!=OK:
		return false
	# Startup only, before admitting any players.
	var deadline := Time.get_ticks_msec()+3000
	while socket.get_status()==StreamPeerTCP.STATUS_CONNECTING and Time.get_ticks_msec()<deadline:
		socket.poll()
		OS.delay_msec(1)
	if socket.get_status()!=StreamPeerTCP.STATUS_CONNECTED:
		return false
	wire.attach(socket)
	if socket.put_data(key.to_ascii_buffer())!=OK:
		return false
	while not wire.failed and Time.get_ticks_msec()<deadline:
		wire.poll()
		var response := wire.receive()
		if not response.is_empty():
			ready = response.op=="ready" and response.pid==expected_pid
			return ready
		OS.delay_msec(1)
	return false


func command(message: Dictionary) -> void:
	if ready:
		wire.send(message)


func terrain(packet: Dictionary) -> void:
	command({"op":"terrain","packet":packet})


func process_frame(scene) -> void:
	if not ready or last_frame==Engine.get_process_frames():
		return
	last_frame = Engine.get_process_frames()
	wire.poll()
	for n in 12:
		var message := wire.receive()
		if message.is_empty():
			break
		match message.op:
			"state":
				if message.serial!=last_serial+1 or not _apply(scene,message):
					wire.failed = true
					break
				last_serial = message.serial
				command({"op":"ack","serial":last_serial})
				break
			"hit":
				if hits.has(message.id):
					hits[message.id] = message.result
			"fragments":
				fragments.emit(message.rows,message.reset)
			"swing":
				swing.emit(message.event)
			"pages","seen","loose","motion":
				dynamics.emit(message)
			"meter":
				meter = message.data
				sampled = Time.get_ticks_msec()
			"reset_done":
				if resetting.is_empty() or message.serial!=resetting.serial:
					wire.failed = true
					break
				var job := resetting
				resetting = {}
				scene.objects.restore_contacts(job.scope,job.previous)
				reset_done.emit({"scope":job.scope,"serial":job.serial})
			_:
				wire.failed = true
				break
	wire.poll()
	if wire.failed:
		ready = false
		hits.clear()
		lost.emit()


func _apply(scene, message: Dictionary) -> bool:
	var packet: Dictionary = message.packet
	var site := int(packet.stats.site)
	if site<0 or site>=scene.reports.size():
		return false
	scene.receive(packet)
	if scene.reports[site].get("digest")!=packet.stats.digest:
		return false
	if site>=scene.Row.FIRST:
		previews[site] = {"stats":packet.stats,"preview":message.preview}
		var frame = scene.towers.frames[site-scene.Row.FIRST]
		var rows := {}
		for key in frame.stream.rows:
			var row: Array = frame.stream.rows[key]
			if row[1]:
				rows[key] = [row[0],row[2][1],key.begins_with("p")]
		_sync_supports(scene,site,frame.position,rows)
	else:
		scene._frames[site] = packet
	scene.changed.emit(packet)
	return true


func home(scene, site: int, hp: PackedByteArray, poses: PackedVector3Array, taken: PackedInt32Array) -> void:
	var plan = scene.plans[site]
	var rows := {}
	var cursor := 0
	for id in plan.count:
		var pose: Transform3D = plan.pose[id]
		if not hp[id]:
			if poses.is_empty() or id in taken:
				continue
			pose = Transform3D(Basis.from_euler(poses[cursor+1]),poses[cursor])
			cursor += 2
		var size: Vector3 = plan.size[id]
		rows[id] = [pose,[AABB(-size*0.5,size)],not hp[id]]
	_sync_supports(scene,site,scene.SITES[site],rows)


# These are fixed support shapes for the shared item and grip queries only.
# No active fragment, fracture graph, mesh or solver exists on M3 or A.
func _sync_supports(scene, site: int, origin: Vector3, rows: Dictionary) -> void:
	if not supports.has(site):
		supports[site] = {}
	var live: Dictionary = supports[site]
	for id in live.keys():
		if not rows.has(id):
			live[id].free()
			live.erase(id)
	for id in rows:
		var row: Array = rows[id]
		if live.has(id) and live[id].has_meta("earth_pile")!=row[2]:
			live[id].free()
			live.erase(id)
		if not live.has(id):
			var body := StaticBody3D.new()
			body.set_meta("earth_pile" if row[2] else "earth_wall",true)
			for box: AABB in row[1]:
				var shape := BoxShape3D.new()
				shape.size = box.size
				var node := CollisionShape3D.new()
				node.shape = shape
				node.position = box.get_center()
				body.add_child(node)
			if (-1-site) in scene.workshop_sites:
				body.process_mode = Node.PROCESS_MODE_DISABLED
			scene.add_child(body)
			if scene.objects!=null:
				scene.objects.watch_supports(body)
			live[id] = body
		var pose: Transform3D = row[0].translated(origin)
		if live[id].transform!=pose:
			live[id].transform = pose
