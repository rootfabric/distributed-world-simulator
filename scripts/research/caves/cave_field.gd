extends "res://scripts/research/surface_cave/earth_field.gd"
## Research field for the cave stand. Stores ONLY standard RADIUS=1.0 m cuts
## through the inherited add_cut(), and overrides sampling with the exact same
## formula computed against a precomputed local height grid (no shared Image
## locks when worker threads run SurfaceNet).
const SEA_LEVEL := 6371000.0
const SEA_RADIUS := 6371969.0

var grid := PackedFloat32Array()
var grid_w := 0
var grid_h := 0
var grid_x0 := 0.0
var grid_z0 := 0.0
var grid_step := 0.5
var fast_natural := false
var _grid_ref := {}


func _sync_grid_ref() -> void:
	_grid_ref = {"data": grid, "w": grid_w, "h": grid_h, "x0": grid_x0, "z0": grid_z0, "step": grid_step}


static func height_from_grid(p_grid: Dictionary, x: float, z: float) -> float:
	var gw: int = p_grid["w"]
	var gh: int = p_grid["h"]
	if gw < 2 or gh < 2:
		return 969.0
	var data: PackedFloat32Array = p_grid["data"]
	var gx := (x - float(p_grid["x0"])) / float(p_grid["step"])
	var gz := (z - float(p_grid["z0"])) / float(p_grid["step"])
	var ix := clampi(int(floor(gx)), 0, gw - 2)
	var iz := clampi(int(floor(gz)), 0, gh - 2)
	var fx := clampf(gx - float(ix), 0.0, 1.0)
	var fz := clampf(gz - float(iz), 0.0, 1.0)
	if gx < 0.0:
		fx = 0.0
	elif gx >= float(gw - 1):
		fx = 1.0
	if gz < 0.0:
		fz = 0.0
	elif gz >= float(gh - 1):
		fz = 1.0
	var i00 := iz * gw + ix
	return lerpf(lerpf(data[i00], data[i00 + 1], fx), lerpf(data[i00 + gw], data[i00 + gw + 1], fx), fz)


static func surface_elevation_at(map, x: float, z: float) -> float:
	var u := Vector3(x, SEA_RADIUS, z).normalized()
	return float(map.surface(u))


static func surface_local_y_at(map, x: float, z: float) -> float:
	var h := surface_elevation_at(map, x, z)
	var r := SEA_LEVEL + h
	var sq := r * r - x * x - z * z
	return sqrt(maxf(1.0, sq)) + CENTER.y


func _grid_bilinear(x: float, z: float) -> float:
	var gx := (x - grid_x0) / grid_step
	var gz := (z - grid_z0) / grid_step
	var ix := int(gx)
	var iz := int(gz)
	if ix < 0:
		ix = 0
	elif ix >= grid_w - 1:
		ix = grid_w - 2
	if iz < 0:
		iz = 0
	elif iz >= grid_h - 1:
		iz = grid_h - 2
	var fx := gx - float(ix)
	var fz := gz - float(iz)
	if fx < 0.0:
		fx = 0.0
	elif fx > 1.0:
		fx = 1.0
	if fz < 0.0:
		fz = 0.0
	elif fz > 1.0:
		fz = 1.0
	var i00 := iz * grid_w + ix
	return lerpf(lerpf(grid[i00], grid[i00 + 1], fx), lerpf(grid[i00 + grid_w], grid[i00 + grid_w + 1], fx), fz)


func ground_height(x: float, z: float) -> float:
	if not fast_natural or grid_w < 2 or grid_h < 2:
		return surface_elevation_at(map, x, z) if map != null else 969.0
	var gx := (x - grid_x0) / grid_step
	var gz := (z - grid_z0) / grid_step
	if gx < -1.0 or gz < -1.0 or gx > float(grid_w) or gz > float(grid_h):
		return surface_elevation_at(map, x, z) if map != null else 969.0
	return _grid_bilinear(x, z)


func removed(point: Vector3, side := "", perimeter := Vector3.ZERO) -> Dictionary:
	var result := {}
	var q := Vector3i((point / cell).round())
	var reach_n := int(ceil(RADIUS / cell)) + 1
	for z in range(q.z - reach_n, q.z + reach_n + 1):
		for y in range(q.y - reach_n, q.y + reach_n + 1):
			for x in range(q.x - reach_n, q.x + reach_n + 1):
				var at := Vector3i(x, y, z)
				var p := Vector3(at) * cell
				if p.distance_squared_to(point) >= RADIUS * RADIUS or sample(at) >= 0.0:
					continue
				if not side.is_empty():
					var pos: Vector3 = map.inverse(p)
					var local := absf(pos.x - perimeter.x) <= perimeter.z and absf(pos.z - perimeter.y) <= perimeter.z
					if (side == "B") != local:
						continue
				var id := material(maxf(0.0, -natural(p)))
				result[id] = result.get(id, 0) + 1
	return result


func surface_y(x: float, z: float) -> float:
	var h := ground_height(x, z)
	var r := SEA_LEVEL + h
	var radial_sq := r * r - x * x - z * z
	if radial_sq <= 1.0:
		return h
	return sqrt(radial_sq) + CENTER.y


func natural(point: Vector3) -> float:
	if not fast_natural or grid_w < 2 or grid_h < 2:
		return super.natural(point)
	var h := _grid_bilinear(point.x, point.z)
	var dy := point.y - CENTER.y
	return sqrt(point.x * point.x + dy * dy + point.z * point.z) - SEA_LEVEL - h


func sample(q: Vector3i) -> float:
	if _samples.has(q):
		return _samples[q]
	var point := Vector3(q.x * cell, q.y * cell, q.z * cell)
	var value := natural(point)
	if on_hill(point) or map == null:
		value = super.sample(q)
		return value
	# Exact CSG union formula from EarthField.sample(): max(value, RADIUS - min_dist).
	# Scalar arithmetic avoids allocating a Vector3 per stamp per sample.
	if value < RADIUS and not cuts.is_empty():
		var key := Vector3i(q.x >> 3, q.y >> 3, q.z >> 3)
		if cuts.has(key):
			var nearest := INF
			for cut: Vector4 in cuts[key]:
				var dx := point.x - cut.x
				var dy := point.y - cut.y
				var dz := point.z - cut.z
				var d2 := dx * dx + dy * dy + dz * dz
				if d2 < nearest:
					nearest = d2
					if nearest <= 0.0:
						break
			var merged := maxf(value, RADIUS - sqrt(nearest))
			value = merged
	if absf(value) < 0.00001:
		value = 0.00001
	_samples[q] = value
	return value


func make_worker():
	var copy = get_script().new()
	copy.cell = cell
	copy.map = map
	copy.grid = grid
	copy.grid_w = grid_w
	copy.grid_h = grid_h
	copy.grid_x0 = grid_x0
	copy.grid_z0 = grid_z0
	copy.grid_step = grid_step
	copy.fast_natural = fast_natural
	copy._grid_ref = _grid_ref
	copy.cuts = cuts
	copy._profiles = _profiles
	return copy
