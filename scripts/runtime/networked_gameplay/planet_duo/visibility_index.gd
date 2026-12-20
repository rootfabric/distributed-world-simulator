extends RefCounted

# Positions are confirmed points in the same metric frame. A cell only selects
# candidates. Never grant interest by cell membership or by worker identity.
const LIMITS := {"player":250.0, "crate":40.0, "container":40.0, "ship":800.0, "building":800.0, "beacon":1500.0}
const PUBLIC_POSE := ["layout", "domain", "local_pos", "parent", "door_open", "online", "cargo"]
const PUBLIC_OBJECT := ["publisher", "deck", "model", "cell", "turn", "order"]
const MAX_RANGE := 20000.0
var bands := {}
var locations := {}


func remove(id: String) -> void:
	if not locations.has(id):
		return
	var slot: Dictionary = locations[id]
	var grid: Dictionary = bands[slot.width]
	var cell: Dictionary = grid[slot.key]
	cell.erase(id)
	if cell.is_empty():
		grid.erase(slot.key)
	if grid.is_empty():
		bands.erase(slot.width)
	locations.erase(id)


func upsert(state: Dictionary, kind: String, radius_m: float = -1.0) -> void:
	var id: String = state.id
	remove(id)
	if not LIMITS.has(kind) or not state.pos.is_finite():
		return
	var radius: float = LIMITS[kind] if radius_m == -1.0 else radius_m
	if not is_finite(radius) or radius <= 0.0 or radius > MAX_RANGE:
		return
	var width := 32
	while width < radius:
		width *= 2
	var key := Vector2i((Vector2(state.pos) / width).floor())
	var grid: Dictionary = bands.get_or_add(width, {})
	var cell: Dictionary = grid.get_or_add(key, {})
	cell[id] = {"kind":kind, "radius":radius, "state":state.duplicate()}
	locations[id] = {"width":width, "key":key}


# Explicit public fields only. Owner inventory and private game commands never
# enter the shared stream. A distant landmark carries no precise pose.
static func project(record: Dictionary, distance: float) -> Dictionary:
	var s: Dictionary = record.state
	var lod := "near" if distance <= 50.0 else ("mid" if distance <= 250.0 else "far")
	var out := {"kind":record.kind, "id":s.id, "owner":s.owner, "epoch":s.epoch,
		"seq":s.seq, "lod":lod, "pos":s.pos}
	if record.kind == "player":
		for key in PUBLIC_POSE:
			if s.has(key):
				out[key] = s[key]
	elif lod == "far":
		out.pos = s.pos.snapped(Vector2(10, 10))
	if record.kind == "beacon":
		out.lit = s.lit
	if record.kind in ["container", "crate", "building", "ship"]:
		for key in PUBLIC_OBJECT:
			if s.has(key):
				out[key] = s[key]
	return out


func query(origin: Vector2, observer: String, cap_m := MAX_RANGE, sight := Callable(),
		allowed: Variant = null) -> Dictionary:
	var out := {}
	if not origin.is_finite() or not is_finite(cap_m) or cap_m <= 0:
		return out
	for width in bands:
		var grid: Dictionary = bands[width]
		var center := Vector2i((origin / int(width)).floor())
		for x in range(center.x - 1, center.x + 2):
			for y in range(center.y - 1, center.y + 2):
				var cell: Dictionary = grid.get(Vector2i(x, y), {})
				for id in cell:
					if id == observer or (allowed != null and not allowed.has(id)):
						continue
					var record: Dictionary = cell[id]
					var pos: Vector2 = record.state.pos
					var distance := origin.distance_to(pos)
					if distance > minf(cap_m, record.radius):
						continue
					if sight.is_valid() and not sight.call(origin, pos):
						continue
					out[id] = project(record, distance)
	return out
