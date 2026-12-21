extends RefCounted
## Finite research fixture. One shared lattice in the east/up/south tangent frame.
const EarthRules = preload("res://scripts/world/planetary/earth_rule_pipeline.gd")
const Shape = preload("res://scripts/simulation/matter/mutation/matter_swept_shape.gd")
const STEP := 0.5
const CELL_VOLUME := STEP * STEP * STEP
const CELLS := Vector3i(64, 48, 64)
const ORIGIN := Vector3(-16, -10, -16)
const ROW := 65
const PLANE := ROW * 49
const TILE := 16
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
var noise := FastNoiseLite.new()
var radius: float
var gravity: float
var origin_world: Vector3
var east: Vector3
var north: Vector3
var up: Vector3
var values := PackedFloat32Array()
var stock := 0
var revision := 0
var cave_samples := 0


func generate(seed_offset := 0, carve := true) -> bool:
	var config = JSON.parse_string(FileAccess.get_file_as_string("res://config/planets/earth.json"))
	if not config is Dictionary or not rules.setup():
		return false
	radius = config.radius_m
	gravity = config.gravity_mps2
	var lat := deg_to_rad(LAT)
	var lon := deg_to_rad(LON)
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
	return (direction * radial - origin_world).dot(up)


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


func value(p: Vector3i) -> float:
	return values[index(p)]


func gradient(p: Vector3i) -> Vector3:
	var i := index(p)
	return Vector3(
		values[i + int(p.x < CELLS.x)] - values[i - int(p.x > 0)],
		values[i + ROW * int(p.y < CELLS.y)] - values[i - ROW * int(p.y > 0)],
		values[i + PLANE * int(p.z < CELLS.z)] - values[i - PLANE * int(p.z > 0)]
	).normalized()


# Each solid lattice site represents exactly one unit of homogeneous material.
# Sign changes are the only paid changes. Exhaustion never creates free fill.
func edit(hit: Vector3, normal: Vector3, feet: Vector3, fill: bool) -> Dictionary:
	if not hit.is_finite() or not feet.is_finite() or not normal.is_normalized() \
			or (feet + Vector3.UP * 1.55).distance_to(hit) > REACH + REACH_EPS:
		return {"error": "Вне досягаемости"}
	if fill and stock == 0:
		return {"error": "Сначала добудьте грунт"}
	var center := hit + normal * (0.18 if fill else -0.18)
	var shape := {"kind": "SPHERE", "radius_m": BRUSH,
		"start_position_m": [center.x, center.y, center.z],
		"end_position_m": [center.x, center.y, center.z]}
	var grid := Vector3i(((center - ORIGIN) / STEP).round())
	var candidates := []
	var band := []
	# Update distances on both sides of the brush. Only changing signs leaves
	# stale near-zero values on previous cuts and creates spikes at the join.
	var extent := ceili((BRUSH + STEP) / STEP)
	for dz in range(-extent, extent + 1):
		for dy in range(-extent, extent + 1):
			for dx in range(-extent, extent + 1):
				var v := grid + Vector3i(dx, dy, dz)
				var pos := ORIGIN + Vector3(v) * STEP
				var d := Shape.signed_distance_validated(shape, pos)
				if d >= STEP:
					continue
				if v != v.clamp(Vector3i.ONE * 2, CELLS - Vector3i.ONE * 2):
					if d >= 0.0:
						continue
					return {"error": "Граница участка"}
				var old := value(v)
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
					var nearest := feet + Vector3.UP * clampf(pos.y - feet.y, 0.34, 1.46)
					if nearest.distance_to(pos) < 0.34 + STEP * sqrt(3.0):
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
	for point in candidates:
		if fill and stock == 0:
			break
		var v: Vector3i = point.v
		if fill and not _touches_solid(v):
			continue
		values[index(v)] = point.value
		stock += -1 if fill else 1
		changed += 1
		_mark_tiles(v, tiles)
	if changed == 0:
		return {"error": "Нужна опора для грунта"}
	if changed == candidates.size():
		for point in band:
			values[index(point.v)] = point.value
			_mark_tiles(point.v, tiles)
	revision += 1
	return {"changed": changed, "tiles": tiles.keys(), "revision": revision}


func _mark_tiles(v: Vector3i, tiles: Dictionary) -> void:
	# Remesh cubes sharing the sample or its one-step gradient.
	var lo := (v - Vector3i.ONE * 2) / TILE
	var hi := (v + Vector3i.ONE) / TILE
	for tz in range(lo.z, hi.z + 1):
		for ty in range(lo.y, hi.y + 1):
			for tx in range(lo.x, hi.x + 1):
				tiles[Vector3i(tx, ty, tz)] = true


func _touches_solid(v: Vector3i) -> bool:
	for dir in [Vector3i.UP, Vector3i.DOWN, Vector3i.LEFT, Vector3i.RIGHT, Vector3i.BACK, Vector3i.FORWARD]:
		if value(v + dir) < 0.0:
			return true
	return false
