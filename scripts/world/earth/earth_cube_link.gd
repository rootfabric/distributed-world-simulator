extends "earth_loose_bodies.gd"
## Only the small allocator stays on M3. Its ordered batch notices must
## precede an operator handoff even if the solver is several ticks behind.
var link
var pages := []
var context_pending := false
var last_context := -1000
var terrain_dirty := true
var mask := -1
var fixtures := {}
var chassis := {}
var last_frame := -1


func open(owner,physics) -> void:
	link = physics
	link.dynamics.connect(_receive.bind(weakref(owner)))
	if owner.role=="A":
		owner.space.soil.rebuilt.connect(func(_tiles): terrain_dirty = true)


func clear() -> void:
	super.clear()
	link.command({"op":"clear","data":{"generation":generation}})


func launch(_owner,first: int,pos: Vector3,yaw: float,mode: String,pitch: float) -> void:
	link.command({"op":"launch","first":first,"generation":generation,
		"pos":pos,"yaw":yaw,"mode":mode,"pitch":pitch})


func accept(_owner,kind: String,data: Dictionary) -> void:
	if kind=="clear" and data.generation>generation:
		generation = data.generation
		clear()
	elif generation==data.generation and kind in ["batch","loose"]:
		if kind=="batch":
			next_batch = maxi(next_batch,data.next)
		link.command({"op":kind,"data":data})


func _context(owner,now: int) -> void:
	if context_pending or now-last_context<90:
		return
	var space = owner.space
	var msg := {"op":"context","eyes":owner.observers(),"stamp":now,
		"actors":preload("earth_controlled_contacts.gd").sample(owner.regions,space.soil.map,chassis)}
	if owner.role=="A" and terrain_dirty:
		terrain_dirty = false
		msg["terrain"] = space.soil.join_frames()
	var active: int = space.station._active if space.station!=null else 0
	var damage: Dictionary = space.station.damage if space.station!=null else {}
	if (owner.role=="A" and mask!=active) or fixtures!=damage:
		mask = active
		fixtures = damage.duplicate(true)
		if owner.role=="A":
			msg["mask"] = mask
		msg["fixtures"] = fixtures
	link.command(msg)
	last_context = now
	context_pending = true


func _receive(msg: Dictionary,reference: WeakRef) -> void:
	var owner = reference.get_ref()
	if owner==null:
		return
	match msg.op:
		"loose":
			if msg.data.generation==generation:
				owner.send("loose",msg.data)
		"pages":
			pages = msg.pages
		"seen":
			context_pending = false


func step(owner,_points: Array) -> void:
	if not link.ready or last_frame==Engine.get_process_frames():
		return
	last_frame = Engine.get_process_frames()
	if owner.role=="A":
		link.process_frame(null)
	_context(owner,Time.get_ticks_msec())
	# Bound ENet work per rendered server frame. The worker waits for
	# credit before serializing another view, never before stepping physics.
	var started := Time.get_ticks_usec()
	for n in mini(3,pages.size()):
		var row: Array = pages.front()
		if row[1].generation==generation:
			var ok: bool = owner.page(row[0],row[1],row[2])
			if not ok and row[2] and owner.regions.host._peer_to_player.has(row[0]):
				break
		pages.pop_front()
		if pages.is_empty():
			link.command({"op":"pages_ack"})
		if Time.get_ticks_usec()-started>2500:
			break
	link.wire.poll()


func metrics() -> Dictionary:
	var result: Dictionary = link.meter.get("dynamics",{}).duplicate()
	result["solver"] = {}
	if link.ready and Time.get_ticks_msec()-link.sampled<2000 and not link.meter.is_empty():
		result["solver"] = {"fps":link.meter.fps,"steps_hz":link.meter.steps_hz,
			"peak_ms":link.meter.peak_ms}
	return result
