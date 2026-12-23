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
const Distance = preload("render_distance.gd")
const MACRO := 4
const BUDGET_US := 1800
enum { NEAR, LARGE, TALL, MEDIUM, SIMPLE, FRINGE, FAR, DISTANT, DISTANT_LARGE, DISTANT_TALL }
const LOD_MIN_HEIGHT := [0.0, 8.0, 11.0]

var _meters := Distance.DEFAULT_M
var _detail_scale := 1.0

var _soil: Soil
var _surface: Callable
var _material := StandardMaterial3D.new()
var _templates := []
var _patches := {}
var _centers := {}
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
		_material.albedo_color = Color(0.79, 0.81, 0.74)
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
			Shapes.new().tree(0, 371, -32, true), Shapes.new().tree(3, 805, 26, true),
			Shapes.new().tree(1, 210, 17, true), Shapes.new().tree(4, 539, -11, true),
		]
	_soil = soil
	_surface = surface
	_centers.clear()
	_soil.rebuilt.connect(_refresh)
	_refresh(_roots)


func set_distance(meters: int) -> void:
	_meters = meters
	# Bound detailed geometry at high settings while the horizon keeps growing.
	_detail_scale = sqrt(float(meters) / Distance.DEFAULT_M)
	_last_eye = Vector3.INF


func _local_lod(distance: float) -> int:
	var d := distance / _detail_scale
	if d < 128:
		return NEAR
	if d < 172:
		return LARGE
	if d < 216:
		return TALL
	if d < 330:
		return MEDIUM
	if d < 480:
		return SIMPLE
	if d < 650:
		return FRINGE
	return FAR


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


func stream_status() -> Dictionary:
	var pending := _queue.size() + int(not _job.is_empty())
	var detail := int(not _job.is_empty() and _job.lod <= TALL)
	for request in _queue:
		detail += int(request[1] <= TALL)
	return {"pending":pending, "detail":detail, "loaded":_patches.size(),
		"distance_m":_meters, "frame":Engine.get_process_frames()}


func _center(point: Vector2) -> Vector3:
	# Fixed grid in the immutable DEM. Dig updates are handled per root.
	if not _centers.has(point):
		_centers[point] = _ground(point + CENTER)
	return _centers[point]


func _plan(eye: Vector3) -> void:
	_last_eye = eye
	_queue.clear()
	var wanted := {}
	var offset := Vector2(eye.x, eye.z) - CENTER
	var horizon := Distance.tree_range(_meters, 13)
	var draw := minf(1280, 1024 * _detail_scale)
	if offset.length() < RADIUS + horizon:
		# Partition the disc once. A macro square is either one sparse batch
		# or sixteen local patches. Their cell domains never overlap.
		var rings := []
		for i in int(horizon / WIDTH) + MACRO + 1:
			rings.append([])
		var size := WIDTH * MACRO
		var span := ceili(RADIUS / size)
		for x in range(-span, span):
			for z in range(-span, span):
				var base := Vector2i(x, z) * MACRO
				var center := (Vector2(base) + Vector2.ONE * (MACRO * 0.5)) * WIDTH
				if center.length_squared() > (RADIUS + size * 0.71) ** 2:
					continue
				var distance := center.distance_to(offset)
				if distance >= draw:
					if distance > horizon:
						continue
					var spatial := eye.distance_to(_center(center))
					if spatial > horizon:
						continue
					var tier := DISTANT
					if spatial > Distance.tree_range(_meters, 9.5):
						tier = DISTANT_TALL
					elif spatial > Distance.tree_range(_meters, 6):
						tier = DISTANT_LARGE
					_schedule(Vector3i(base.x, base.y, MACRO), tier, distance, wanted, rings)
					continue
				for i in MACRO:
					for j in MACRO:
						var key := base + Vector2i(i, j)
						var point := (Vector2(key) + Vector2.ONE * 0.5) * WIDTH
						if point.length_squared() > (RADIUS + WIDTH) ** 2:
							continue
						var d := point.distance_to(offset)
						var spatial := eye.distance_to(_center(point))
						if spatial > horizon:
							continue
						var lod := _local_lod(spatial)
						_schedule(Vector3i(key.x, key.y, 1), lod, d, wanted, rings)
		rings.reverse()
		for ring in rings:
			_queue.append_array(ring)
	if not _job.is_empty() and wanted.get(_job.key, -1) != _job.lod:
		_job = {}
	for key in _patches.keys():
		if not wanted.has(key):
			_remove(key)


func _schedule(key: Vector3i, lod: int, distance: float, wanted: Dictionary, rings: Array) -> void:
	wanted[key] = lod
	if _patches.has(key) and _patches[key].lod == lod:
		return
	if not _job.is_empty() and key == _job.key and lod == _job.lod:
		return
	rings[int(distance / WIDTH)].append([key, lod])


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
		var key: Vector3i = _job.key
		var base := Vector2i(key.x, key.y) * SIDE
		# One random cell per 4x4 block persists into the horizon.
		# At FAR keep one per 2x2, always including the coarser choice.
		if _job.lod >= DISTANT:
			var block := base + local * MACRO
			_cluster(_sample_cell(block, MACRO), _job.lod, _job.groups)
		elif _job.lod == FAR:
			if local.x % 2 == 0 and local.y % 2 == 0:
				_cluster(_far_cell(base + local), FAR, _job.groups)
		else:
			_cluster(base + local, _job.lod, _job.groups)
		_job.cell += 1
		if _job.cell == SIDE * SIDE:
			_publish(_job)
			_job = {}


func _far_cell(cell: Vector2i) -> Vector2i:
	# Floor to the block even on the negative sides of the range.
	var block := cell - Vector2i(posmod(cell.x, MACRO), posmod(cell.y, MACRO))
	var coarse := _sample_cell(block, MACRO)
	var pair := block + ((cell - block) / 2) * 2
	return coarse if (coarse - block) / 2 == (pair - block) / 2 else _sample_cell(pair, 2)


func _sample_cell(start: Vector2i, stride: int) -> Vector2i:
	var pick := absi(hash(start)) % (stride * stride)
	return start + Vector2i(pick % stride, pick / stride)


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
	var density := 0.76 + 0.34 * sin(delta.x * 0.053) * cos(delta.y * 0.047)
	if rng.randf() > density:
		return
	var kind := rng.randi_range(0, 3)
	var height := rng.randf_range(6.0, 13.0)
	var width := height * (0.38 if kind < 2 else 0.52)
	if lod == FRINGE and height < 10 and _far_cell(cell) != cell:
		return
	if lod >= DISTANT and height < LOD_MIN_HEIGHT[lod - DISTANT]:
		return
	var shape := 10
	if lod <= TALL and height >= LOD_MIN_HEIGHT[lod]:
		shape = kind
	elif lod <= MEDIUM:
		shape = 11 + kind
	elif lod <= FRINGE:
		shape = 8 + int(kind >= 2)
	var p := CENTER + delta
	_place(groups, shape, p, rng, Vector3(width, height, width))
	var count := 8 if lod == NEAR else (1 if lod <= MEDIUM else 0)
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


func _remove(key: Vector3i) -> void:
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
