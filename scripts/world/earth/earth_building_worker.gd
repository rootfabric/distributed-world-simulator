extends "earth_physics_worker.gd"
## Region B owns the six range buildings. This process has a private physics
## world and clock. No socket shared with movement or the cell barrier.
const Buildings = preload("earth_buildings.gd")
const Probe = preload("earth_probe.gd")
var exports = null
var buildings := Buildings.new()
var probe := Probe.new()
var pending := {}
var serial := 0
var waiting := 0
var next_send := 0
var reset := {}


func _setup_world() -> void:
	root.add_child(buildings)
	buildings.changed.connect(_changed)
	buildings.setup(true)
	buildings.bind_terrain(soil)
	print("EARTH_BUILDING_OWNER B pid=",OS.get_process_id())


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
