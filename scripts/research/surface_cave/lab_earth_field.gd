extends RefCounted
## Fixed coordinates in the east/up/south frame. Only the active window moves.
const EarthRules = preload("res://scripts/world/planetary/earth_rule_pipeline.gd")
const Shape = preload("res://scripts/simulation/matter/mutation/matter_swept_shape.gd")
const STEP := 0.5
const FINE := STEP / 2.0
const CELL_VOLUME := FINE * FINE * FINE
const Materials = preload("res://scripts/research/surface_cave/lab_material_catalog.gd")
const Support = preload("res://scripts/research/surface_cave/roof_compiler.gd")
const Ram = preload("res://scripts/research/surface_cave/compaction.gd")
const Avalanche = preload("res://scripts/research/surface_cave/avalanche.gd")
const Store = preload("res://scripts/research/surface_cave/edit_store.gd")
const CELLS := Vector3i(128, 48, 128)
const HALF_WIDTH := CELLS.x * STEP * 0.5
const ORIGIN := Vector3(-HALF_WIDTH, -10, -HALF_WIDTH)
const ROW := CELLS.x + 1
const PLANE := ROW * (CELLS.y + 1)
const TILE := 16
# Stream columns of 8 m, but rebuild only 2 m mesh/collision pieces.
const PIECE := 4
const PER_TILE := TILE / PIECE
const REACH := 5.5
const BRUSH := 0.82
const SPAWN := Vector3(0.0, 2.0, 13.8)
# Keep the smallest cut above the mesher's 1e-12 squared cross-product limit.
# At a 0.5 m step a 1 mm corner cut could be silently discarded.
const MIN_DISTANCE := 0.004
const REACH_EPS := 0.001
const LAT := 45.0
const LON := 35.0

var rules := EarthRules.new()
var location := Vector2(LAT, LON)
var horizon_scale := 1.0
var noise := FastNoiseLite.new()
var radius: float
var gravity: float
var origin_world: Vector3
var east: Vector3
var north: Vector3
var up: Vector3
var values := PackedFloat32Array()
# The dense seed patch is immutable. Beyond it only nearby height samples
# are cached. The sparse overrides use absolute quarter-metre addresses.
var heights := {}
var tops := PackedFloat32Array()
var inventory := {}
var placed := {}
# Packed sites carry one or two original loose units, including after a fall.
var packing := {}
var cracks := {}
var flex := {}
var blocks := {}
# Initially loose matter is separate from the editable bedrock.
var initial_units := 0
const Fragments = preload("res://scripts/research/surface_cave/fragment_compiler.gd")
var profiles := {}
var palette := Materials.TYPES.keys()
var changes := {}
var nodes := {}
var cells := {}
var detailed := {}
var center := Vector3.ZERO
var stock := 0
var revision := 0
var cave_samples := 0


func _setup(seed_offset: int) -> bool:
	var config = JSON.parse_string(FileAccess.get_file_as_string("res://config/planets/earth.json"))
	if not config is Dictionary or not rules.setup():
		return false
	radius = config.radius_m
	gravity = config.gravity_mps2
	var lat := deg_to_rad(location.x)
	var lon := deg_to_rad(location.y)
	up = Vector3(cos(lat) * cos(lon), sin(lat), cos(lat) * sin(lon))
	east = Vector3.UP.cross(up).normalized()
	north = up.cross(east)
	var anchor := rules.sample(up)
	if anchor.water_kind != 0:
		return false
	origin_world = up * (radius + float(anchor.elevation_m))
	noise.seed = int(config.seed) + seed_offset
	noise.frequency = 0.27
	noise.fractal_octaves = 3
	return true


# Worker reads the immutable seed buffer, never the live dictionaries or
# generation pipeline. Copy only sparse data and the bounded height cache.
func snapshot(include_detail := false):
	var other = get_script().new()
	other.location = location
	other.horizon_scale = horizon_scale
	if not other._setup(0):
		return null
	other.noise.seed = noise.seed
	other.gravity = gravity
	other.profiles = profiles
	other.values = values
	other.tops = tops
	other.inventory = inventory.duplicate()
	other.placed = placed.duplicate()
	other.packing = packing.duplicate()
	other.cracks = cracks.duplicate()
	other.flex = flex.duplicate()
	other.blocks = blocks.duplicate(true)
	other.initial_units = initial_units
	other.cave_samples = cave_samples
	other.changes = changes.duplicate()
	other.heights = heights.duplicate()
	if include_detail:
		other.center = center
		other.cells = cells.duplicate()
		other.nodes = nodes.duplicate()
		other.detailed = detailed.duplicate()
	other.stock = stock
	other.revision = revision
	return other


func generate(seed_offset := 0, carve := true) -> bool:
	if not _setup(seed_offset):
		return false
	profiles = Materials.mechanics()
	if profiles.is_empty():
		return false
	changes.clear()
	inventory.clear()
	placed.clear()
	packing.clear()
	tops.resize(ROW * (CELLS.z + 1))
	heights.clear()
	set_center(Vector3.ZERO)
	values.resize(PLANE * (CELLS.z + 1))
	cave_samples = 0
	stock = 0
	revision = 0
	for iz in CELLS.z + 1:
		for ix in CELLS.x + 1:
			var x := ORIGIN.x + STEP * ix
			var z := ORIGIN.z + STEP * iz
			var base := earth_height(x, z)
			var top := ridge_height(x, z, base)
			tops[ix + iz * ROW] = top
			# A gently descending ramp opens through the slope into a wider hall.
			var floor_y := base - 0.09 - 1.55 * smoothstep(-5.0, 6.0, -z)
			var hall := smoothstep(5.2, 1.0, absf(z + 7.5))
			var axis := 0.62 * sin(0.42 * z) + 0.26 * noise.get_noise_2d(z, 8.0)
			var width := 2.65 + hall * 2.15 + 0.25 * sin(z * 1.5)
			var ceiling := 2.2 + 1.25 * hall
			var end := maxf(z - 7.1, -12.2 - z)
			for iy in CELLS.y + 1:
				var y := ORIGIN.y + STEP * iy
				var solid := y - top
				var d := solid
				if carve and absf(x - axis) < width + 1.0 and end < 1.0 and y > floor_y - 1.0:
					var arch := Vector2((x - axis) / width, (y - floor_y - 1.35) / ceiling)
					var wall := (arch.length() - 1.0) * ceiling + 0.48 * noise.get_noise_3d(x, y, z)
					var void_distance := maxf(maxf(wall, floor_y - y), end)
					d = maxf(d, -void_distance)
					if solid < 0.0 and d >= 0.0:
						cave_samples += 1
				values[ix + iy * ROW + iz * PLANE] = _bounded(d)
	return true


func earth_height(x: float, z: float) -> float:
	var p := origin_world + east * x - north * z
	var direction := p.normalized()
	var radial := radius + float(rules.sample(direction, 0).elevation_m)
	var h := (direction * radial - origin_world).dot(up)
	# Keep a walkable crust within the lab's fixed vertical slab far from the
	# entrance. The planetary source itself is never changed.
	if h < -5.0:
		return -5.0 + 1.5 * tanh((h + 5.0) / 1.5)
	if h > 8.0:
		return 8.0 + 2.0 * tanh((h - 8.0) / 2.0)
	return h


func ridge_height(x: float, z: float, base: float) -> float:
	var n := noise.get_noise_2d(x, z)
	var front := 5.1 + 0.62 * sin(0.6 * x) + 0.95 * n
	var edge := smoothstep(15.5, 8.5, absf(x)) * smoothstep(-15.5, -10.0, z)
	var ridge := smoothstep(front + 1.45, front - 1.45, z)
	return base + edge * ridge * (7.25 + 1.5 * n + 0.7 * sin(x * 0.57 + z * 0.3))


# Keep the zero set away from lattice vertices to avoid degenerate triangles.
static func _bounded(d: float) -> float:
	return clampf(d, -STEP, -MIN_DISTANCE) if d < 0.0 else clampf(d, MIN_DISTANCE, STEP)


static func index(p: Vector3i) -> int:
	return p.x + p.y * ROW + p.z * PLANE


func _height(p: Vector2i) -> float:
	if p.x >= 0 and p.y >= 0 and p.x <= CELLS.x and p.y <= CELLS.z:
		return tops[p.x + p.y * ROW]
	if not heights.has(p):
		var x := ORIGIN.x + p.x * STEP
		var z := ORIGIN.z + p.y * STEP
		heights[p] = ridge_height(x, z, earth_height(x, z))
	return heights[p]


# Called only for occupied sites. Use the same column diagonal as original().
func material_at(q: Vector3i) -> String:
	if placed.has(q) and _inside(q, 2.0):
		return placed[q]
	var lo := Vector2i(q.x >> 1, q.z >> 1)
	var hi := Vector2i((q.x + 1) >> 1, (q.z + 1) >> 1)
	var top := (_height(lo) + _height(hi)) * 0.5
	var p := ORIGIN + Vector3(q) * FINE
	var depth := top - p.y
	if depth < 1.4:
		var n := noise.get_noise_2d(p.x, p.z)
		var drift := Vector2(p.x + 4.0, p.z - 10.0).length() < 2.6 + n
		var snow := top > 5.6 + n or drift
		if snow and depth < 0.61 + n * 0.15:
			return Materials.SNOW
		var cliff := absf(p.x) < 12 and p.z > 3 and p.z < 7 and top > 0.55 and top < 5.6
		if not cliff and depth < (1.32 if snow else 0.78) + n * 0.16:
			return Materials.SOIL
	return Materials.bedrock(p, noise)


func volume_column(column: Vector2i) -> bool:
	return Rect2i(2, 2, 4, 4).has_point(column)


func value(p: Vector3i) -> float:
	if p.x >= 0 and p.z >= 0 and p.x <= CELLS.x and p.z <= CELLS.z:
		# A single-valued, unedited rim joins the visual horizon even if the
		# window happens to cut through the original underground hall.
		if abs(p.x - 64) > 14 or abs(p.z - 64) > 28 or _inside(p * 2, 1.0):
			return values[index(p)]
	return _bounded(ORIGIN.y + p.y * STEP - _height(Vector2i(p.x, p.z)))


func gradient(p: Vector3i) -> Vector3:
	return Vector3(
		value(p + Vector3i.RIGHT) - value(p + Vector3i.LEFT),
		value(p + Vector3i.UP) - value(p + Vector3i.DOWN),
		value(p + Vector3i.BACK) - value(p + Vector3i.FORWARD)
	).normalized()


func _inside(q: Vector3i, margin: float) -> bool:
	return maxf(absf(ORIGIN.x + q.x * FINE - center.x),
		absf(ORIGIN.z + q.z * FINE - center.z)) < HALF_WIDTH - margin


# The Freudenthal triangulation has a consistent low-to-high diagonal on
# each face and through the cube. New samples bisect those very edges.
static func half(q: Vector3i) -> Vector3i:
	return Vector3i(q.x >> 1, q.y >> 1, q.z >> 1)


func original(q: Vector3i) -> float:
	var low := half(q)
	var high := half(q + Vector3i.ONE)
	if low == high:
		return value(low)
	return _bounded((value(low) + value(high)) * 0.5)


func fine_value(q: Vector3i) -> float:
	if changes.has(q) and _inside(q, 2.0):
		return changes[q]
	return original(q)


func fine_normal(q: Vector3i) -> Vector3:
	if not nodes.has(q):
		return gradient(half(q))
	return Vector3(
		fine_value(q + Vector3i.RIGHT) - fine_value(q + Vector3i.LEFT),
		fine_value(q + Vector3i.UP) - fine_value(q + Vector3i.DOWN),
		fine_value(q + Vector3i.BACK) - fine_value(q + Vector3i.FORWARD)
	).normalized()


func set_center(next: Vector3) -> void:
	center = next
	for key in heights.keys():
		if not _inside(Vector3i(key.x * 2, 0, key.y * 2), -1.0):
			heights.erase(key)
	nodes.clear()
	cells.clear()
	detailed.clear()
	for entries in [changes, flex, cracks]:
		for q in entries:
			if _inside(q, 2.0):
				_mark(q)


func _mark(q: Vector3i, tiles = null) -> void:
	# Include the diagonal midpoints around each modified site as well as
	# the finite difference stencil. Neighbours split the same shared edges.
	for z in range(q.z - 1, q.z + 2):
		for y in range(q.y - 1, q.y + 2):
			for x in range(q.x - 1, q.x + 2):
				nodes[Vector3i(x, y, z)] = true
	var lo := half(q - Vector3i.ONE * 2)
	var hi := half(q + Vector3i.ONE)
	for z in range(lo.z, hi.z + 1):
		for y in range(lo.y, hi.y + 1):
			for x in range(lo.x, hi.x + 1):
				cells[Vector3i(x, y, z)] = true
				var key := Vector3i(x >> 4, y >> 4, z >> 4)
				if tiles != null:
					tiles[Vector3i(x >> 2, y >> 2, z >> 2)] = true
				detailed[key] = true


func restore(path: String) -> bool:
	var state := Store.read(path, noise.seed, initial_units)
	if state.is_empty():
		return false
	changes = state.changes
	stock = state.stock
	inventory = state.inventory
	placed = state.placed
	packing = state.packing
	cracks = state.cracks
	flex = state.flex
	blocks = state.blocks
	gravity = state.get("gravity", gravity)
	if state.format == Store.LEGACY:
		for q in changes:
			if changes[q] < 0.0 and original(q) >= 0.0:
				placed[q] = Materials.ROCK
	revision = state.revision
	set_center(center)
	return true


func save(path: String) -> bool:
	return Store.write(path, noise.seed, revision, stock, changes, inventory, placed, packing, dynamics())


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
				if v.y < 4 or v.y > CELLS.y * 2 - 4 or not _inside(v, 2.0):
					if d >= 0.0:
						continue
					return {"error": "Граница участка"}
				var old := fine_value(v)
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


func dynamics() -> Dictionary:
	return {"cracks": cracks, "flex": flex, "blocks": blocks, "gravity": gravity}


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
		if _inside(q, 2.5) and fine_value(q) < 0 and fine_value(q + Vector3i.DOWN) >= 0:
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
	if not _inside(q, 2.5) or fine_value(q) >= 0:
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
