extends Node3D
## Three FABRIC buildings in the positive-X half of the Earth test range.
## Only the building owner advances the solver. Clients consume projections.
const Frame = preload("earth_tower_frame.gd")
const Tower = Frame.Tower
const Trace = preload("res://scripts/research/fabric_planet/building_trace.gd")
const Budget = preload("res://scripts/research/fabric_planet/rubble_contacts.gd").StepBudget
const Schedule = preload("res://scripts/research/fabric_planet/mono_schedule.gd")
const SITES := [Vector3(32,0,6),Vector3(32,0,-7),Vector3(36,0,-18)]
const IDS := ["stone","concrete","steel"]
const FLOORS := 5
const FIRST := 3
const PERIOD := 6
const TOOL_J := 1200.0
var models: Array[Tower] = []
var frames: Array[Frame] = []
var hits := [0,0,0]
var schedule := Schedule.new()
var budget := Budget.new()
var dirty := {}
var cache := {}
var tick := 0
var objects
var cursor := 0
var budget_frame := -1


func setup(authority: bool) -> void:
	for i in SITES.size():
		var frame := Frame.new(IDS[i])
		frame.position = SITES[i]
		add_child(frame)
		frames.append(frame)
	set_process(not authority)
	if authority:
		rebuild()
	elif DisplayServer.get_name()!="headless":
		add_child(preload("earth_tower_warmup.gd").new())


func rebuild() -> void:
	for b in models:
		b.free()
	models.clear()
	schedule.active.clear()
	budget_frame = -1
	budget.limit_us = 4500
	dirty.clear()
	hits.fill(0)
	for i in SITES.size():
		frames[i].full = true
		var b := Tower.new(FLOORS,IDS[i])
		b.position = SITES[i]
		b.layer = 1
		add_child(b)
		b.setup(cache)
		for wall in b.walls:
			wall.child_entered_tree.connect(_mark_wall)
			for tile in wall.tiles:
				_mark_wall(tile)
		for deck in b.decks.values():
			_mark_wall(deck)
		for side in b.ends.values():
			_mark_wall(side.body)
		b.debris.child_entered_tree.connect(_mark_debris)
		models.append(b)
		dirty[i] = true


func watch_items(space: Node) -> void:
	objects = space
	for b in models:
		for body in b.decks.values():
			objects.watch_supports(body)
		for side in b.ends.values():
			objects.watch_supports(side.body)


func _mark_wall(node: Node) -> void:
	if node is StaticBody3D:
		node.set_meta("earth_wall",true)
		# Walls replace whole tiles. Decks and gables replace box shapes
		# inside a surviving body, which need an explicit item wake.
		if objects!=null and node.get_parent() is Tower:
			objects.watch_supports(node)


func _mark_debris(node: Node) -> void:
	if node is PhysicsBody3D:
		node.set_meta("earth_pile",true)


func flush() -> void:
	for i in dirty:
		var site: int = FIRST+i
		var packet := frames[i].publish(models[i],site,get_parent().TITLES[site],hits[i])
		get_parent().reports[site] = packet.stats
		get_parent().changed.emit(packet)
	dirty.clear()


func step(delta: float) -> void:
	if schedule.active.is_empty() and dirty.is_empty():
		return
	tick += 1
	# Catch-up may execute multiple physics steps in a single main loop.
	# Share the contact budget across them, without delaying direct hits.
	var current := Engine.get_process_frames()
	if current!=budget_frame:
		budget_frame = current
		budget.begin()
	for b in schedule.active:
		b.clashes.budget = budget
		dirty[models.find(b)] = true
	schedule.step(delta)
	if budget.first!=null and schedule.active.has(budget.first):
		while schedule.active.back()!=budget.first:
			schedule.active.push_front(schedule.active.pop_back())
	for i in dirty.keys():
		var b := models[i]
		b.clashes.budget = null
		# A hole may shed many small pieces while every floor remains.
		# The lab compacts these only following an energetic debris pair.
		# Ground-only contacts in Earth also need individual rest windows.
		_settle_supported(b)
		if b.deck_losses==0 and not b.debris.active.is_empty():
			b.pile.rest.collect(b)
			if b.clashes.pairs==0 and b.debris.frames>150:
				b._compact()
		if not b.busy():
			schedule.active.erase(b)
		if b.busy() and tick%PERIOD!=0:
			dirty.erase(i)
	flush()


func intersect(start: Vector3,end: Vector3) -> Dictionary:
	var possible := []
	for b in models:
		if b.process_mode==Node.PROCESS_MODE_DISABLED:
			continue
		# Keep secondary fragments targetable even far from the foundation.
		if b.debris.active.is_empty() and b.debris.parked.is_empty():
			var box := AABB(b.position+Vector3(-4,-1,-4),Vector3(8,19,8))
			if not box.has_point(start) and box.intersects_segment(start,end)==null:
				continue
		possible.append(b)
	if possible.is_empty():
		return {}
	return Trace.new().cast(possible,start,end)


func impact(hit: Dictionary,ray: Vector3,joules: float) -> int:
	var b: Tower = hit.tower
	var i := models.find(b)
	b.strike_visible(hit,ray,joules)
	hits[i] += 1
	dirty[i] = true
	schedule.wake(b)
	return FIRST+i


func foundations() -> void:
	# Use the same soil sampling as the original houses. The two long
	# load-bearing walls start at slab heights zero, the gables carry no decks.
	for i in models.size():
		var b := models[i]
		if frames[i].replaced:
			continue
		if not b.decks.has(0):
			continue
		for face in 2:
			var wall := b.walls[face]
			if not wall.live:
				continue
			var at := wall.global_transform.translated_local(Vector3(3,0.15,Tower.Slab.D/2))
			if get_parent()._bearing(at,Vector3(6,0.30,Tower.Slab.D)):
				continue
			b._fail(face,"support",0,1)
			dirty[i] = true
			schedule.wake(b)
			break


func disturb(center: Vector3,radius: float) -> void:
	for i in models.size():
		var b := models[i]
		if frames[i].replaced:
			continue
		for j in range(b.debris.parked.size()-1,-1,-1):
			var g: Dictionary = b.debris.parked[j]
			var box: AABB = g.body.global_transform*Tower.Cut.bounds(g.parts)
			if center.distance_to(center.clamp(box.position,box.end))>radius+0.08:
				continue
			b._unload(g)
			b.debris.unpark(j)
			b._monitor(b.debris.active.back())
			dirty[i] = true
		if dirty.has(i):
			b.pile.wake(b)
			schedule.wake(b)


func lift_buried(previous: Dictionary) -> void:
	const Soil = preload("earth_excavation.gd")
	if previous.is_empty():
		return
	for i in models.size():
		var b := models[i]
		if frames[i].replaced:
			continue
		var lift := 0.0
		var buried: Array[RigidBody3D] = []
		for g in b.debris.active+b.debris.parked:
			var box: AABB = g.body.global_transform*Tower.Cut.bounds(g.parts)
			if box.position.y>=-0.015 or not Soil.overlaps_cut(box,previous):
				continue
			lift = maxf(lift,-box.position.y)
			if g.body is RigidBody3D:
				buried.append(g.body)
			else:
				b._unload(g)
				b.debris.unpark(b.debris.parked.find(g))
				b._monitor(b.debris.active.back())
				buried.append(b.debris.active.back().body)
		if buried.is_empty():
			continue
		for body in buried:
			body.position.y += lift+0.02
			body.sleeping = false
		b.pile.wake(b)
		dirty[i] = true
		schedule.wake(b)


func _process(_delta: float) -> void:
	# A single soft budget for all sites, including a late join. One panel
	# is atomic, and physics runs are available before the mesh is drawn.
	var end := Time.get_ticks_usec()+3000
	var empty := 0
	while empty<frames.size():
		var frame := frames[cursor]
		cursor = (cursor+1)%frames.size()
		if frame.pending.is_empty():
			empty += 1
			continue
		empty = 0
		frame.build_one()
		if Time.get_ticks_usec()>=end:
			break


func pending_count() -> int:
	var count := 0
	for frame in frames:
		count += frame.pending.size()
	return count


# A thin chip can keep rolling back and forth in one solver gap. Its spin
# alone does not imply translation. Require a bounded centre, repeated
# reversals and an independently verified static load path before parking.
func _rocking_chip(g: Dictionary,frame: int) -> bool:
	var body: RigidBody3D = g.body
	if g.kg>=8.0 or Tower.Cut.bounds(g.parts).size.length()>=0.4 or g.has("job"):
		return false
	var spin := body.angular_velocity
	if body.linear_velocity.length_squared()>0.36 or spin.length_squared()>144.0:
		g.erase("chip")
		return false
	if not g.has("chip") or frame-g.chip.last!=6 or body.position.distance_squared_to(g.chip.at)>.035*.035:
		g.chip = {"at":body.position,"first":frame,"last":frame,"spin":spin,"changes":0}
		return false
	if spin.dot(g.chip.spin)<-0.01:
		g.chip.changes += 1
	g.chip.spin = spin
	g.chip.last = frame
	return frame-g.chip.first>=120 and g.chip.changes>=5


func _settle_supported(b: Tower) -> void:
	# Contact notifications can disappear when another group gets packed.
	# Recover a resting support with a short physics sweep, never by timeout.
	if b.debris.frames<180 or b.frames%6!=0 or not b.clashes.queue.is_empty():
		return
	for i in range(b.debris.active.size()-1,-1,-1):
		var g: Dictionary = b.debris.active[i]
		var body: RigidBody3D = g.body
		if b.debris.frames>480 and b.frames%600==0 and i<3:
			print("[rubble] residual ",i," kg=",g.kg," p=",body.global_position,
				" v=",body.linear_velocity," spin=",body.angular_velocity," touch=",g.touch," rest=",body.sleeping)
		var start: Transform3D = g.get("earth_rest",body.transform)
		var moving := body.linear_velocity.length_squared()>0.16 or body.angular_velocity.length_squared()>0.25
		var drift := body.position.distance_to(start.origin)>0.035
		var turned := body.quaternion.angle_to(start.basis.get_rotation_quaternion())>0.12
		var rocking := _rocking_chip(g,b.frames)
		if not rocking and (g.has("job") or moving or drift or turned):
			g.erase("earth_rest")
			continue
		if not rocking and (not g.has("earth_rest") or g.earth_since>b.frames):
			g.earth_rest = body.transform
			g.earth_since = b.frames
			continue
		if not rocking and b.frames-g.earth_since<120:
			continue
		b.pile._supports(g)
		var supported: bool = not g.anchors.is_empty()
		for tag in g.supports:
			if b.pile._rooted(tag):
				supported = true
				break
		if not supported:
			if body.sleeping:
				body.sleeping = false
			continue
		if b.decks.has(g.seat):
			b._parked[g.seat] = b._parked.get(g.seat,Vector2.ZERO)+b._shares(body.position.z)*g.kg
		g.prepared = true
		g.erase("chip")
		g.erase("earth_rest")
		b.debris.active.remove_at(i)
		b._watch.remove_at(i)
		b.debris.park(g)
		b.compacted += 1
		if b.debris.active.is_empty():
			b.debris.baked += 1
