extends "earth_physics_worker.gd"
## Regional mode runs this same process once per region. Only B contains
## the building sites. Both workers use the same dynamic body protocol.
var role := OS.get_environment("DWS_WORKER_REGION")
var solver
const Buildings = preload("earth_buildings.gd")
const Probe = preload("earth_probe.gd")
var exports = null
var buildings: Buildings
var probe := Probe.new()
var pending := {}
var serial := 0
var waiting := 0
var next_send := 0
var reset := {}


func _setup_world() -> void:
	if role in ["A","B"]:
		Engine.max_physics_steps_per_frame = 2
		solver = preload("earth_region_solver.gd").new()
		solver.active = false
	else:
		area = RangeArea.new()
	if role=="A":
		var ground := preload("earth_terrain_collider.gd").new()
		root.add_child(ground)
		ground.setup(true)
		ground.set_meta("ground",true)
		var space := preload("earth_fabric_space.gd").new()
		root.add_child(space)
		space.setup(soil,ground)
		soil.rebuilt.connect(func(updated): ground.rebuild(updated,soil.tiles))
		solver.setup(role,wire,space)
	else:
		buildings = Buildings.new()
		root.add_child(buildings)
		buildings.changed.connect(_changed)
		buildings.setup(true,solver!=null)
		buildings.bind_terrain(soil)
		if solver!=null:
			buildings.enable_objects()
			buildings.probes = null
			solver.setup(role,wire,buildings.objects,buildings)
			exports = preload("earth_fragment_export.gd").new()
	if solver!=null:
		print("EARTH_REGION_PHYSICS ",role," pid=",OS.get_process_id())
	else:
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
		"workshop_sites":
			buildings.set_workshop_sites(message.ids)
		"supports":
			_supports(message.packet)
		"station":
			var station = solver.space.station if solver!=null else area.station
			station.sync(message.mask)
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
			if solver!=null:
				solver.command(message)
			else:
				wire.failed = true


func _physics_process(_delta: float) -> bool:
	if not authenticated:
		_connect_peer()
		if solver!=null:
			solver.active = authenticated
		return false
	wire.poll()
	for n in 16:
		var message := wire.receive()
		if message.is_empty():
			break
		_command(message)
		if wire.failed or message.op=="launch":
			break
	if wire.failed:
		return true
	if exports != null:
		var rows: Array = exports.collect(buildings)
		if not rows.is_empty():
			wire.send({"op":"fragments","rows":rows,"reset":false})
	if buildings!=null:
		_publish()
	wire.poll()
	return wire.failed


func _process(_delta: float) -> bool:
	if authenticated and meter.tick(Time.get_ticks_usec(),Engine.get_physics_frames()):
		var sample := meter.server_sample(buildings) if buildings!=null else meter.sample.duplicate()
		if solver!=null:
			sample["steps_hz"] = meter.sample.steps_hz
			sample["dynamics"] = solver.metrics()
		wire.send({"op":"meter","data":sample})
	return false
