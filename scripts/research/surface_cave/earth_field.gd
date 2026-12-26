extends RefCounted
## Body-fixed samples, metres in the spawn basis. Edits are the negative
## volume of a union of spheres, indexed locally instead of a column to sea level.
const Materials = preload("res://scripts/research/surface_cave/material_catalog.gd")
const PlanetMap = preload("res://scripts/world/earth/earth_voxel_map.gd")
const FINE := 0.25
const TILE := 2
const CHUNK := 16
const RADIUS := 1.0
const CENTER := Vector3(0, -6371969, 0)
const SEA := 6371000.0
const SOIL_DEPTH := 0.60
const HALO := 0.75
var map: PlanetMap
var hill
var lunar_chart
var cell := FINE
var coarse_join := AABB()
var cuts := {} # 2 m tile -> PackedVector4Array of overlapping cuts including meshing halo
var pages := {} # 16 m chunk -> centres in integer mm
var _natural := {}
var _samples := {}
var _profiles := {"default": {"top": Materials.SOIL, "metres": SOIL_DEPTH, "base": Materials.ROCK}}


func _init(with_earth_map := true) -> void:
	if with_earth_map:
		map = PlanetMap.new()


static func tile_of(point: Vector3) -> Vector3i:
	return Vector3i((point / TILE).floor())


static func chunk_of(point: Vector3) -> Vector3i:
	return Vector3i((point / CHUNK).floor())


static func affected(point: Vector3) -> Array[Vector3i]:
	var radius := RADIUS + HALO
	var lo := tile_of(point - Vector3.ONE * radius)
	var hi := tile_of(point + Vector3.ONE * radius)
	var keys: Array[Vector3i] = []
	for z in range(lo.z, hi.z + 1):
		for y in range(lo.y, hi.y + 1):
			for x in range(lo.x, hi.x + 1):
				var key := Vector3i(x, y, z)
				var low := Vector3(key) * TILE
				if point.distance_squared_to(point.clamp(low, low + Vector3.ONE * TILE)) <= radius * radius:
					keys.append(key)
	return keys


func add_cut(mm: Vector3, dirty: Dictionary) -> void:
	var point := mm * 0.001
	var chunk := Vector3i((mm / 16000.0).floor())
	if not pages.has(chunk):
		pages[chunk] = []
	pages[chunk].append(mm)
	var stamp := Vector4(point.x, point.y, point.z, RADIUS)
	for key in affected(point):
		if not cuts.has(key):
			cuts[key] = PackedVector4Array()
		cuts[key].append(stamp)
		dirty[key] = true
	_samples.clear()


func on_hill(point: Vector3) -> bool:
	return hill != null and hill.contains(point)


func near(point: Vector3) -> bool:
	if on_hill(point):
		return true
	var key := tile_of(point)
	if cuts.has(key):
		return true
	for z in range(-1, 2):
		for y in range(-1, 2):
			for x in range(-1, 2):
				if cuts.has(key + Vector3i(x,y,z)):
					return true
	return false


func natural(point: Vector3) -> float:
	if lunar_chart != null:
		return lunar_chart.distance(point)
	var radial := point - CENTER
	var radius := radial.length()
	var level := radius - SEA
	if level < -8.0:
		# The existing elevation field is non-negative everywhere.
		return level
	if point.x * point.x + (point.z + 60.0) ** 2 < 131.0 ** 2 and radial.y > 0.0:
		return level - 969.0
	return level - map.surface(radial / radius)


func surface_material(_point: Vector3, depth: float) -> String:
	return material(depth)


func material(depth: float) -> String:
	if lunar_chart != null:
		if depth < .5:
			return Materials.LOOSE
		if depth < 1.75:
			return Materials.HARD
		if depth < 3.5:
			return Materials.BRECCIA
		return Materials.ROCK
	# This profile is shared by all biomes until regional profiles are authored.
	var profile: Dictionary = _profiles.default
	return profile.top if depth < profile.metres else profile.base


# Lunar edits are ordered CSG strokes. Negative radii restore material.
func lunar_density(point: Vector3, value: float) -> float:
	for edit: Vector4 in cuts.get(tile_of(point),[]):
		var r := point.distance_to(Vector3(edit.x,edit.y,edit.z))
		value = maxf(value,edit.w-r) if edit.w > 0. else minf(value,r+edit.w)
	return value


func distance(point: Vector3) -> float:
	if on_hill(point):
		var f := point/FINE
		var q := Vector3i(f.floor())
		var t := f - Vector3(q)
		var d := 0.0
		for i in 8:
			var off := Vector3i(i&1, (i>>1)&1, (i>>2)&1)
			var weight := Vector3.ONE - (t - Vector3(off)).abs()
			d += sample(q+off)*weight.x*weight.y*weight.z
		return d
	var base := natural(point)
	if lunar_chart != null:
		return lunar_density(point,base)
	var key := tile_of(point)
	if not cuts.has(key) or base >= RADIUS:
		return base
	var nearest := INF
	for cut: Vector4 in cuts[key]:
		nearest = minf(nearest, point.distance_squared_to(Vector3(cut.x,cut.y,cut.z)))
	return maxf(base, RADIUS - sqrt(nearest))


func sample(q: Vector3i) -> float:
	if _samples.has(q):
		return _samples[q]
	var point := Vector3(q) * cell
	if not _natural.has(q):
		_natural[q] = natural(point)
	var value: float = _natural[q]
	if on_hill(point):
		value = hill.local_value(q+hill.SHIFT)
		if absf(value) < 0.00002:
			value = _natural[q]
	if lunar_chart != null:
		value = lunar_density(point,value)
	elif value < RADIUS:
		var key := Vector3i(q.x >> 3, q.y >> 3, q.z >> 3)
		if cuts.has(key):
			var nearest := INF
			for cut: Vector4 in cuts[key]:
				nearest = minf(nearest, point.distance_squared_to(Vector3(cut.x,cut.y,cut.z)))
			value = maxf(value, RADIUS - sqrt(nearest))
	if absf(value) < 0.00001:
		value = 0.00001
	_samples[q] = value
	return value


func clear_cache(surface_changed := false) -> void:
	_samples.clear()
	# Coordinate keys are only valid for the profile that produced them.
	if surface_changed or _natural.size() > 75000:
		_natural.clear()


func local_cuts(point: Vector3) -> Array:
	var nearby := {}
	for key in affected(point):
		if not cuts.has(key):
			continue
		for sphere: Vector4 in cuts[key]:
			var center := Vector3(sphere.x,sphere.y,sphere.z)
			if point.distance_squared_to(center) <= 4.01:
				nearby[(center*1000.0).round()] = true
	return nearby.keys()


func removed(point: Vector3, side := "", perimeter := Vector3.ZERO) -> Dictionary:
	var result := {}
	var q := Vector3i((point / FINE).round())
	for z in range(q.z-4, q.z+5):
		for y in range(q.y-4, q.y+5):
			for x in range(q.x-4, q.x+5):
				var at := Vector3i(x,y,z)
				if (Vector3(at)*FINE).distance_squared_to(point) >= RADIUS*RADIUS or sample(at) >= 0:
					continue
				if not side.is_empty():
					var pos: Vector3 = map.inverse(Vector3(at)*FINE)
					var local := absf(pos.x-perimeter.x) <= perimeter.z and absf(pos.z-perimeter.y) <= perimeter.z
					if (side == "B") != local:
						continue
				var id := material(-float(_natural[at]))
				result[id] = result.get(id,0) + 1
	return result
