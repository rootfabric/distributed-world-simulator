extends RefCounted
## Surface Cave adapted to the Earth MVP tangent frame. The base plane lies
## halfway between two samples, so intact cells meet the shader at y=0.
const Shape = preload("res://scripts/simulation/matter/mutation/matter_swept_shape.gd")
const Materials = preload("res://scripts/research/surface_cave/material_catalog.gd")
const STEP := 0.5
const FINE := STEP / 2.0
const ORIGIN := Vector3(0, -0.125, 0)
const MIN_DISTANCE := 0.004
const RADIUS := 1.0
const MIN_Y := -5.5
var changes := {}
var nodes := {}
var cells := {}
var cracks := {}
var flex := {}
var palette := Materials.TYPES.keys()
var noise := FastNoiseLite.new()


func _init() -> void:
	noise.seed = 9241
	noise.frequency = 0.27


func material_at(q: Vector3i) -> String:
	var p := ORIGIN + Vector3(q) * FINE
	if p.y > -0.62 + noise.get_noise_2d(p.x, p.z) * 0.08:
		return Materials.SOIL
	return Materials.bedrock(p, noise)


func fine_value(q: Vector3i) -> float:
	return changes.get(q, clampf(ORIGIN.y + q.y * FINE, -STEP, STEP))


func fine_normal(q: Vector3i) -> Vector3:
	return Vector3(
		fine_value(q + Vector3i.RIGHT) - fine_value(q + Vector3i.LEFT),
		fine_value(q + Vector3i.UP) - fine_value(q + Vector3i.DOWN),
		fine_value(q + Vector3i.BACK) - fine_value(q + Vector3i.FORWARD)
	).normalized()


static func half(q: Vector3i) -> Vector3i:
	return Vector3i(q.x >> 1, q.y >> 1, q.z >> 1)


func mark(q: Vector3i, tiles: Dictionary) -> void:
	# Same shared midpoints as the source branch, including negative addresses.
	for z in range(q.z - 1, q.z + 2):
		for y in range(q.y - 1, q.y + 2):
			for x in range(q.x - 1, q.x + 2):
				nodes[Vector3i(x,y,z)] = true
	var lo := half(q - Vector3i.ONE * 2)
	var hi := half(q + Vector3i.ONE)
	for z in range(lo.z, hi.z + 1):
		for y in range(lo.y, hi.y + 1):
			for x in range(lo.x, hi.x + 1):
				cells[Vector3i(x,y,z)] = true
				tiles[Vector2i(x >> 2, z >> 2)] = true


# A shovel opens a shaft to the surface rather than leaving an unsupported
# ceiling. Update both sides of the isosurface, charging only sign changes.
func excavate(hit: Vector3) -> Dictionary:
	var bottom := maxf(MIN_Y, hit.y - 0.58)
	var center := Vector3(hit.x, bottom + RADIUS, hit.z)
	var shape := {"kind":"CAPSULE", "radius_m":RADIUS,
		"start_position_m":[center.x, center.y, center.z],
		"end_position_m":[center.x, maxf(center.y, 0.0), center.z]}
	var grid := Vector3i(((center - ORIGIN) / FINE).round())
	var extent := ceili((RADIUS + FINE) / FINE)
	var delta := {}
	var removed := {}
	for z in range(grid.z - extent, grid.z + extent + 1):
		for y in range(grid.y - extent, 2):
			for x in range(grid.x - extent, grid.x + extent + 1):
				var q := Vector3i(x, y, z)
				var point := ORIGIN + Vector3(q) * FINE
				var d := -Shape.signed_distance_validated(shape, point)
				if d <= -FINE:
					continue
				d = clampf(d, -STEP, -MIN_DISTANCE) if d < 0 else clampf(d, MIN_DISTANCE, STEP)
				var mm := roundi(d * 1000.0)
				var previous := fine_value(q)
				if mm <= roundi(previous * 1000.0):
					continue
				delta[q] = mm
				if previous < 0 and mm > 0:
					var id := material_at(q)
					removed[id] = removed.get(id, 0) + 1
	return {"delta":delta, "removed":removed}
