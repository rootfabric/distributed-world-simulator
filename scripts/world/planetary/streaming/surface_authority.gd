extends Node3D
## One server-owned instance per body. Positions and velocities are body-fixed,
## in metres and metres/second. Only trusted simulation code assigns the role.
const Worker = preload("surface_worker.gd")
const Body = Worker.Layers.Generator
const Volume = Worker.Volume
const LEAD := 7.0
const NEAR := 45.0
const GRACE_MS := 1800
const TTL_MS := 1500
const MAX_VIEWS := 8
const CHUNK := 16384
const MEMORY_LIMIT := 48 * 1024 * 1024
const SCHEMA := "planet8-5"
var body: Body
var scope := ""
var views := {}
var stats := {"built": 0, "disk": 0, "reuse": 0, "errors": 0, "sent": 0, "stale": 0}
var _profile: Dictionary
var _edits: Dictionary
var _directory := ""
var _workers := [Worker.new(), Worker.new()]
var _cache := {}
var _bytes := 0
var _physics := {}
var _wanted := {}
var _trunk_interest := {}
var _solid := {}
var _serial := 0
var _withdrawn := {}
var _retry := {}
var _base := ""


func setup(profile: Dictionary, directory := "user://planet8-cache") -> bool:
	if body != null:
		return false
	_profile = profile.duplicate(true)
	body = Worker.Layers.create(_profile)
	if body == null:
		return false
	if not directory.is_empty() and DirAccess.make_dir_recursive_absolute(directory) == OK:
		_directory = directory
	if profile.terrain.has("overlay_m") and OS.get_processor_count() >= 8:
		_workers.append(Worker.new())
	_base = SCHEMA + body.profile_key() + FileAccess.get_sha256(preload("../generation/forest.gd").PATH)
	return set_snapshot(Volume.new(body).snapshot())


# Called by the world owner, never by a camera. Replace the immutable snapshot.
func set_snapshot(data: Dictionary) -> bool:
	var check := Volume.new(body)
	if not check.restore(data):
		return false
	var snapshot := check.snapshot()
	var next := (_base + JSON.stringify(snapshot, "", true, true)).sha256_text()
	if next == scope:
		return true
	for id in views.keys():
		release(id)
	scope = next
	_edits = snapshot
	views.clear()
	_cache.clear()
	_bytes = 0
	_retry.clear()
	_wanted.clear()
	_trunk_interest.clear()
	_solid.clear()
	for entry in _physics.values():
		if entry.node != null:
			entry.node.free()
	_physics.clear()
	return true


func floor_at(up: Vector3) -> Vector3:
	return up * (body.radius_m() + body.terrain.height(up))


func predict(position_m: Vector3, velocity: Vector3) -> Dictionary:
	if not position_m.is_finite() or not velocity.is_finite() or position_m.length() < 1 or velocity.length() > 100000:
		return {}
	var up := position_m.normalized()
	var closing := maxf(0, -velocity.dot(up))
	var current := floor_at(up)
	var height := position_m.length() - current.length()
	if height > NEAR + closing * LEAD:
		return {}
	var eta := clampf(height / maxf(closing, 1), 0, LEAD) if closing > 0 else 0.0
	var lead := eta if height > 3 and closing > 0 else 0.0
	var projected := position_m + velocity * lead
	if projected.length() < 1:
		return {}
	var landing := floor_at(projected.normalized())
	if closing > 1 and lead > 0:
		# Correct the initial estimate for changing terrain and spherical curvature.
		var approach := -velocity.dot(landing.normalized())
		if approach > 1:
			lead = clampf(lead + (projected.length() - landing.length()) / approach, 0, LEAD)
			projected = position_m + velocity * lead
			if projected.length() < 1:
				return {}
			landing = floor_at(projected.normalized())
	return {"height": height, "eta": lead, "landing": landing, "current": current}


static func tile_key(cell: Vector3i) -> Vector4i:
	return Vector4i(cell.x, cell.y, cell.z, Worker.TILE)


func _window(target: Vector3, wanted: Dictionary, priority: int) -> Array:
	var centre := Volume.Samples.tile_of(target)
	var keys := []
	for z in range(-1, 2):
		for y in range(-1, 2):
			for x in range(-1, 2):
				var key := tile_key(centre + Vector3i(x, y, z))
				keys.append(key)
				wanted[key] = mini(wanted.get(key, 1000), priority + absi(x) + absi(y) + absi(z))
	return keys


func _page(target: Vector3, wanted: Dictionary, priority: int) -> Vector4i:
	var cell := Body.address(target, Worker.Plants.level(body))
	var overview := Vector4i(cell.x, cell.y, cell.z, Worker.OVERVIEW)
	var grove := Vector4i(cell.x, cell.y, cell.z, Worker.GROVE)
	wanted[overview] = mini(wanted.get(overview, 1000), priority - 6)
	wanted[grove] = mini(wanted.get(grove, 1000), priority + 8)
	return grove


func release(id: String) -> void:
	if views.erase(id):
		_serial += 1
		_withdrawn[id] = _serial
		if _withdrawn.size() > MAX_VIEWS:
			_withdrawn.erase(_withdrawn.keys()[0])


func observe(id: String, player: bool, position_m: Vector3, velocity: Vector3, now: int) -> Dictionary:
	if id.is_empty() or (not views.has(id) and views.size() >= MAX_VIEWS):
		return {}
	var plan := predict(position_m, velocity)
	if plan.is_empty():
		release(id)
		return {}
	_withdrawn.erase(id)
	var wanted := {}
	var priority := 0 if player else 12
	var support := _window(plan.landing, wanted, priority)
	var grove := _page(plan.landing, wanted, priority)
	# Retain current support during lateral motion. Prefetch a second window ahead.
	if plan.height < 10:
		support = _window(plan.current, wanted, priority - 5)
		grove = _page(plan.current, wanted, priority - 5)
		var side := velocity.slide(position_m.normalized())
		if side.length() > 0.5:
			var ahead: Vector3 = plan.current + side.limit_length(8) * 0.5
			var next := floor_at(ahead.normalized())
			_window(next, wanted, priority + 4)
			_page(next, wanted, priority + 4)
	if player:
		support.append(grove)
	return _subscribe(id, player, plan, support, wanted, now)


# Earth MVP flight mode uses its continuous GPU lattice. Request only visible
# height and vegetation pages, without voxel tiles or interaction rights.
# Fold an unfolded page across one cube edge. At a corner the diagonal
# quadrant duplicates the other two faces and does not own a fourth page.
static func fold_page(cell: Vector3i, level: int) -> Vector3i:
	var side := 1 << level
	var u := cell.y < 0 or cell.y >= side
	var v := cell.z < 0 or cell.z >= side
	if not u and not v:
		return cell
	if u and v:
		return Vector3i(-1,-1,-1)
	var index := cell.y if u else cell.z
	var depth := -1-index if index < 0 else index-side
	var edge := depth if cell.x % 2 else side-1-depth
	var axis := ((cell.x >> 1) + (1 if u else 2)) % 3
	return Vector3i(axis*2+int(index<0), cell.z if u else edge, edge if u else cell.y)


func landscape(id: String, eye: Vector3, velocity: Vector3, now: int) -> void:
	if id.is_empty() or (not views.has(id) and views.size() >= MAX_VIEWS):
		return
	if not eye.is_finite() or not velocity.is_finite() or absf(eye.length() - body.radius_m()) > 14000:
		release(id)
		return
	var up := eye.normalized()
	var altitude := eye.length() - floor_at(up).length()
	if altitude > 550 + minf(1500, maxf(0, -velocity.dot(up)) * LEAD):
		release(id)
		return
	var level := Worker.Plants.level(body)
	var cell := Body.address(up, level)
	var wanted := {}
	var drift := velocity.slide(up).limit_length(150)
	for y in range(-3, 4):
		for z in range(-3, 4):
			var neighbour := fold_page(cell + Vector3i(0, y, z), level)
			var n := Body.center(neighbour, level)
			if n == Vector3.ZERO:
				continue
			var cost := 24 * maxi(absi(y), absi(z)) + absi(y) + absi(z)
			if cost > 0:
				cost -= roundi(5 * drift.dot((n - up).normalized()) / 150)
			_page(n, wanted, cost)
	_subscribe(id, false, {}, [], wanted, now)
	# Initial shader compilation can stall the local viewer for several seconds.
	views[id].expires = now + 10000


func _subscribe(id: String, player: bool, plan: Dictionary, support: Array, wanted: Dictionary, now: int) -> Dictionary:
	_withdrawn.erase(id)
	var old: Dictionary = views.get(id, {})
	var session: int = old.get("session", _serial + 1)
	var sent: Dictionary = old.get("sent", {})
	var ack: Dictionary = old.get("ack", {})
	for key in sent.keys():
		if not wanted.has(key):
			sent.erase(key)
			ack.erase(key)
	for key in wanted:
		if not old.get("wanted", {}).has(key) and _cache.has(key):
			stats.reuse += 1
	if old.is_empty() or old.wanted != wanted or old.player != player:
		_serial += 1
		old = {"serial": _serial, "announced": false}
	views[id] = {"session": session, "serial": old.serial, "announced": old.get("announced", false), "player": player, "wanted": wanted, "support": support,
		"expires": now + TTL_MS, "sent": sent, "ack": ack, "plan": plan}
	return plan


func _install_grove(key: Vector4i, now: int) -> void:
	var entry: Dictionary = _cache[key]
	var obstacles: PackedVector4Array = entry.obstacles
	if not _physics.has(key):
		var node := StaticBody3D.new()
		node.position = entry.origin
		node.collision_layer = 2
		add_child(node)
		_physics[key] = {"node": node, "cursor": 0, "expires": now + GRACE_MS, "frame": -1}
	var state: Dictionary = _physics[key]
	for i in range(state.cursor, mini(state.cursor + 12, obstacles.size())):
		var desc := obstacles[i]
		var child := CollisionShape3D.new()
		child.position = Vector3(desc.x, desc.y, desc.z)
		if desc.w > 0:
			var stem := CylinderShape3D.new()
			stem.height = desc.w * 0.63
			stem.radius = desc.w * 0.019
			var up: Vector3 = entry.origin.normalized()
			child.shape = stem
			child.position += up * stem.height / 2
			child.basis = Basis(Quaternion(Vector3.UP, up))
		else:
			var rock := SphereShape3D.new()
			rock.radius = -desc.w / 2
			child.shape = rock
		state.node.add_child(child)
		state.cursor += 1
	if state.cursor == obstacles.size():
		state.frame = Engine.get_physics_frames()


func _install(key: Vector4i, now: int) -> void:
	var faces: PackedVector3Array = _cache[key].faces
	var node: StaticBody3D
	if not faces.is_empty():
		node = StaticBody3D.new()
		var shape := ConcavePolygonShape3D.new()
		shape.backface_collision = true
		shape.set_faces(faces)
		var child := CollisionShape3D.new()
		child.shape = shape
		node.add_child(child)
		node.position = Vector3(key.x, key.y, key.z) * Volume.Samples.TILE
		add_child(node)
	_physics[key] = {"node": node, "expires": now + GRACE_MS, "frame": Engine.get_physics_frames()}


# Keep physical trunks near the character when its spectator camera leaves.
func nearby_trunks(world: Vector3, now: int) -> Array:
	var rows := []
	var level := Worker.Plants.level(body)
	var cell := Body.address(world, level)
	for y in range(-1,2):
		for z in range(-1,2):
			var neighbour := fold_page(cell + Vector3i(0,y,z), level)
			if Body.center(neighbour,level) == Vector3.ZERO:
				continue
			var key := Vector4i(neighbour.x,neighbour.y,neighbour.z,Worker.GROVE)
			_trunk_interest[key] = now + TTL_MS
			if _cache.has(key):
				rows.append(_cache[key].trunks)
	return rows


func tick(now: int, budget_us := 2000) -> void:
	var start := Time.get_ticks_usec()
	_wanted.clear()
	_solid.clear()
	for key in _trunk_interest.keys():
		if _trunk_interest[key] <= now:
			_trunk_interest.erase(key)
		else:
			_wanted[key] = -12
	for id in views.keys():
		var view: Dictionary = views[id]
		if view.expires <= now:
			release(id)
			continue
		for key in view.wanted:
			_wanted[key] = mini(_wanted.get(key, 1000), view.wanted[key])
			if view.player and key.w != Worker.OVERVIEW:
				_solid[key] = true
	for worker: Worker in _workers:
		if worker.collect():
			if worker.scope != scope:
				stats.stale += 1
			elif worker.result.is_empty():
				stats.errors += 1
				_retry[worker.key] = now + 1000
			else:
				var entry: Dictionary = worker.result
				entry.last = now
				entry.cost = entry.bytes.size() + entry.faces.size() * 24
				_cache[worker.key] = entry
				_bytes += entry.cost
				stats["disk" if entry.cached else "built"] += 1
	for key in _retry.keys():
		if _retry[key] <= now:
			_retry.erase(key)
	var best := [1000, 1000, 1000]
	var jobs := [Vector4i(), Vector4i(), Vector4i()]
	var installs := 0
	for key in _wanted:
		if _cache.has(key):
			_cache[key].last = now
			if _solid.has(key) and _physics.get(key, {}).get("frame", -1) < 0 and installs < 3 and Time.get_ticks_usec() - start < budget_us:
				if key.w == Worker.GROVE:
					_install_grove(key, now)
				else:
					_install(key, now)
				installs += 1
		elif not _retry.has(key):
			# Column parity gives disjoint cache slots to the two grove workers.
			var lane := 1 + posmod(key.y, _workers.size()-1) if key.w == Worker.GROVE else 0
			if _wanted[key] < best[lane]:
				jobs[lane] = key
				best[lane] = _wanted[key]
	for lane in _workers.size():
		if _workers[lane].task < 0 and best[lane] < 1000:
			_workers[lane].start(jobs[lane], scope, _profile, _edits, _directory)
	for key in _physics.keys():
		var item: Dictionary = _physics[key]
		if _solid.has(key):
			item.expires = now + GRACE_MS
		elif item.expires <= now and Time.get_ticks_usec() - start < budget_us:
			if item.node != null:
				item.node.free()
			_physics.erase(key)
	if _bytes > MEMORY_LIMIT or _cache.size() > 512:
		var oldest := now + 1
		var victim = null
		for key in _cache:
			if not _wanted.has(key) and _cache[key].last < oldest:
				oldest = _cache[key].last
				victim = key
		if victim != null:
			_bytes -= _cache[victim].cost
			_cache.erase(victim)


func ready_for(id: String) -> bool:
	if not views.has(id) or not views[id].player:
		return false
	for key in views[id].support:
		if not views[id].ack.has(key) or not _physics.has(key) or _physics[key].frame < 0 or Engine.get_physics_frames() <= _physics[key].frame:
			return false
	return true


func _exit_tree() -> void:
	for worker: Worker in _workers:
		worker.stop()


# Run during a physics tick. Streaming completion alone does not imply ground:
# a cave mouth or an excavation may have no solid contact under the target.
func can_land(id: String) -> bool:
	if not ready_for(id) or not is_inside_tree():
		return false
	var view: Dictionary = views[id]
	var target: Vector3 = view.plan.current if view.plan.height < 10 else view.plan.landing
	var up := target.normalized()
	var ray := PhysicsRayQueryParameters3D.create(to_global(target + up), to_global(target - up), 1)
	var hit := get_world_3d().direct_space_state.intersect_ray(ray)
	return not hit.is_empty() and hit.collider.get_parent() == self


# Reliable ordered channel, one bounded fragment per call. Send the interest
# manifest before payloads. Client acknowledgements never confer player status.
func pull(id: String) -> Dictionary:
	if not views.has(id):
		if _withdrawn.has(id):
			var withdrawn: int = _withdrawn[id]
			_withdrawn.erase(id)
			return {"scope": scope, "serial": withdrawn, "keys": []}
		return {}
	var view: Dictionary = views[id]
	if not view.get("announced", false):
		view.announced = true
		return {"scope": scope, "session": view.session, "serial": view.serial, "keys": view.wanted.keys()}
	var best := 1000
	var next = null
	for key in view.wanted:
		if not _cache.has(key) or view.sent.get(key, 0) >= _cache[key].bytes.size():
			continue
		if view.wanted[key] < best:
			best = view.wanted[key]
			next = key
	if next == null:
		return {}
	var bytes: PackedByteArray = _cache[next].bytes
	var start: int = view.sent.get(next, 0)
	var end := mini(start + CHUNK, bytes.size())
	view.sent[next] = end
	stats.sent += end - start
	return {"scope": scope, "serial": view.serial, "key": next, "offset": start,
		"size": bytes.size(), "part": bytes.slice(start, end)}


func acknowledge(id: String, receipt: Dictionary) -> bool:
	if not views.has(id) or receipt.get("scope") != scope:
		return false
	var view: Dictionary = views[id]
	if receipt.get("session") != view.session:
		return false
	var key = receipt.get("key")
	if not view.wanted.has(key) or not _cache.has(key) or view.sent.get(key, 0) != _cache[key].bytes.size():
		return false
	view.ack[key] = true
	return true
