extends SceneTree
## Private, authenticated physics worker for one regional M3.
const Channel = preload("earth_building_channel.gd")
const Meter = preload("earth_frame_meter.gd")
var soil := preload("earth_excavation.gd").new()
var meter := Meter.new()
const RangeArea = preload("earth_mvp_range.gd")
var area: RangeArea
var props := {}
var listener := TCPServer.new()
var wire := Channel.new()
var authenticated := false
var token := OS.get_environment("DWS_BUILDING_KEY")
var deadline := Time.get_ticks_msec()+120000


func _initialize() -> void:
	call_deferred("_boot")


func _boot() -> void:
	if token.length()!=64 or listener.listen(0,"127.0.0.1")!=OK:
		quit(2)
		return
	_setup_world()
	if area!=null:
		root.add_child(area)
		area.setup_server(soil.map)
	var ready := FileAccess.open(OS.get_environment("DWS_BUILDING_READY"),FileAccess.WRITE)
	if ready==null:
		quit(2)
		return
	ready.store_line(str(listener.get_local_port()))
	ready.close()


func _setup_world() -> void:
	pass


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
