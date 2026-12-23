extends Node3D
## Client-only decoration, fixed in the range tangent frame. One seed per cell,
## independent of the order in which the two cameras visit the patches.
const Shapes = preload("earth_grove_mesh.gd")
const RangeView = preload("earth_mvp_range.gd")
const Soil = preload("earth_excavation.gd")
const Map = Soil.Field.PlanetMap
const CENTER := (RangeView.CORNERS[0] + RangeView.CORNERS[2]) * 0.5
const HALF := (RangeView.CORNERS[2] - RangeView.CORNERS[0]) * 0.5
const RADIUS := 3000.0
const STEP := 8
const SIDE := 8
const WIDTH := STEP * SIDE
const SEED := 64872
const DRAW := 896
const BUDGET_US := 1800
enum { NEAR, MEDIUM, FAR }

var _soil: Soil
var _surface: Callable
var _material := StandardMaterial3D.new()
var _templates := []
var _patches := {}
var _roots := {}
var _last_eye := Vector3.INF
var _queue := []
var _job := {}


func bind(soil: Soil, surface := Callable()) -> void:
	if soil == _soil:
		return
	if _soil != null:
		_soil.rebuilt.disconnect(_refresh)
	else:
		physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
		_material.vertex_color_use_as_albedo = true
		_material.cull_mode = BaseMaterial3D.CULL_DISABLED
		_material.roughness = 1.0
		_material.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
		_templates = [
			Shapes.new().tree(0, 371, -32), Shapes.new().tree(3, 805, 26),
			Shapes.new().tree(1, 210, 17), Shapes.new().tree(4, 539, -11),
			Shapes.new().shrub(3, 1), Shapes.new().shrub(4, 2),
			Shapes.new().herb(2), Shapes.new().herb(3),
			Shapes.new().canopy(true, false), Shapes.new().canopy(false, false),
			Shapes.new().canopy(true, true),
		]
	_soil = soil
	_surface = surface
	_soil.rebuilt.connect(_refresh)
	_refresh(_roots)


func _process(_delta: float) -> void:
	if _soil == null or not is_visible_in_tree():
		return
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return
	var eye := to_local(camera.global_position)
	if _last_eye.distance_squared_to(eye) >= 24.0 * 24.0:
		_plan(eye)
	if not _queue.is_empty() or not _job.is_empty():
		_advance(BUDGET_US)


func _plan(eye: Vector3) -> void:
	_last_eye = eye
	_queue.clear()
	var wanted := {}
	var offset := Vector2(eye.x, eye.z) - CENTER
	if offset.length() < RADIUS + DRAW and absf(eye.y) < 5000:
		var origin := Vector2i((offset / WIDTH).floor())
		var span := int(DRAW / WIDTH)
		# Chebyshev rings give a near-first queue without sorting during flight.
		var rings := []
		for i in span + 1:
			rings.append([])
		for x in range(-span, span + 1):
			for z in range(-span, span + 1):
				var key := origin + Vector2i(x, z)
				var point := (Vector2(key) + Vector2.ONE * 0.5) * WIDTH
				if point.length_squared() > (RADIUS + WIDTH) ** 2:
					continue
				var d := point.distance_to(offset)
				if d > DRAW:
					continue
				var lod := FAR
				if d < 256:
					var p := point + CENTER
					var distance := eye.distance_to(_ground(p))
					lod = NEAR if distance < 76 else (MEDIUM if distance < 256 else FAR)
				wanted[key] = lod
				if _patches.has(key) and _patches[key].lod == lod:
					continue
				if not _job.is_empty() and key == _job.key and lod == _job.lod:
					continue
				rings[maxi(absi(x), absi(z))].append([key, lod])
		rings.reverse()
		for ring in rings:
			_queue.append_array(ring)
	if not _job.is_empty() and wanted.get(_job.key, -1) != _job.lod:
		_job = {}
	for key in _patches.keys():
		if not wanted.has(key):
			_remove(key)


func _ground(p: Vector2) -> Vector3:
	# Reuse the graphical world's loaded DEM, including its graded pad.
	if not _surface.is_valid():
		return _soil.map.point(p.x, 0.0, p.y)
	var dir := Map.direction(p.x, p.y)
	var up: Vector3 = _soil.map.anchor.transposed() * dir
	return Map.CENTER + up * (Map.RADIUS + float(_surface.call(dir)))


func _advance(budget_us: int) -> void:
	var end := Time.get_ticks_usec() + budget_us
	while Time.get_ticks_usec() < end:
		if _job.is_empty():
			if _queue.is_empty():
				return
			var next: Array = _queue.pop_back()
			_job = {"key":next[0], "lod":next[1], "groups":{}, "cell":0}
		var cell := int(_job.cell)
		var local := Vector2i(cell % SIDE, cell / SIDE)
		# Distant silhouettes are a fixed subset of the very same trees.
		if _job.lod != FAR or (local.x % 2 == 0 and local.y % 2 == 0):
			_cluster(_job.key * SIDE + local, _job.lod, _job.groups)
		_job.cell += 1
		if _job.cell == SIDE * SIDE:
			_publish(_job)
			_job = {}


func _cluster(cell: Vector2i, lod: int, groups: Dictionary) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED + cell.x * 4096 + cell.y
	var delta := (Vector2(cell) + Vector2(0.5, 0.5)) * STEP
	delta += Vector2(rng.randf_range(-2.6, 2.6), rng.randf_range(-2.6, 2.6))
	var outside := delta.abs() - HALF
	var depth := maxf(outside.x, outside.y)
	if depth < 7.0 or delta.length_squared() > (RADIUS - 4.0) ** 2:
		return
	if depth < 55 and (absf(delta.x) < 15.0 or absf(delta.y) < 11.0):
		return
	var density := 0.78 + 0.24 * sin(delta.x * 0.053) * cos(delta.y * 0.047)
	if rng.randf() > density:
		return
	var kind := rng.randi_range(0, 3)
	var height := rng.randf_range(6.0, 13.0)
	var width := height * (0.38 if kind < 2 else 0.52)
	var shape := kind if lod == NEAR else (8 + int(kind >= 2) if lod == MEDIUM else 10)
	var p := CENTER + delta
	_place(groups, shape, p, rng, Vector3(width, height, width))
	var count := 8 if lod == NEAR else (1 if lod == MEDIUM else 0)
	for j in count:
		var offset := Vector2.RIGHT.rotated(rng.randf() * TAU) * rng.randf_range(1.4, 3.5)
		var bush := j < 3
		var group := rng.randi_range(4, 5) if bush else rng.randi_range(6, 7)
		var size := rng.randf_range(0.7, 1.65) if bush else rng.randf_range(0.36, 0.75)
		_place(groups, group, p + offset, rng, Vector3.ONE * size)


func _place(groups: Dictionary, group: int, p: Vector2, rng: RandomNumberGenerator, size: Vector3) -> void:
	var frame: Basis = _soil.map.basis(p.x, p.y) * Basis(Vector3.UP, rng.randf() * TAU)
	if not groups.has(group):
		groups[group] = []
	groups[group].append(Transform3D(frame.scaled_local(size), _ground(p)))


func _publish(job: Dictionary) -> void:
	# Swap a complete patch, so a partially generated LOD never covers its predecessor.
	if _patches.has(job.key):
		_remove(job.key)
	var patch := {"lod":job.lod, "layers":[], "entries":[]}
	_patches[job.key] = patch
	for group in job.groups:
		var poses: Array = job.groups[group]
		var layer := MultiMeshInstance3D.new()
		layer.material_override = _material
		if job.lod != NEAR or group >= 4:
			layer.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var batch := MultiMesh.new()
		batch.transform_format = MultiMesh.TRANSFORM_3D
		batch.mesh = _templates[group]
		batch.instance_count = poses.size()
		for i in poses.size():
			var pose: Transform3D = poses[i]
			var tile := Soil.Field.tile_of(pose.origin)
			if not _roots.has(tile):
				_roots[tile] = []
			var entry := {"batch":batch, "index":i, "pose":pose, "group":group}
			_roots[tile].append(entry)
			patch.entries.append(entry)
			_update_root(tile, entry)
		layer.multimesh = batch
		add_child(layer)
		patch.layers.append(layer)


func _remove(key: Vector2i) -> void:
	var patch: Dictionary = _patches[key]
	for layer in patch.layers:
		layer.hide()
		layer.queue_free()
	for entry in patch.entries:
		var tile := Soil.Field.tile_of(entry.pose.origin)
		_roots[tile].erase(entry)
		if _roots[tile].is_empty():
			_roots.erase(tile)
	_patches.erase(key)


func _update_root(tile: Vector3i, entry: Dictionary) -> void:
	var pose: Transform3D = entry.pose
	entry.hidden = _soil.field.cuts.has(tile) and _soil.distance(pose.origin) > 0.02
	if entry.hidden:
		pose.basis = Basis(Vector3.ZERO, Vector3.ZERO, Vector3.ZERO)
	entry.batch.set_instance_transform(entry.index, pose)


func _refresh(tiles: Dictionary) -> void:
	for tile in tiles:
		if _roots.has(tile):
			for entry in _roots[tile]:
				_update_root(tile, entry)
