extends SceneTree
## Region B owns the six range buildings. This process has a private physics
## world and clock. No socket shared with movement or the cell barrier.
const Buildings = preload("earth_buildings.gd")
const Probe = preload("earth_probe.gd")
const Channel = preload("earth_building_channel.gd")
const Meter = preload("earth_frame_meter.gd")
var exports = null
var buildings := Buildings.new()
var soil := Buildings.Excavation.new()
var probe := Probe.new()
var meter := Meter.new()
var area := preload("earth_mvp_range.gd").new()
var props := {}
var listener := TCPServer.new()
var wire := Channel.new()
var pending := {}
var serial := 0
var waiting := 0
var next_send := 0
var reset := {}
var authenticated := false
var token := OS.get_environment("DWS_BUILDING_KEY")
var deadline := Time.get_ticks_msec()+120000


func _initialize() -> void:
	call_deferred("_boot")


func _boot() -> void:
	if token.length()!=64 or listener.listen(0,"127.0.0.1")!=OK:
		quit(2)
		return
	root.add_child(buildings)
	buildings.changed.connect(_changed)
	buildings.setup(true)
	buildings.bind_terrain(soil)
	root.add_child(area)
	area.setup_server(soil.map)
	var ready := FileAccess.open(OS.get_environment("DWS_BUILDING_READY"),FileAccess.WRITE)
	if ready==null:
		quit(2)
		return
	ready.store_line(str(listener.get_local_port()))
	ready.close()
	print("EARTH_BUILDING_OWNER B pid=",OS.get_process_id())


func _connect_peer() -> void:
	if Time.get_ticks_msec()>deadline:
		quit(2)
		return
	if wire.socket==null:
		if listener.is_connection_available():
			wire.attach(listener.take_connection())
		return
	wire.socket.poll()
	if wire.socket.get_status()!=StreamPeerTCP.STATUS_CONNECTED:
		wire.socket = null
		return
	if wire.socket.get_available_bytes()<64:
		return
	if wire.socket.get_data(64)[1].get_string_from_ascii()!=token:
		wire.socket.disconnect_from_host()
		wire.socket = null
		return
	listener.stop()
	authenticated = true
	wire.send({"op":"ready","pid":OS.get_process_id()})


func _changed(packet: Dictionary) -> void:
	var site := int(packet.stats.site)
	# Never skip a base of a delta chain. If a slow reader misses a change,
	# the next transmitted state for this site must be a complete snapshot.
	if site>=Buildings.Row.FIRST and pending.has(site):
		pending[site] = {}
	else:
		pending[site] = packet


func _publish() -> void:
	if waiting or Time.get_ticks_msec()<next_send:
		return
	if pending.is_empty():
		if not reset.is_empty():
			wire.send(reset)
			reset = {}
		return
	var site: int = pending.keys()[0]
	var packet: Dictionary = pending[site]
	pending.erase(site)
	if packet.is_empty():
		packet = buildings.towers.frames[site-Buildings.Row.FIRST].stream.snapshot()
	serial += 1
	waiting = serial
	next_send = Time.get_ticks_msec()+40
	var state := {"op":"state","serial":serial,"packet":packet}
	if site>=Buildings.Row.FIRST:
		var frame := buildings.towers.frames[site-Buildings.Row.FIRST]
		state["preview"] = preload("earth_building_preview.gd").encode(frame.stream.rows)
	wire.send(state)


# Portable items remain M4-owned. Only a sleeping object can act as fixed
# support in this world. Never integrate a second moving copy of that item.
func _supports(packet: Dictionary) -> void:
	area.station.apply_damage(packet.fixtures)
	for id in props.keys():
		if not packet.objects.has(id) or not packet.objects[id].rest:
			props[id].free()
			props.erase(id)
	soil.receive_objects(packet.objects)
	for id in packet.objects:
		var item: Dictionary = packet.objects[id]
		if not item.rest:
			continue
		var pose: Transform3D = soil.item_poses[id]
		var p := pose.origin
		if absf(p.x)>96 or absf(p.z)>160:
			continue
		if not props.has(id):
			var body := RigidBody3D.new()
			body.freeze = true
			var compiled := preload("earth_fabric_compiler.gd").build(item.key,body)
			if not compiled.success:
				body.free()
				continue
			root.add_child(body)
			props[id] = body
		props[id].transform = Transform3D(soil.map.basis(p.x,p.z)*pose.basis,soil.map.point(p.x,p.y,p.z))


func _command(message: Dictionary) -> void:
	match message.op:
		"ack":
			if waiting==0 or waiting!=message.serial:
				wire.failed = true
				return
			waiting = 0
		"terrain":
			if not soil.receive(message.packet):
				wire.failed = true
		"regional":
			exports = preload("earth_fragment_export.gd").new()
		"supports":
			_supports(message.packet)
		"station":
			area.station.sync(message.mask)
		"wake":
			buildings._wake_debris(message.center,message.radius)
		"reset":
			if not reset.is_empty() or not buildings.reset_range(message.scope,true):
				wire.failed = true
				return
			if exports != null and message.scope in ["buildings","all"]:
				wire.send({"op":"fragments","rows":[],"reset":true})
			reset = {"op":"reset_done","serial":message.serial}
		"pick":
			if Time.get_unix_time_from_system()>message.until:
				return
			var swing := buildings.strike_segment(message.swing,message.eye,message.ray,message.reach)
			wire.send({"op":"swing","event":swing})
		"probe":
			var hit := {"target":"miss","point":message.shot.at}
			if Time.get_unix_time_from_system()<=message.until:
				hit = probe._contact(buildings,message.shot,message.length)
			wire.send({"op":"hit","id":message.shot.id,"result":hit})
		_:
			wire.failed = true


func _physics_process(_delta: float) -> bool:
	if not authenticated:
		_connect_peer()
		return false
	wire.poll()
	for n in 16:
		var message := wire.receive()
		if message.is_empty():
			break
		_command(message)
		if wire.failed:
			break
	if wire.failed:
		return true
	if exports != null:
		var rows: Array = exports.collect(buildings)
		if not rows.is_empty():
			wire.send({"op":"fragments","rows":rows,"reset":false})
	_publish()
	wire.poll()
	return wire.failed


func _process(_delta: float) -> bool:
	if authenticated and meter.tick(Time.get_ticks_usec()):
		wire.send({"op":"meter","data":meter.server_sample(buildings)})
	return false
