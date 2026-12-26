extends RefCounted
## The voxel grid is Cartesian and fixed to the body. Only player records use
## longitude and latitude, expressed as metres along the spawn parallel/meridian.
const Elevation = preload("res://scripts/research/earth_flight/elevation.gd")
const Earth = preload("res://scripts/world/earth/earth_flight_world.gd")
const RADIUS := Elevation.RADIUS
const SEA_R := RADIUS + Earth.SITE_ELEVATION_M
const CENTER := Vector3(0, -SEA_R, 0)
const LAT := deg_to_rad(Earth.LATITUDE)
const LON := deg_to_rad(Earth.LONGITUDE)
const PARALLEL := SEA_R * cos(LAT)
static var _shared_fields := {}
var _dem: Elevation
var anchor: Basis
var _planet_enabled := OS.get_environment("DWS_PLANET_SURFACE") == "1"
# One Earth provider per active profile on the simulation thread. Worker
# generators have their own mutable noise caches and never use this map.
static var _shared_overlay: WeakRef
static var _shared_overlay_key := ""
var _overlay
var _overlay_key := ""
var relief: Elevation.Relief:
	get: return _dem.relief
	set(value): _dem.relief = value


func _init() -> void:
	var up := direction(0.0, 0.0)
	var east := Vector3.UP.cross(up).normalized()
	anchor = Basis(east, up, east.cross(up))
	_dem = Elevation.new()
	_dem.grade_site(up * SEA_R + anchor.z * Earth.SITE_Z_M, Earth.SITE_ELEVATION_M, Earth.SITE_RADII_M)


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and is_instance_valid(_dem):
		_dem.free()


static func direction(x: float, z: float) -> Vector3:
	var lat := LAT - z / SEA_R
	var lon := LON + x / PARALLEL
	return Vector3(cos(lon) * cos(lat), sin(lat), -sin(lon) * cos(lat))


# Godot wrapf snaps angles approximately equal to PI to -PI. At planetary
# scale that discards entire strides west of the opposite meridian.
static func longitude_delta(lon: float) -> float:
	var delta := lon - LON
	return delta - TAU * floor((delta + PI) / TAU)


static func geographic(latitude: float, longitude: float) -> Vector2:
	return Vector2(longitude_delta(deg_to_rad(longitude)) * PARALLEL,
		(LAT - deg_to_rad(latitude)) * SEA_R)


static func east(x: float) -> Vector3:
	var lon := LON + x / PARALLEL
	return Vector3(-sin(lon), 0.0, -cos(lon))


func basis(x: float, z: float) -> Basis:
	var up := direction(x, z)
	var right := east(x)
	return anchor.transposed() * Basis(right, up, right.cross(up))


# The reflected latitude describes the same point with continuous walking axes.
func inverse_step(p: Vector3, previous: Basis) -> Vector3:
	var result := inverse(p)
	if basis(result.x,result.z).x.dot(previous.x) < 0.0:
		result.x += PI * PARALLEL if result.x < 0.0 else -PI * PARALLEL
		var lat := LAT - result.z / SEA_R
		result.z = (LAT - (PI if lat >= 0.0 else -PI) + lat) * SEA_R
	return result


func prepare_overlay() -> void:
	if not _planet_enabled or _overlay_key == relief.key:
		return
	_overlay = null
	if Thread.is_main_thread() and _shared_overlay_key == relief.key:
		_overlay = _shared_overlay.get_ref()
	if _overlay == null:
		var layers = load("res://scripts/world/planetary/generation/surface_layers.gd")
		_overlay = layers.create(layers.earth_overlay(relief.key)).terrain
		if Thread.is_main_thread():
			_shared_overlay = weakref(_overlay)
			_shared_overlay_key = relief.key
			if _shared_fields.is_empty():
				var source = _overlay._source._earth._dem
				_shared_fields = {"images":source.fields, "alpine":source.alpine}
	_overlay_key = relief.key


func surface(up: Vector3) -> float:
	var world := anchor * up
	if (world - _dem.pad_center).length_squared() * RADIUS * RADIUS <= _dem.pad_radii.x ** 2:
		return _dem.pad_height
	if _dem.fields.is_empty():
		if _shared_fields.is_empty():
			_dem.setup_fields()
			_shared_fields = {"images":_dem.fields, "alpine":_dem.alpine}
		else:
			_dem.fields = _shared_fields.images
			_dem.alpine = _shared_fields.alpine
	if _planet_enabled and (world - _dem.pad_center).length() * RADIUS > 4000.0:
		prepare_overlay()
		return _overlay.height(world.normalized())
	return _dem.get_surface_height(world.normalized())


func point(x: float, y: float, z: float) -> Vector3:
	var up := anchor.transposed() * direction(x, z)
	return CENTER + up * (RADIUS + surface(up) + y)


func inverse(p: Vector3) -> Vector3:
	var radial := p - CENTER
	var up := radial.normalized() if radial.length_squared() > 0.0 else Vector3.UP
	var world := anchor * up
	var lon := atan2(-world.z, world.x)
	var lat := atan2(world.y, Vector2(world.x, world.z).length())
	return Vector3(longitude_delta(lon) * PARALLEL,
		radial.length() - RADIUS - surface(up), (LAT - lat) * SEA_R)
