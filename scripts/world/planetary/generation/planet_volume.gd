extends RefCounted
## Local body-fixed window. Distances are metres, edit centres are integer millimetres.
## One worker owns a volume. Neither the tile cache nor natural caves are save data.
const Body = preload("body_generator.gd")
const Caves = preload("cave_layer.gd")
const Geology = preload("geology.gd")
const Net = preload("res://scripts/research/surface_cave/adaptive_mesh.gd")
const REACH := 512.0
const BORDER := 4.0
const MAX_CELLS := 512
const MAX_EDITS := 65536

class Samples extends "res://scripts/research/surface_cave/earth_field.gd":
	var body: Body
	var columns := {}

	func _init() -> void:
		super(false)

	func natural(point: Vector3) -> float:
		if point == Vector3.ZERO:
			return -body.radius_m()
		return point.length() - body.radius_m() - body.terrain.height(point.normalized())

	func column(point: Vector3) -> Dictionary:
		var key := chunk_of(point)
		if not columns.has(key):
			var midpoint := (Vector3(key) + 0.5 * Vector3.ONE) * CHUNK
			columns[key] = body.sample(midpoint).layers.geology
		return columns[key]

	func surface_material(point: Vector3, depth: float) -> String:
		var layer := Geology.stratum(column(point), depth)
		match layer:
			"regolith": return Materials.LOOSE
			"ice": return Materials.SNOW
			"soil", "sand": return Materials.SOIL
		return Materials.BRECCIA if layer.begins_with("fractured_") else Materials.ROCK

	func add_void(point: Vector3) -> void:
		var stamp := Vector4(point.x, point.y, point.z, RADIUS)
		for tile in affected(point):
			if not cuts.has(tile):
				cuts[tile] = PackedVector4Array()
			cuts[tile].append(stamp)


var body: Body
var field: Samples
var revision := 0
var active := {}
var window := AABB()
var _edits := {}
var _identity: String


func _init(generator: Body) -> void:
	body = generator
	_identity = body.profile_key()


## Project the bounding box of all possible cave origins onto each cube face.
## A near-edge point may need more than one face. Bound work before allocating.
func owners(centre: Vector3, extent: float) -> Array:
	var result := []
	var reach := REACH + extent + BORDER
	var size := 1 << body.cave_level()
	for face in 6:
		var axis := face >> 1
		var d := centre[axis] * (1.0 if face % 2 == 0 else -1.0)
		if d + reach <= 0:
			continue
		var lo := Vector2i.ZERO
		var hi := Vector2i.ZERO
		for i in 2:
			var x := centre[(axis + i + 1) % 3]
			var low := (x - reach) / (d + reach if x >= reach else maxf(0.001, d - reach))
			var high := (x + reach) / (d + reach if x <= -reach else maxf(0.001, d - reach))
			lo[i] = floori((clampf(low, -1, 2) + 1.0) * 0.5 * size)
			hi[i] = mini(size - 1, floori((clampf(high, -2, 1) + 1.0) * 0.5 * size))
		if hi.x < lo.x or hi.y < lo.y:
			continue
		if (hi.x - lo.x + 1) * (hi.y - lo.y + 1) + result.size() > MAX_CELLS:
			return []
		for y in range(lo.y, hi.y + 1):
			for x in range(lo.x, hi.x + 1):
				result.append(Vector3i(face, x, y))
	return result


func focus(centre: Vector3, extent := 12.0) -> bool:
	if not centre.is_finite() or not is_finite(extent) or extent < 2 or extent > 64:
		return false
	if centre.length() > 400000000.0 or centre.length() < 1.0:
		return false
	var cells := owners(centre, extent)
	if cells.is_empty():
		return false
	var next := Samples.new()
	next.body = body
	var area := AABB(centre - Vector3.ONE * extent, Vector3.ONE * 2.0 * extent)
	var margin := area.grow(BORDER)
	var caves := {}
	for cell: Vector3i in cells:
		var up := Body.center(cell, body.cave_level())
		var origin := up * (body.radius_m() + body.terrain.height(up))
		if origin.distance_to(origin.clamp(area.position, area.end)) > REACH + BORDER:
			continue
		var cave := Caves.preview(body, cell, body.cave_level())
		if cave.is_empty():
			continue
		var points := _inside(cave, margin)
		if points.is_empty():
			continue
		caves[cave.id] = {"cell": cell, "type": cave.geometry.type, "count": points.size()}
		for point in points:
			next.add_void(point)
	for mm: Vector3 in _edits:
		if margin.has_point(mm * 0.001):
			next.add_cut(mm, {})
	# All-or-nothing swap. Dropping a window also drops stale cuts and sample caches.
	field = next
	active = caves
	window = area
	return true


func _inside(cave: Dictionary, area: AABB) -> PackedVector3Array:
	var frame: Transform3D = cave.body_from_local
	var points := PackedVector3Array()
	for page: Array in cave.geometry.pages.values():
		for mm: Vector3 in page:
			var local := mm * 0.001
			var point := frame * local
			# Never publish a partial cave intersecting protected ground or exceeding the lookup bound.
			if local.length() + 1.0 > REACH or body.terrain.protected_zone(point.normalized(), 1.1):
				return PackedVector3Array()
			if area.has_point(point):
				points.append(point)
	return points


func probe(point: Vector3) -> Dictionary:
	if field == null or not window.has_point(point):
		return {}
	var value := field.distance(point)
	var depth := -field.natural(point)
	var rock := Geology.stratum(field.column(point), depth) if value < 0 else "air"
	return {"density": value, "solid": value < 0, "depth_m": depth, "material": rock}


func dig(point: Vector3) -> Dictionary:
	if field == null or not point.is_finite() or _edits.size() >= MAX_EDITS:
		return {}
	var mm := (point * 1000.0).round()
	var centre := mm * 0.001
	if not window.has_point(centre) or _edits.has(mm) or body.terrain.protected_zone(centre.normalized(), 1.1):
		return {}
	var before := probe(centre)
	if not before.solid:
		return {}
	var dirty := {}
	field.add_cut(mm, dirty)
	_edits[mm] = true
	revision += 1
	return {"revision": revision, "material": before.material, "dirty": dirty.keys()}


func tile(key: Vector3i) -> Dictionary:
	var start := Vector3(key) * Samples.TILE
	if field == null or not window.encloses(AABB(start, Vector3.ONE * Samples.TILE)):
		return {}
	if field._samples.size() > 75000:
		field.clear_cache(true)
	var mesh := Net.new().build(field, key)
	mesh.origin = start
	return mesh


func snapshot() -> Dictionary:
	var edits := []
	for mm: Vector3 in _edits:
		edits.append([int(mm.x), int(mm.y), int(mm.z)])
	return {"schema": 1, "profile": _identity, "revision": revision, "edits_mm": edits}


func save_checked(path: String) -> bool:
	var target := ProjectSettings.globalize_path(path)
	var pending := target + ".pending"
	var text := JSON.stringify(snapshot())
	var file := FileAccess.open(pending, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(text)
	file.flush()
	var ok := file.get_error() == OK
	file.close()
	if not ok or FileAccess.get_file_as_string(pending) != text:
		return false
	# Retain a verified previous generation even on platforms with non-atomic replacement.
	if FileAccess.file_exists(target):
		var previous := FileAccess.get_sha256(target)
		if previous.is_empty() or DirAccess.copy_absolute(target, target + ".bak") != OK:
			return false
		if FileAccess.get_sha256(target + ".bak") != previous:
			return false
	if DirAccess.rename_absolute(pending, target) != OK:
		return false
	return FileAccess.get_file_as_string(target) == text


func restore(data: Dictionary) -> bool:
	if data.get("profile") != _identity or data.get("schema") != 1 or not data.get("edits_mm") is Array:
		return false
	var edits: Array = data.edits_mm
	if edits.size() > MAX_EDITS or data.get("revision") != edits.size():
		return false
	var incoming := {}
	for row in edits:
		if not row is Array or row.size() != 3:
			return false
		for n in row:
			if typeof(n) not in [TYPE_INT, TYPE_FLOAT] or not is_finite(n) or absf(n) > 401000000000.0 or n != floor(n):
				return false
		var mm := Vector3(row[0], row[1], row[2])
		if incoming.has(mm) or mm == Vector3.ZERO or body.terrain.protected_zone(mm.normalized(), 1.1):
			return false
		incoming[mm] = true
	_edits = incoming
	revision = incoming.size()
	field = null
	active.clear()
	window = AABB()
	return true
