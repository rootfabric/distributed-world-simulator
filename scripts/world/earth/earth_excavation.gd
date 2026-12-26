extends RefCounted

const Field = preload("res://scripts/research/surface_cave/earth_field.gd")
const SurfaceNet = preload("res://scripts/research/surface_cave/adaptive_mesh.gd")
const Pages = preload("res://scripts/world/earth/earth_voxel_pages.gd")
const INTERVAL := 650
const REACH := 3.4
signal rebuilt(tiles: Dictionary)
signal excavated(center: Vector3, radius: float)
const Hill = preload("hill/hill_field.gd")
var field := Field.new()
var hill: Hill
var hill_hash := ""


func install_hill(source: Hill) -> void:
	hill = source
	field.hill = source
	var dirty := {}
	for x in range(Hill.LOW.x,Hill.HIGH.x):
		for z in range(Hill.LOW.z,Hill.HIGH.z):
			# Keep all columns crossing the pad and the crown, including
			# empty floor cells which replace the original flat collider.
			var crown := x > Hill.LOW.x and x < Hill.HIGH.x-1 and z > Hill.LOW.z and z < Hill.HIGH.z-1
			for y in range(-1,6 if crown else 1):
				dirty[Vector3i(x,y,z)] = true
	for q in source.changes:
		source._mark(q,dirty)
	_rebuild(dirty)


func update_hill(source: Hill, dirty: Dictionary) -> void:
	hill = source
	field.hill = source
	_rebuild(dirty)


func is_hill_tile(k: Vector3i) -> bool:
	return hill != null and k.x >= Hill.LOW.x and k.x < Hill.HIGH.x \
		and k.z >= Hill.LOW.z and k.z < Hill.HIGH.z and k.y >= Hill.LOW.y and k.y < Hill.HIGH.y

var map = field.map
var store := Pages.new()
var sample_region: Callable
var revision := 0
var tiles := {}
var active_cuts := 0
var rigid_items := false
var item_line_clear: Callable
var item_poses := {}
var item_status := {}
var fixture_damage := {}
var item_obstacles := []
var timber_obstacles := []

# The chart inverse can put a tree base 5e-10 m above zero. Such floats
# drift across repeated JSON projection. Even a half-circumference in
# micrometres fits within the exact integer range of the V2 JSON transport.
const TIMBER_SCALE := 1000000.0


static func encode_timber(box: AABB) -> Array:
	var p := box.position * TIMBER_SCALE
	var s := box.size * TIMBER_SCALE
	return [roundi(p.x),roundi(p.y),roundi(p.z),roundi(s.x),roundi(s.y),roundi(s.z)]


static func decode_timber(row: Array) -> AABB:
	return AABB(Vector3(row[0],row[1],row[2])/TIMBER_SCALE,Vector3(row[3],row[4],row[5])/TIMBER_SCALE)


func update_item_obstacles(rows: Dictionary, poses: Dictionary) -> void:
	const Materials = preload("earth_item_materials.gd")
	item_obstacles.clear()
	for id in rows:
		var key: String = rows[id].get("key","")
		if not Materials.SIMPLE.has(key) and not Materials.Grips.PROFILES.has(key):
			continue
		var size := Materials.bounds(key)
		var pose: Transform3D = poses[id]
		var box := pose * AABB(-size*0.5,size)
		box.position -= Vector3(0.25,0,0.25)
		box.size += Vector3(0.5,0,0.5)
		item_obstacles.append(box)


func receive_objects(rows: Dictionary) -> void:
	var poses := {}
	for id in rows:
		var row: Dictionary = rows[id]
		var p: Array = row.mm
		var q: Array = row.q
		if p.size() != 3 or q.size() != 4:
			return
		var rotation := Quaternion(q[0],q[1],q[2],q[3]).normalized()
		poses[id] = Transform3D(Basis(rotation),Vector3(p[0],p[1],p[2])*0.001)
	rigid_items = true
	item_poses = poses
	item_status = rows
	update_item_obstacles(rows,poses)

var _digests := {}
var _last_serial := {}
var _last_ms := {}
var last := {}
var checksum := ""
var _pending := {}
var _pending_revision := -1


const Relief = preload("earth_relief.gd")
signal surface_changed(profile: Relief)
var _folder := ""
var _incoming_surface := ""


func _path(key: String, folder: String = _folder) -> String:
	if folder.is_empty() or key == "base 0":
		return folder
	return folder + ".surface-v2-" + key.replace(" ", "-")


func _open_pages(pages: Pages, key: String) -> bool:
	return pages.open(_path(key))


func _set_surface(key: String) -> void:
	map.relief = Relief.new(key)
	map.prepare_overlay()
	field.clear_cache(true)


func switch_surface(key: String) -> String:
	if not Relief.valid(key):
		return "INVALID"
	if key == map.relief.key:
		return ""
	var candidate := Pages.new()
	if not _open_pages(candidate,key):
		return "STORE"
	if store.pad_edited or candidate.pad_edited:
		return "PAD_EDITED"
	store = candidate
	_set_surface(key)
	_replace({}, store.revision)
	surface_changed.emit(map.relief)
	return ""


func open(folder: String, key: String = Relief.DEFAULT) -> bool:
	_folder = folder
	if not Relief.valid(key) or not _open_pages(store,key):
		return false
	_set_surface(key)
	revision = store.revision
	return true


# Consult the previous sparse field so filling a distant shaft cannot
# disturb imperfect contacts in an unrelated pile on flat ground.
static func overlaps_cut(bounds: AABB, previous: Dictionary) -> bool:
	var lo := Field.tile_of(bounds.position)
	var hi := Field.tile_of(bounds.end)
	for x in range(lo.x,hi.x+1):
		for y in range(lo.y,hi.y+1):
			for z in range(lo.z,hi.z+1):
				for cut: Vector4 in previous.get(Vector3i(x,y,z),[]):
					var p := Vector3(cut.x,cut.y,cut.z)
					if p.distance_squared_to(p.clamp(bounds.position,bounds.end)) <= cut.w*cut.w:
						return true
	return false


func reset_terrain() -> bool:
	if not store.reset():
		return false
	_pending.clear()
	_pending_revision = -1
	_replace({},0)
	return true


func surface_ready() -> bool:
	return _pending_revision < 0


func near(p: Vector3) -> bool:
	return (hill != null and hill.lunar) or field.near(p)


func distance(p: Vector3) -> float:
	return field.distance(p)


func trace(origin: Vector3, direction: Vector3, length_m: float) -> Vector3:
	var low := 0.0
	for i in range(1,ceili(length_m / 0.10)+1):
		var high := minf(i * 0.10, length_m)
		if distance(origin + direction*high) <= 0.0:
			for j in 10:
				var mid := (low + high) * 0.5
				if distance(origin + direction*mid) > 0.0:
					low = mid
				else:
					high = mid
			return origin + direction*high
		low = high
	return Vector3.INF


func height(x: float, z: float, at_y := 0.0) -> float:
	var up: Vector3 = map.basis(x,z).y
	var surface: Vector3 = map.point(x,0.0,z)
	var origin := surface + up * (at_y + 0.25)
	if not near(origin):
		return 0.0
	# A local floor probe, not a height map from sea level. The same XZ
	# coordinate may have multiple floors separated by solid ceilings.
	var hit := trace(origin,-up,4.0)
	return snappedf((hit-surface).dot(up),0.001) if hit.is_finite() else at_y


func _rebuild(dirty: Dictionary) -> void:
	if hill != null:
		hill.planet_cuts = field.cuts
	field.clear_cache()
	var updated := {}
	for key in dirty:
		var local := is_hill_tile(key)
		if not local and not field.cuts.has(key):
			tiles.erase(key)
			_digests.erase(key)
			updated[key] = {}
			continue
		var data := SurfaceNet.new().build(field,key)
		if local:
			data.hill = hill.revision
		tiles[key] = data
		updated[key] = data
		var digest := HashingContext.new()
		digest.start(HashingContext.HASH_SHA256)
		digest.update(str(key).to_utf8_buffer())
		if not data.indices.is_empty():
			digest.update(data.vertices.to_byte_array())
			digest.update(data.indices.to_byte_array())
			digest.update(data.colors.to_byte_array())
		_digests[key] = digest.finish().hex_encode()
	field.clear_cache()
	var keys := _digests.keys()
	keys.sort()
	var hashes := PackedStringArray()
	var local_hashes := PackedStringArray()
	for key in keys:
		if is_hill_tile(key) and not tiles[key].indices.is_empty():
			local_hashes.append(_digests[key])
		if field.cuts.has(key):
			hashes.append(_digests[key])
	hill_hash = "".join(local_hashes).sha256_text() if not local_hashes.is_empty() else ""
	checksum = "".join(hashes).sha256_text() if not hashes.is_empty() else ""
	rebuilt.emit(updated)


func _replace(pages: Dictionary, version: int) -> void:
	var dirty := {}
	for key in field.cuts:
		dirty[key] = true
	active_cuts = 0
	field.pages = {}
	field.cuts = {}
	for points in pages.values():
		active_cuts += points.size()
		for mm in points:
			field.add_cut(mm, dirty)
	revision = version
	last = {}
	_rebuild(dirty)


func focus(points: Array) -> String:
	var change := store.window(points,field.pages)
	if change.has("error"):
		return "error"
	if change.has("pages"):
		_replace(change.pages,store.revision)
		return "changed"
	return ""


func join_frames() -> Array:
	# Bound individual reliable frames independently of the age of a world.
	var frames := [{"mode":"begin", "revision":revision, "surface":map.relief.key}]
	for key: Vector3i in field.pages:
		var points: Array = field.pages[key]
		for start in range(0,points.size(),512):
			var data := Pages.encode(key,points.slice(start,start+512))
			frames.append({"mode":"page","revision":revision,"chunk":[key.x,key.y,key.z],
				"data":Marshalls.raw_to_base64(data)})
	frames.append({"mode":"end","revision":revision})
	return frames


func dig(actor: String, row: Dictionary, pitch: float, serial: int) -> Dictionary:
	var now := Time.get_ticks_msec()
	var session: String = row.transport_session_id
	if serial <= int(_last_serial.get(session, 0)):
		return {}
	_last_serial[session] = serial
	if now - int(_last_ms.get(actor, -1000)) < INTERVAL - 60:
		return {}
	_last_ms[actor] = now
	var p: Dictionary = row.position
	var feet: Vector3 = map.point(p.x,p.y,p.z)
	var basis: Basis = map.basis(p.x,p.z)
	var eye := feet + basis.y*1.55
	var forward := basis * Basis(Vector3.UP, row.orientation_yaw) * Basis(Vector3.RIGHT,pitch) * Vector3.FORWARD
	if pitch <= -1.03:
		forward = -basis.y
	var hit := trace(eye,forward,REACH)
	if not hit.is_finite():
		return {"reject":"AIM_DOWN"}
	# Only remove material at the point of impact. Never reopen a column
	# towards the surface when the player is already below ground.
	var mm := ((hit - forward * 0.42) * 1000.0).round()
	var removed: Dictionary = sample_region.call(mm,actor,revision) if sample_region.is_valid() else field.removed(mm * 0.001)
	if removed.has("error"):
		return {"reject":"SAVE_FAILED"}
	if removed.is_empty():
		return {"reject":"TOO_FAR"}
	var key := Pages.key_for(mm)
	var packet := {"mode":"cut","revision":revision+1, "actor":actor, "serial":serial,
		"chunk":[key.x,key.y,key.z], "data":Marshalls.raw_to_base64(Pages.encode(key,[mm])),
		"removed":removed,"depth_mm":roundi(-map.inverse(hit + forward*0.58).y*1000.0)}
	if not store.append(mm):
		return {"reject":"SAVE_FAILED"}
	if not receive(packet):
		return {"reject":"INVALID_EDIT"}
	return packet


func receive(packet: Dictionary) -> bool:
	var mode: String = packet.get("mode","")
	var version := int(packet.get("revision",-1))
	if version < 0:
		return false
	if mode == "begin":
		var key: String = packet.get("surface", Relief.DEFAULT)
		if not Relief.valid(key):
			return false
		_incoming_surface = key
		_pending = {}
		_pending_revision = version
		return true
	if mode == "end":
		if version != _pending_revision:
			return false
		var changed: bool = map.relief.key != _incoming_surface
		if changed:
			_set_surface(_incoming_surface)
		_replace(_pending,version)
		if changed:
			surface_changed.emit(map.relief)
		_pending = {}
		_pending_revision = -1
		return true
	if mode == "page":
		if _pending_revision != version:
			return false
	elif mode != "cut" or version != revision + 1 or _pending_revision >= 0:
		return false
	var xyz: Array = packet.get("chunk",[])
	if xyz.size() != 3:
		return false
	var key := Vector3i(int(xyz[0]),int(xyz[1]),int(xyz[2]))
	var raw := Marshalls.base64_to_raw(packet.get("data",""))
	if raw.size() > 512 * Pages.RECORD:
		return false
	var points := Pages.decode(key,raw)
	if points.is_empty():
		return false
	if mode == "page":
		if not _pending.has(key):
			_pending[key] = []
		_pending[key].append_array(points)
		return true
	if points.size() != 1 or not packet.has_all(["actor","removed","depth_mm"]):
		return false
	var dirty := {}
	field.add_cut(points[0],dirty)
	active_cuts += 1
	revision = version
	var at: Vector3 = map.inverse(points[0]*0.001)
	last = {"revision":revision,"actor":packet.actor,"removed":packet.removed,
		"x":at.x,"z":at.z,"depth_m":packet.depth_mm * 0.001,"chunk":xyz}
	_rebuild(dirty)
	excavated.emit(points[0]*0.001,Field.RADIUS)
	return true
