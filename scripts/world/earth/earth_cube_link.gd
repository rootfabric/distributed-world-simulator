extends "earth_loose_bodies.gd"
## Only the small allocator stays on M3. Its ordered batch notices must
## precede an operator handoff even if the solver is several ticks behind.
var link := preload("earth_building_link.gd").new()
var pages := []
var context_pending := false
var last_context := -1000
var terrain_dirty := true
var supports_dirty := true
var mask := -1
var last_frame := -1


func open(owner) -> bool:
	if not link.open("DWS_CUBE_"):
		return false
	owner.space.soil.rebuilt.connect(func(_tiles): terrain_dirty = true)
	owner.space.changed.connect(func(_packet): supports_dirty = true)
	return true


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
	var msg := {"op":"context","eyes":owner.observers()}
	if terrain_dirty:
		terrain_dirty = false
		msg["terrain"] = space.soil.join_frames()
	var active: int = space.station._active if space.station!=null else 0
	if supports_dirty or mask!=active:
		supports_dirty = false
		mask = active
		msg["mask"] = mask
		msg["supports"] = space.snapshot()
	link.command(msg)
	last_context = now
	context_pending = true


func step(owner,_points: Array) -> void:
	if not link.ready or last_frame==Engine.get_process_frames():
		return
	last_frame = Engine.get_process_frames()
	var wire := link.wire
	wire.poll()
	var now := Time.get_ticks_msec()
	for n in 12:
		var msg := wire.receive()
		if msg.is_empty():
			break
		match msg.op:
			"loose":
				if msg.data.generation==generation:
					owner.send("loose",msg.data)
			"pages":
				pages = msg.pages
			"seen":
				context_pending = false
			"meter":
				link.meter = msg.data
				link.sampled = now
			_:
				wire.failed = true
	if wire.failed:
		link.ready = false
		push_error("EARTH_CUBE_LINK_LOST "+owner.role)
		return
	_context(owner,now)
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
			link.command({"op":"ack"})
		if Time.get_ticks_usec()-started>2500:
			break
	wire.poll()


func metrics() -> Dictionary:
	var result := link.meter.duplicate()
	if not link.ready or Time.get_ticks_msec()-link.sampled>2000:
		result["solver"] = {}
	return result
