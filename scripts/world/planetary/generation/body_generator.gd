extends RefCounted
## One generator per worker. Layers read declared inputs and own one result each.
## Keys use the body frame, never the render origin, visitor or server process.
const Terrain = preload("terrain.gd")
var _profile := {}
var terrain: Terrain
var forest := preload("forest.gd").new()
var _layers := {}
var _order := []


func configure(profile: Dictionary) -> bool:
	if not _profile.is_empty():
		return false
	var id = profile.get("body_id")
	if not id is String or not id.is_valid_identifier():
		return false
	for key in ["radius_m", "gravity_m_s2", "seed", "version"]:
		var value = profile.get(key)
		if typeof(value) not in [TYPE_FLOAT, TYPE_INT] or not is_finite(value):
			return false
		if key != "seed" and value <= 0:
			return false
		if key in ["seed", "version"] and (value != int(value) or absf(value) > 2147483647):
			return false
	_profile = profile.duplicate(true)
	_profile.seed = int(profile.seed)
	_profile.version = int(profile.version)
	return true


func profile_key() -> String:
	return JSON.stringify(_profile, "", true, true).sha256_text()


func cave_level() -> int:
	return int(_profile.cave_level)


func radius_m() -> float:
	return _profile.radius_m


func add_layer(id: String, requires: Array, build: Callable) -> bool:
	if not id.is_valid_identifier() or _layers.has(id) or not build.is_valid():
		return false
	for dependency in requires:
		if not dependency is String or not dependency.is_valid_identifier() or dependency == id:
			return false
	_layers[id] = {"requires": requires.duplicate(), "build": build, "owner": build.get_object()}
	_order.clear()
	return true


func compile_layers() -> bool:
	_order.clear()
	if _profile.is_empty():
		return false
	var pending := _layers.keys()
	pending.sort()
	while not pending.is_empty():
		var before := pending.size()
		for id in pending.duplicate():
			var ready := true
			for dependency in _layers[id].requires:
				if not _order.has(dependency):
					ready = false
					break
			if ready:
				_order.append(id)
				pending.erase(id)
		if pending.size() == before:
			_order.clear()
			return false
	return not _order.is_empty()


static func direction(latitude_deg: float, longitude_deg: float) -> Vector3:
	if not is_finite(latitude_deg) or not is_finite(longitude_deg) or absf(latitude_deg) > 90.0:
		return Vector3.ZERO
	if absf(latitude_deg) == 90.0:
		return Vector3.UP * signf(latitude_deg)
	var lat := deg_to_rad(latitude_deg)
	var lon := deg_to_rad(fposmod(longitude_deg + 180.0, 360.0) - 180.0)
	return Vector3(cos(lon) * cos(lat), sin(lat), -sin(lon) * cos(lat))


## Dominant axis ties resolve X, then Y, then Z. Positive faces are even.
static func address(direction: Vector3, level: int) -> Vector3i:
	if not direction.is_finite() or direction == Vector3.ZERO or level < 0 or level > 28:
		return Vector3i(-1, -1, -1)
	var axis := direction.abs().max_axis_index()
	var size := 1 << level
	var scale := absf(direction[axis])
	var u := direction[(axis + 1) % 3] / scale
	var v := direction[(axis + 2) % 3] / scale
	return Vector3i(axis * 2 + int(direction[axis] < 0.0),
		clampi(floori((u + 1.0) * 0.5 * size), 0, size - 1),
		clampi(floori((v + 1.0) * 0.5 * size), 0, size - 1))


static func center(cell: Vector3i, level: int) -> Vector3:
	if level < 0 or level > 28 or cell.x < 0 or cell.x >= 6:
		return Vector3.ZERO
	var size := 1 << level
	if mini(cell.y, cell.z) < 0 or maxi(cell.y, cell.z) >= size:
		return Vector3.ZERO
	var axis := cell.x >> 1
	var n := Vector3.ZERO
	n[axis] = 1.0 if cell.x % 2 == 0 else -1.0
	n[(axis + 1) % 3] = (2.0 * cell.y + 1.0) / size - 1.0
	n[(axis + 2) % 3] = (2.0 * cell.z + 1.0) / size - 1.0
	return n.normalized()


## Sample a precise location. Only generate_cell() may mint persistent instances.
func sample(direction: Vector3) -> Dictionary:
	if not direction.is_finite() or direction == Vector3.ZERO:
		return {}
	return _evaluate((direction / direction.abs()[direction.abs().max_axis_index()]).normalized(), "", -1)


func generate_cell(cell: Vector3i, level: int) -> Dictionary:
	var up := center(cell, level)
	if up == Vector3.ZERO or _profile.is_empty():
		return {}
	var key := "%s/%d/%d/%d/%d/%d/%d" % [_profile.body_id, _profile.version,
		_profile.seed, level, cell.x, cell.y, cell.z]
	return _evaluate(up, key, level)


func _evaluate(up: Vector3, key: String, level: int) -> Dictionary:
	if _order.is_empty() and not compile_layers():
		return {}
	var result := {}
	for id in _order:
		var inputs := {}
		for dep in _layers[id].requires:
			inputs[dep] = result[dep].duplicate(true)
		var layer_key: String = key + "/" + id if not key.is_empty() else ""
		var value = _layers[id].build.call(_profile.duplicate(true), up, inputs, {"id": layer_key, "level": level})
		if not value is Dictionary or value.is_empty():
			return {}
		result[id] = value
	return {"up": up, "cell_id": key, "layers": result}
