extends RefCounted

# Positions are confirmed points in the same metric frame. A cell only selects
# candidates. Never grant interest by cell membership or by worker identity.
const LIMITS := {"player":250.0, "crate":40.0, "container":40.0, "ship":800.0, "building":800.0, "beacon":1500.0, "fixture":20.0}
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


static func _platform(value: Variant) -> bool:
	if not value is Dictionary or value.size() != 17:
		return false
	if value.get("state") not in ["ok","warning","overload","damaged","broken"] or (
			value.get("container") not in ["box","barrel"]):
		return false
	for k in ["units","supports","damage","breaks","repairs","revision"]:
		if not value.get(k) is int or value[k] < 0:
			return false
	for k in ["dead_kg","stored_kg","people_kg","loose_kg","load_n","ground_n","limit_n","link_n","settlement_m"]:
		if typeof(value.get(k)) not in [TYPE_FLOAT,TYPE_INT] or not is_finite(value[k]) or value[k] < 0:
			return false
	return value.supports in [2,4] and value.damage <= 30


# Public shape only. Never accept inventory tokens or arbitrary metadata.
static func _rig(r: Variant) -> bool:
	if not r is Dictionary or r.size() != 4 or not r.get("dims") is Vector3i or (
			not r.get("lean") is int or r.lean not in [-1,0,1] or not r.get("line") is int or
			not r.get("shapes") is Array or r.shapes.size() > 35):
		return false
	var v: Vector3i = r.dims
	var cols := floori(v.x/8.0)
	var rows := floori(v.y/8.0)
	if v.x < 24 or v.x > 56 or v.y < 16 or v.y > 42 or v.z < 16 or v.z > 34 or (
			r.line < 0 or r.line >= cols):
		return false
	for shape in r.shapes:
		if not shape is Array or shape.size() != 4 or not shape[0] is Vector2i or (
				not Rect2i(0,0,cols,rows).has_point(shape[0]) or not shape[1] is String or
				shape[1] not in ["hammer","wrench","scrap","holder","tray"] or
				not shape[2] is bool or not shape[3] is Array):
			return false
		if shape[3].size() != {"tray":2,"holder":1}.get(shape[1],0):
			return false
		for tool in shape[3]:
			if not tool is String or tool not in ["","hammer","wrench"]:
				return false
	return true


static func _chest(c: Variant) -> bool:
	if not c is Dictionary or c.size() != 8 + int(c.has("occupied")) + int(c.has("rig")) or (
			not c.get("id") is int or c.id <= 0):
		return false
	if c.has("rig") and (not _rig(c.rig) or c.get("count") != 0):
		return false
	if not c.get("count") is int or c.count < 0 or c.count > 4 or not c.get("tall") is int or (
			c.tall < 0 or c.tall > 15):
		return false
	var mask = c.get("occupied",(1 << c.count)-1)
	if not mask is int or mask < 0 or mask > 15 or (c.tall & mask) != c.tall:
		return false
	var count := 0
	for i in 4:
		count += (mask >> i) & 1
	if count != c.count:
		return false
	if not c.get("center") is Vector3 or not c.center.is_finite():
		return false
	for field in ["kg","angle","speed"]:
		if not c.get(field) is float or not is_finite(c[field]):
			return false
	return c.kg > 0 and c.angle >= 0 and c.angle <= PI/2 and c.get("mode") in [
		"bare","cart","bolted","closed","lifting","held","prop","falling","cargo","shelf"]


static func _room(r: Variant) -> bool:
	if not r is Dictionary or r.size() != 11 or not r.get("blocks") is PackedInt32Array:
		return false
	for key in ["revision","failed","repairs","falling","groups","fragments","cuts"]:
		if not r.get(key) is int or r[key] < 0:
			return false
	for key in ["mass","force","peak"]:
		if not r.get(key) is float or not is_finite(r[key]) or r[key] < 0:
			return false
	var a: PackedInt32Array = r.blocks
	if a.size() > 630 or a.size()%9 or r.revision < 1:
		return false
	var used := {}
	for i in range(0,a.size(),9):
		var p := Vector3i(a[i],a[i+1],a[i+2])
		if p.x < -3 or p.x > 3 or p.z < -2 or p.z > 2 or p.y < 0 or p.y > 5 or used.has(p):
			return false
		if a[i+3] not in [0,1,2] or a[i+4] < 0 or a[i+4] > 30 or a[i+5] not in [0,5] or (
				a[i+6] < 0 or a[i+7] < 0 or a[i+7] > 550*p.y or a[i+8] < -1 or a[i+8] > r.fragments):
			return false
		used[p] = true
	return true


static func _bricks(r: Variant) -> bool:
	if not r is Dictionary or r.size()!=15 or not r.get("hp") is PackedByteArray or (
			not r.get("poses") is PackedByteArray or not r.get("ball") is Vector3 or
			not r.ball.is_finite() or r.ball.length()>32.0 or r.hp.size()!=320 or r.poses.size()>2560):
		return false
	for k in ["age","revision","phase","preset","direct","lost","crushed","hits","miss","bakes","usec","energy"]:
		if not r.get(k) is int or r[k]<0:
			return false
	var holes: int = r.hp.count(0)
	return r.phase <= 3 and r.preset <= 2 and r.revision>0 and r.poses.size()==8*holes and (
		r.direct<=320 and r.lost<=320 and r.crushed<=320 and r.direct+r.lost+r.crushed==holes)


static func _house(r: Variant) -> bool:
	if not r is Dictionary or r.size()!=23 or not r.get("hp") is PackedByteArray or (
			r.hp.size() not in [560,2404] or not r.get("poses") is PackedVector3Array or
			not r.get("ball") is Vector3 or not r.ball.is_finite() or r.ball.length()>48):
		return false
	for k in ["pierced","secondary","wake","props","phase","revision","age","shots","hits","preset","decks","roofs","direct",
			"lost","crushed","bodies","moving","bakes","packed"]:
		if not r.get(k) is int or r[k]<0:
			return false
	var holes: int = r.hp.count(0)
	if not r.get("taken") is PackedInt32Array or r.taken.size()>holes:
		return false
	var seen := {}
	for id in r.taken:
		if id<0 or id>=r.hp.size() or r.hp[id] or seen.has(id):
			return false
		seen[id] = true
	if r.poses.size()!=(holes-r.taken.size())*2:
		return false
	for v in r.poses:
		if not v.is_finite():
			return false
	return r.phase<=3 and r.preset<=2 and r.revision>0 and r.decks<=(8 if r.hp.size()==560 else 32) and r.roofs<=(16 if r.hp.size()==560 else 48) and (
		r.bodies<=holes and r.moving<=r.bodies and r.hits<=r.shots and r.direct<=holes and
		r.lost<=holes and r.crushed<=holes and r.direct+r.lost+r.crushed==holes)


static func valid_extra(field: String, s: Dictionary) -> bool:
	if field == "house":
		return s.get("model") == "floor" and _house(s.get("house"))
	if field == "bricks":
		return s.get("model") == "floor" and _bricks(s.bricks)
	if field == "room":
		return s.get("model") == "floor" and _room(s.room)
	if field == "chest":
		return s.get("model") == "floor" and _platform(s.get("depot")) and _chest(s.chest)
	if field == "depot":
		return s.get("model") == "floor" and _platform(s.depot)
	if field != "joint" or s.get("model") not in ["door","wall"] or not s.joint is Dictionary:
		return false
	var j: Dictionary = s.joint
	if not j.get("revision") is int or j.revision <= 0:
		return false
	if j.get("wood") == "":
		return j.size() == 2
	if j.get("wood") not in ["pine","oak"] or not j.get("kg") is float or not is_finite(j.kg) or j.kg <= 0:
		return false
	if s.model == "door":
		return j.size() == 7 and j.get("locked") is bool and j.get("angle") is float and (
			j.angle >= 0 and j.angle <= PI/2) and j.get("speed") is float and is_finite(j.speed) and (
			j.get("stop") in ["closed","open","free","blocked"])
	for key in ["com","left","right","x"]:
		if not j.get(key) is float or not is_finite(j[key]):
			return false
	return j.size() == 10 and j.get("fixed") is bool and j.get("stable") is bool and (
		j.get("units") is int and j.units >= 0)


# Explicit public fields only. Owner inventory and private game commands never
# enter the shared stream. A distant landmark carries no precise pose.
static func project(record: Dictionary, distance: float) -> Dictionary:
	var s: Dictionary = record.state
	var lod := "near" if distance <= 50.0 else ("mid" if distance <= 250.0 else "far")
	var out := {"kind":record.kind, "id":s.id, "owner":s.owner, "epoch":s.epoch,
		"seq":s.seq, "lod":lod, "pos":s.pos}
	if record.kind == "player":
		if s.get("chest_held") is int and s.chest_held >= 0:
			out.chest_held = s.chest_held
			if s.get("towing") is bool:
				out.towing = s.towing
		for key in PUBLIC_POSE:
			if s.has(key):
				out[key] = s[key]
	elif lod == "far":
		out.pos = s.pos.snapped(Vector2(10, 10))
	if record.kind == "fixture":
		out.value = s.value
		if s.id == "plant/machine": out.running = s.running
	if record.kind == "beacon":
		out.lit = s.lit
	if record.kind in ["container", "crate", "building", "ship"]:
		for key in PUBLIC_OBJECT:
			if s.has(key):
				out[key] = s[key]
		if record.kind == "building":
			for field in ["depot","joint","chest","room","bricks","house"]:
				if s.has(field) and valid_extra(field,s):
					out[field] = s[field].duplicate()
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
					# Keep an inclusive building edge stable under accumulated
					# double-precision steps. Never add slack to an observer cap.
					var radius: float = record.radius
					if record.kind == "building":
						radius += minf(1e-12, radius*1e-13)
					if distance > minf(cap_m, radius):
						continue
					if sight.is_valid() and not sight.call(origin, pos):
						continue
					out[id] = project(record, distance)
	return out
