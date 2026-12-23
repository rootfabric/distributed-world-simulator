extends RefCounted
## Body-fixed 25 cm lattice. The Y offset keeps the laboratory's column
## bounds below the pad. Terrain, movement and the roof solver sample it alike.
const Materials = preload("res://scripts/research/surface_cave/material_catalog.gd")
const Support = preload("roof_compiler.gd")
const Fragments = preload("fragment_compiler.gd")
const Avalanche = preload("avalanche.gd")
const Ram = preload("compaction.gd")
const Shape = preload("res://scripts/simulation/matter/mutation/matter_swept_shape.gd")
const FINE := 0.25
const CELL_VOLUME := 1.0/64
const ORIGIN := Vector3(0,-10,0)
const SHIFT := Vector3i(0,40,0)
const SPAWN := Vector3(-5,0,0)
const REACH := 3.4
const REACH_EPS := 0.001
const BRUSH := 0.82
# Only the impact selects the owner. Reserve a full 2 m mesh tile
# for the displaced brush, its distance band and shared net vertices.
const LOW := Vector3i(-27,-4,-18)
const HIGH := Vector3i(-4,8,-3)
const PATCH := AABB(Vector3(LOW)*2.0,Vector3(HIGH-LOW)*2.0)
const AREA := AABB(Vector3(LOW+Vector3i.ONE)*2.0,Vector3(HIGH-LOW-2*Vector3i.ONE)*2.0)
const MIN_Y := int((LOW.y * 2.0 - ORIGIN.y + 0.5) / FINE)
const MAX_Y := int((HIGH.y * 2.0 - ORIGIN.y - 0.5) / FINE)
const TITLES := ["Колонна","Консоль","Тонкий свод","Слои","Насыпь","Две опоры"]
const CENTERS := [-16,-22,-28,-34,-40,-46]
const NAMES := ["Подкопайте основание","Ударьте снизу","Проверьте прогиб","Вскройте жилу","Уплотните грунт","Снимайте по одной"]
var lunar := false
var gravity := 9.81
var revision := 0
var stock := 0
var inventory := {}
var palette := Materials.TYPES.keys()
var profiles := Materials.mechanics()
var changes := {}
var placed := {}
var packing := {}
var cracks := {}
var flex := {}
var blocks := {}
var accounts := {}
var receipt := {}
var _heights := {}
var planet_cuts := {}


static func room(x: float) -> int:
	return clampi(roundi((-16.0-x)/6.0), 0, 5)


static func contains(p: Vector3) -> bool:
	return PATCH.has_point(p)


# Movement uses the same centres as the rigid hulls. Allow a trapped
# character to step out when the pile settles over their previous position.
func clearance(feet: Vector3) -> float:
	var closest := 0.32
	for b in blocks.values():
		var pose: Transform3D = b.pose
		if pose.origin.distance_squared_to(feet) > 16.0:
			continue
		for cell in b.cells:
			var p: Vector3 = pose * (Vector3(cell)*FINE - b.center)
			var dy := clampf(p.y-feet.y,0.26,1.52)
			closest = minf(closest,p.distance_to(feet + Vector3.UP*dy))
	return closest


# Project each occupied cell separately so openings in a fractured assembly
# stay open. Use the same horizontal player padding as the building frames.
func append_obstacles(bounds: AABB, boxes: Array[AABB]) -> void:
	var half := Vector3.ONE * (FINE * 0.5)
	var padding := Vector3(0.25, 0, 0.25)
	for b in blocks.values():
		var pose: Transform3D = b.pose
		var extent := (pose * AABB(-half, half * 2)).size * 0.5 + padding
		for cell in b.cells:
			var center: Vector3 = pose * (Vector3(cell) * FINE - b.center)
			var box := AABB(center - extent, extent * 2)
			if bounds.intersects(box):
				boxes.append(box)


func _inside(q: Vector3i, margin: float) -> bool:
	var p := ORIGIN + Vector3(q)*FINE
	return p.x >= PATCH.position.x+margin and p.x <= PATCH.end.x-margin \
		and p.z >= PATCH.position.z+margin and p.z <= PATCH.end.z-margin


static func _bounded(v: float) -> float:
	return clampf(v,-0.5,-0.004) if v < 0 else clampf(v,0.004,0.5)


func height_at(x: float, z: float) -> float:
	var k := Vector2(x,z)
	if _heights.has(k):
		return _heights[k]
	var edge := minf(x+50,-12-x)
	var rim := minf(minf(edge*1.85,z+32),-10-z)
	rim += smoothstep(0.0,1.2,rim) * (0.28*sin(x*1.53+z*0.94) + 0.19*cos(z*2.1-x))
	var ridge := 9.3 + sin(x*0.45+z*0.23) + 0.55*cos(z*0.91) + 0.2*sin(x*1.8-z)
	var h := minf(ridge, maxf(0.0,rim)*1.95) * smoothstep(0.0,1.5,rim)
	_heights[k] = h
	return h


func base(q: Vector3i) -> float:
	var p := ORIGIN + Vector3(q)*FINE
	var h := height_at(p.x,p.z)
	if h <= 0.0 or p.y < 0.0:
		return p.y + 0.00001
	if q.y == 40:
		return -0.004
	var i := room(p.x)
	var x: float = absf(p.x-CENTERS[i])
	var z := absf(p.z+17)
	# Six open adits. Leave a clear gap above the instrumented spans.
	var vault := 4.55 - 0.19*x*x + 0.12*sin(p.x*3.0+p.z*2.3)
	var tunnel := maxf(x-2.36,maxf(-21.1-p.z,p.y-vault))
	var d := maxf(p.y-h,minf(p.y+0.00001,-tunnel))
	if i == 2 and x < 2.36 and z < 1.36:
		d = p.y + 0.00001
	return _bounded(d)


func seed() -> void:
	# Authored geology and solid faces only. Failure is always load driven.
	for i in CENTERS.size():
		for x in range(-9,10):
			for z in range(-5,6):
				for y in range(1,13):
					var id := ""
					if i == 4:
						if y <= 3 and absi(x) < 7 and absi(z) < 5:
							id = Materials.SOIL
					elif i == 1:
						if x <= 4 and absi(z) <= 3 and y in [10,11,12]:
							id = Materials.ROCK
					elif i == 2:
						if y == 10:
							id = Materials.ROCK
					else:
						if absi(x) <= 5 and absi(z) <= 4 and y in [10,11]:
							id = Materials.ROCK
							if i == 3 and y == 10:
								id = Materials.COAL if x < 0 else Materials.IRON
						if absi(x) > 5 and z == 0 and y == 10:
							id = Materials.ROCK
						var foot := absi(absi(x)-4) if i == 5 else absi(x)
						if foot <= 1 and absi(z) <= 1 and y <= 9:
							id = Materials.ROCK
					if not id.is_empty():
						if lunar:
							match id:
								Materials.SOIL: id = Materials.LOOSE
								Materials.COAL: id = Materials.HARD
								Materials.IRON: id = Materials.BRECCIA
						var q := Vector3i(CENTERS[i]*4+x,40+y,-68+z)
						placed[q] = id
						changes[q] = -0.125


# Existing Earth cuts can straddle the apron. Use their empty space in
# brush accounting and support queries as well as in the surface mesh.
func planet_void(q: Vector3i) -> float:
	var k := q - SHIFT
	var tile := Vector3i(k.x >> 3,k.y >> 3,k.z >> 3)
	if not planet_cuts.has(tile):
		return -INF
	var p := Vector3(k)*FINE
	var d := -INF
	for sphere: Vector4 in planet_cuts[tile]:
		d = maxf(d,sphere.w - p.distance_to(Vector3(sphere.x,sphere.y,sphere.z)))
	return d


func local_value(q: Vector3i) -> float:
	return changes[q] if changes.has(q) else base(q)


func fine_value(q: Vector3i) -> float:
	var d := local_value(q)
	if not planet_cuts.is_empty():
		d = maxf(d,planet_void(q))
	return d


func material_at(q: Vector3i) -> String:
	if placed.has(q):
		return placed[q]
	var p := ORIGIN + Vector3(q)*FINE
	var depth := height_at(p.x,p.z)-p.y
	if lunar:
		# The open adits have a regolith bed of their own below the vault.
		if p.y <= 0. and p.z >= -21.1 and absf(p.x-CENTERS[room(p.x)]) < 2.36:
			depth = -p.y
		if depth < .5:
			return Materials.LOOSE
		if depth < 1.75:
			return Materials.HARD
		if depth < 3.5 or (room(p.x) == 3 and p.y < 2.5):
			return Materials.BRECCIA
		return Materials.ROCK
	if depth < 0.55:
		return Materials.SNOW if p.y > 9.6 else Materials.SOIL
	if room(p.x) == 3:
		if p.y > 2.5 and p.y < 3.1:
			return Materials.GOLD
		if p.y > 1.1 and p.y < 1.7:
			return Materials.SILVER
	return Materials.ROCK


func _mark(q: Vector3i, dirty = null) -> void:
	if dirty == null:
		return
	var p := q - SHIFT
	for x in range((p.x-2)>>3, ((p.x+2)>>3)+1):
		for y in range((p.y-2)>>3, ((p.y+2)>>3)+1):
			for z in range((p.z-2)>>3, ((p.z+2)>>3)+1):
				dirty[Vector3i(x,y,z)] = true


static func near_player(pos: Vector3, feet: Vector3) -> bool:
	var nearest := feet + Vector3.UP * clampf(pos.y - feet.y, 0.34, 1.46)
	return nearest.distance_squared_to(pos) < (0.34 + FINE * sqrt(3.0)) ** 2


# A solid site stores one material and can carry extra mass after packing.
# Sign changes are the only paid changes. Exhaustion never creates free fill.
func edit(hit: Vector3, normal: Vector3, feet: Vector3, fill: bool, added := PackedVector3Array(), selected := "") -> Dictionary:
	if not hit.is_finite() or not feet.is_finite() or not normal.is_normalized() \
			or (feet + Vector3.UP * 1.55).distance_to(hit) > REACH + REACH_EPS:
		return {"error": "Вне досягаемости"}
	if fill and stock == 0:
		return {"error": "Сначала добудьте грунт"}
	if fill and selected != "" and not inventory.has(selected):
		return {"error": "Выбранный материал закончился"}
	var supply := [selected] if selected != "" else palette
	var cursor := 0
	var transferred := {}
	var dense := {}
	var center := hit + normal * (0.18 if fill else -0.18)
	var shape := {"kind": "SPHERE", "radius_m": BRUSH,
		"start_position_m": [center.x, center.y, center.z],
		"end_position_m": [center.x, center.y, center.z]}
	var grid := Vector3i(((center - ORIGIN) / FINE).round())
	var candidates := []
	var band := []
	# Update distances on both sides of the brush. Only changing signs leaves
	# stale near-zero values on previous cuts and creates spikes at the join.
	var extent := ceili((BRUSH + FINE) / FINE)
	for dz in range(-extent, extent + 1):
		for dy in range(-extent, extent + 1):
			for dx in range(-extent, extent + 1):
				var v := grid + Vector3i(dx, dy, dz)
				var pos := ORIGIN + Vector3(v) * FINE
				var d := Shape.signed_distance_validated(shape, pos)
				if d >= FINE:
					continue
				if v.y < MIN_Y or v.y > MAX_Y or not _inside(v, 0.5):
					if d >= 0.0:
						continue
					return {"error": "Граница участка"}
				if not planet_cuts.is_empty() and planet_void(v) >= 0.0:
					continue
				var old := local_value(v)
				var updated := _bounded(minf(old, d) if fill else maxf(old, -d))
				if d == 0.0 or updated == old:
					continue
				var changes_sign := (updated < 0.0) != (old < 0.0)
				if Vector2(pos.x - SPAWN.x, pos.z - SPAWN.z).length() < 1.25:
					if not changes_sign:
						continue
					return {"error": "Оставьте место для возврата ко входу"}
				if fill:
					# A tetrahedron can reach one grid diagonal past its edited node.
					if near_player(pos, feet):
						if not changes_sign:
							continue
						return {"error": "Отойдите от места засыпки"}
				if changes_sign:
					candidates.append({"v": v, "value": updated, "distance": pos.distance_squared_to(hit)})
				else:
					band.append({"v": v, "value": updated})
	if candidates.is_empty():
		return {"error": "Сместите прицел"}
	if fill:
		candidates.sort_custom(func(a, b): return a.distance < b.distance)
	var tiles := {}
	var changed := 0
	var disturbed := {}
	for point in candidates:
		if fill and stock == 0:
			break
		var v: Vector3i = point.v
		if fill and not _touches_solid(v):
			continue
		var id: String
		var units := 1
		if fill:
			while cursor < supply.size() and not inventory.has(supply[cursor]):
				cursor += 1
			if cursor == supply.size():
				break
			id = supply[cursor]
			placed[v] = id
			added.append(ORIGIN + Vector3(v) * FINE)
		else:
			id = material_at(v)
			placed.erase(v)
			if packing.has(v):
				units = packing[v]
				dense[id] = dense.get(id, 0) + units
				packing.erase(v)
		transferred[id] = transferred.get(id, 0) + units
		inventory[id] = inventory.get(id, 0) + (-1 if fill else units)
		if inventory[id] == 0:
			inventory.erase(id)
		cracks.erase(v)
		flex.erase(v)
		disturbed[v] = changes.get(v)
		changes[v] = point.value
		stock += -1 if fill else units
		changed += 1
	if changed == 0:
		return {"error": "Нужна опора для грунта"}
	var support := Support.new().compile_edit(self, disturbed) if not fill else {}
	var motion := resolve_motion(support, disturbed, fill, feet, tiles, added)
	for v in disturbed:
		if changes.has(v):
			_mark(v, tiles)
	# A displaced deposit must not smooth the wall at its release point.
	if changed == candidates.size() and (not fill or motion.paths.is_empty()):
		for point in band:
			# Never reintroduce a fractured site or erase a landing when
			# smoothing the unaffected part of the cut.
			if (fine_value(point.v) < 0) != (point.value < 0):
				continue
			if fill:
				added.append(ORIGIN + Vector3(point.v) * FINE)
			changes[point.v] = point.value
			_mark(point.v, tiles)
	revision += 1
	var mining := Materials.excavation({} if fill else transferred, CELL_VOLUME, profiles, dense)
	return {"changed": changed, "tiles": tiles.keys(), "revision": revision,
		"mining": mining, "motion": motion, "support": support,
		"materials": transferred, "batch": Materials.batch(transferred, CELL_VOLUME, revision, fill)}


func mine_block(key: String) -> Dictionary:
	if not blocks.has(key):
		return {"error": "Глыба уже убрана"}
	var b: Dictionary = blocks[key]
	var counts := {b.id: b.units}
	blocks.erase(key)
	stock += b.units
	inventory[b.id] = inventory.get(b.id, 0) + b.units
	revision += 1
	return {"changed": b.cells.size(), "revision": revision, "tiles": [],
		"mining": Materials.excavation(counts, CELL_VOLUME, profiles, {b.id: b.dense}),
		"motion": {"paths": [], "duration_s": 0.0}, "support": {},
		"materials": counts, "batch": Materials.batch(counts, CELL_VOLUME, revision, false)}


func resolve_motion(support: Dictionary, disturbed: Dictionary, fill: bool, feet: Vector3,
		tiles: Dictionary, added: PackedVector3Array) -> Dictionary:
	for q in support.get("offset", {}):
		var offset: float = support.offset[q]
		if gravity < 0.01 or absf(offset) > 0.0005 or flex.has(q) or support.damage.has(q):
			flex[q] = offset
			_mark(q, tiles)
	cracks.merge(support.get("damage", {}), true)
	var grains := Fragments.detach(self, support, tiles, disturbed)
	return Avalanche.new().settle(self, disturbed, fill, feet, tiles, added, grains)


# Retest previously flexed spans on changing the local load. This is an
# event, not a fatigue tick each frame. Only the current window is active.
func reload_spans(feet: Vector3) -> Dictionary:
	var openings := {}
	for q in flex:
		if _inside(q, 1.0) and fine_value(q) < 0 and fine_value(q + Vector3i.DOWN) >= 0:
			openings[q + Vector3i.DOWN] = null
	var support := Support.new().compile_edit(self, openings)
	var tiles := {}
	var motion := resolve_motion(support, {}, false, feet, tiles, PackedVector3Array())
	revision += 1
	return {"changed": 0, "reload": true, "revision": revision, "tiles": tiles.keys(),
		"mining": {"duration_s": 0.0, "hardness_pa": 0.0}, "motion": motion,
		"materials": {}, "support": support}


func strike(hit: Vector3, normal: Vector3, feet: Vector3) -> Dictionary:
	if not hit.is_finite() or not normal.is_normalized() or (feet + Vector3.UP*1.55).distance_to(hit) > REACH + REACH_EPS:
		return {"error": "Вне досягаемости"}
	var q := Vector3i(((hit - normal * FINE * 0.55 - ORIGIN) / FINE).round())
	if not _inside(q, 1.0) or fine_value(q) >= 0:
		return {"error": "Наведите на нижнюю грань свода"}
	# A point blow also needs neighbours when a large roof falls back
	# to the local reduction. Only include exposed columns of this soffit.
	var face := {}
	for x in range(-2, 3):
		for z in range(-2, 3):
			var p := q + Vector3i(x, -1, z)
			if fine_value(p) >= 0:
				face[p] = null
	var support := Support.new().compile_edit(self, face, q)
	if not support.offset.has(q) and not support.failed.has(q):
		return {"error": "Нужен нависающий участок свода"}
	var tiles := {}
	var motion := resolve_motion(support, {}, false, feet, tiles, PackedVector3Array())
	revision += 1
	return {"changed": 0, "impact": true, "revision": revision, "tiles": tiles.keys(),
		"mining": {"duration_s": 0.32, "hardness_pa": 0.0}, "motion": motion,
		"materials": {}, "support": support}


func _touches_solid(v: Vector3i) -> bool:
	for dir in [Vector3i.UP, Vector3i.DOWN, Vector3i.LEFT, Vector3i.RIGHT, Vector3i.BACK, Vector3i.FORWARD]:
		if fine_value(v + dir) < 0.0:
			return true
	return false
