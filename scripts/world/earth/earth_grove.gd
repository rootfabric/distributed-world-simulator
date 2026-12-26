extends Node3D
## Client-only decoration, fixed in the range tangent frame. One seed per cell,
## independent of the order in which the two cameras visit the patches.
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
const BUDGET_US := 2900
const BUILDERS := 3
const PATCHES_PER_TASK := 10
enum { NEAR, LARGE, TALL, MEDIUM, SIMPLE, FRINGE, FAR, DISTANT, DISTANT_LARGE, DISTANT_TALL }
const LOD_MIN_HEIGHT := [0.0, 8.0, 11.0]

# The first six indices also select rows in the offline silhouette atlas.
enum { SPRUCE, PINE, BIRCH, OAK, HAZEL, ROSE, MEADOW, WOODLAND, PRAIRIE, STAND }
const TEMPLATES := [
	preload("res://assets/earth/treegen/spruce.res"),
	preload("res://assets/earth/treegen/pine.res"),
	preload("res://assets/earth/treegen/birch.res"),
	preload("res://assets/earth/treegen/oak.res"),
	preload("res://assets/earth/treegen/hazel.res"),
	preload("res://assets/earth/treegen/rose.res"),
	preload("res://assets/earth/treegen/meadow.res"),
	preload("res://assets/earth/treegen/woodland.res"),
	preload("res://assets/earth/treegen/prairie.res"),
	preload("res://assets/earth/treegen/stand.res"),
]

var _meters := Distance.DEFAULT_M
var _detail_scale := 1.0

var _soil: Soil
var _patches := {}
var _centers := {}
var _roots := {}
var _last_eye := Vector3.INF
var _queue := []
var _wanted := {}
var _builders: Array[Builder] = []
var _scheduled := {}
var _ready_patches := []


func bind(soil: Soil) -> void:
	if soil == _soil:
		return
	if _soil != null:
		_soil.rebuilt.disconnect(_refresh)
		_soil.surface_changed.disconnect(_change_surface)
	else:
		for i in BUILDERS:
			_builders.append(Builder.new())
		physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_soil = soil
	_centers.clear()
	_soil.rebuilt.connect(_refresh)
	_soil.surface_changed.connect(_change_surface)
	_change_surface(soil.map.relief)


func _change_surface(profile: Soil.Relief) -> void:
	_stop_builders()
	for key in _patches.keys():
		_remove(key)
	_centers.clear()
	_wanted.clear()
	for builder in _builders:
		builder._map.relief = profile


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
	if is_streaming():
		_advance(BUDGET_US)


func stream_status() -> Dictionary:
	var pending := _queue.size() + _scheduled.size()
	var detail := 0
	for id in _scheduled:
		detail += int(id.w <= TALL)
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
	_wanted = wanted
	for key in _patches.keys():
		if not wanted.has(key):
			_remove(key)


func _schedule(key: Vector3i, lod: int, distance: float, wanted: Dictionary, rings: Array) -> void:
	wanted[key] = lod
	if _patches.has(key) and _patches[key].lod == lod:
		return
	if _scheduled.has(Vector4i(key.x, key.y, key.z, lod)):
		return
	# After nearby crowns, fill gaps before refining an existing distant stand.
	var ring := int(distance / WIDTH)
	if lod >= SIMPLE and _patches.has(key):
		ring = mini(ring + SIDE, rings.size() - 1)
	rings[ring].append([key, lod])


func _ground(p: Vector2) -> Vector3:
	return _soil.map.point(p.x, 0.0, p.y)


func is_streaming() -> bool:
	return not _queue.is_empty() or not _scheduled.is_empty()


func _exit_tree() -> void:
	_stop_builders()


func _stop_builders() -> void:
	for builder in _builders:
		if builder.task >= 0:
			WorkerThreadPool.wait_for_task_completion(builder.task)
			builder.task = -1
			builder.jobs.clear()
	_scheduled.clear()
	_ready_patches.clear()
	_queue.clear()
	_last_eye = Vector3.INF


func _advance(budget_us: int) -> void:
	# Only the main thread touches the scene tree, soil and GPU resources.
	# At most two waves of work can be waiting for publication.
	var end := Time.get_ticks_usec() + budget_us
	for builder in _builders:
		if builder.task >= 0:
			if not WorkerThreadPool.is_task_completed(builder.task):
				continue
			WorkerThreadPool.wait_for_task_completion(builder.task)
			builder.task = -1
			for job in builder.jobs:
				if job.lod <= TALL:
					_ready_patches.push_front(job)
				else:
					_ready_patches.append(job)
			builder.jobs.clear()
		if _queue.is_empty():
			continue
		# Nearby jobs include up to eight extra plants per tree. Split them
		# across workers and leave headroom to bypass queued distant uploads.
		var urgent: bool = _queue.back()[1] <= TALL
		var limit := 4 if urgent else PATCHES_PER_TASK
		var capacity := BUILDERS * PATCHES_PER_TASK
		if _ready_patches.size() >= capacity and not urgent:
			continue
		var available := 2 * capacity - _scheduled.size()
		for i in mini(_queue.size(), mini(limit, available)):
			var request: Array = _queue.pop_back()
			var key: Vector3i = request[0]
			var id := Vector4i(key.x, key.y, key.z, request[1])
			_scheduled[id] = true
			builder.jobs.append({"id":id, "key":key, "lod":request[1], "groups":{}})
		if not builder.jobs.is_empty():
			builder.task = WorkerThreadPool.add_task(builder.build)
	while not _ready_patches.is_empty() and Time.get_ticks_usec() < end:
		var job: Dictionary = _ready_patches.pop_front()
		_scheduled.erase(job.id)
		# A turn, teleport or console change may have superseded this result.
		if _wanted.get(job.key, -1) == job.lod:
			_publish(job)


class Builder:
	const Forest = preload("res://scripts/world/planetary/generation/forest.gd")
	var _models: Dictionary = Forest.catalog().get("models", {}) if OS.get_environment("DWS_PLANET_SURFACE") == "1" else {}

	var task := -1
	var jobs := []
	var _map := Map.new()
	var _forest := FastNoiseLite.new()

	func _init() -> void:
		# Resolve lazy DEM loading on the main thread, outside the graded pad.
		# Each worker owns its detached sampler and shares only immutable images.
		_map.point(512, 0, 512)
		_forest.noise_type = FastNoiseLite.TYPE_PERLIN
		_forest.seed = SEED
		_forest.frequency = 1.0 / 148.0
		_forest.fractal_type = FastNoiseLite.FRACTAL_FBM
		_forest.fractal_octaves = 3
		_forest.fractal_gain = 0.46

	func build() -> void:
		for job in jobs:
			var key: Vector3i = job.key
			var base := Vector2i(key.x, key.y) * SIDE
			var lod: int = job.lod
			var stride := 2 if lod == FAR else 1
			for y in range(0, SIDE, stride):
				for x in range(0, SIDE, stride):
					var cell := base + Vector2i(x, y) * key.z
					if lod >= DISTANT:
						cell = _sample_cell(cell, MACRO)
					elif lod == FAR:
						cell = _far_cell(cell)
					_cluster(cell, lod, job.groups)

	func _far_cell(cell: Vector2i) -> Vector2i:
		# Floor to the block even on the negative sides of the range.
		var block := cell - Vector2i(posmod(cell.x, MACRO), posmod(cell.y, MACRO))
		var coarse := _sample_cell(block, MACRO)
		var pair := block + ((cell - block) / 2) * 2
		return coarse if (coarse - block) / 2 == (pair - block) / 2 else _sample_cell(pair, 2)


	func _sample_cell(start: Vector2i, stride: int) -> Vector2i:
		var pick := absi(hash(start)) % (stride * stride)
		return start + Vector2i(pick % stride, pick / stride)


	func _cluster(cell: Vector2i, lod: int, groups: Dictionary, legacy := false, restoring := false) -> void:
		var rng := RandomNumberGenerator.new()
		rng.seed = SEED + cell.x * 4096 + cell.y
		var delta := (Vector2(cell) + Vector2(0.5, 0.5)) * STEP
		delta += Vector2(rng.randf_range(-2.6, 2.6), rng.randf_range(-2.6, 2.6))
		var outside := delta.abs() - HALF
		var depth := maxf(outside.x, outside.y)
		if depth < 7.0 or delta.length_squared() > (RADIUS - 4.0) ** 2:
			return
		if not restoring and not legacy and not _models.is_empty() and delta.length_squared() > 2200.0*2200.0:
			if float(posmod(hash(cell),10000))/10000.0 < smoothstep(2200,3000,delta.length()):
				return
		if depth < 55 and (absf(delta.x) < 15.0 or absf(delta.y) < 11.0):
			return
		var p := CENTER + delta
		# Sample metres in the range frame, never patch indices or camera space.
		var cover := _cover(p)
		var tree := rng.randf() < cover
		if tree:
			var kind := rng.randi_range(SPRUCE, OAK)
			var height := rng.randf_range(6.0, 13.0)
			var width := height * (0.38 if kind < BIRCH else 0.52)
			if lod == FRINGE and height < 10 and _far_cell(cell) != cell:
				return
			if lod >= DISTANT and height < LOD_MIN_HEIGHT[lod - DISTANT]:
				return
			var detailed: bool = lod <= TALL and height >= LOD_MIN_HEIGHT[lod]
			var size := Vector3(width, height, width)
			if not legacy and not _models.is_empty():
				var species: String = ["spruce","pine","birch","oak"][kind]
				size = Forest.dimensions(_models[species], (height-6.0)/7.0, 0.5+0.4*cover)
			_place(groups, kind, p, rng, size, not detailed)
		if lod <= MEDIUM:
			_undergrowth(p, cover, depth, tree, lod, rng, groups)


	func _cover(p: Vector2) -> float:
		return smoothstep(-0.155, 0.09, _forest.get_noise_2dv(p))


	func _undergrowth(p: Vector2, cover: float, depth: float, tree: bool, lod: int,
			rng: RandomNumberGenerator, groups: Dictionary) -> void:
		# The transition band extends across the last trees into the clearing.
		# The fenced range is also a clearing, even in a dense forest patch.
		var edge := maxf(4.0 * cover * (1.0 - cover), 1.0 - smoothstep(7.0, 23.0, depth))
		var shrubs := int(rng.randf() < 0.08 + 0.38 * cover + 0.64 * edge)
		if rng.randf() < 0.55 * edge:
			shrubs += 1
		for j in shrubs:
			var kind := HAZEL if rng.randf() < 0.35 + 0.35 * cover else ROSE
			var size := rng.randf_range(0.78, 1.85)
			var offset := Vector2.RIGHT.rotated(rng.randf() * TAU) * rng.randf_range(1.6, 3.4)
			_place(groups, kind, p + offset, rng, Vector3.ONE * size, lod != NEAR)
		if lod != NEAR:
			return
		var tufts := rng.randi_range(2, 4) + roundi(edge * 5.0)
		var phase := rng.randf() * TAU
		for j in tufts:
			var kind := MEADOW
			if rng.randf() < edge * 0.52:
				kind = PRAIRIE
			elif rng.randf() < cover * 0.92:
				kind = WOODLAND
			var radius := rng.randf_range(1.1 if tree else 0.2, 3.5)
			var offset := Vector2.RIGHT.rotated(phase + j * 2.4) * radius
			var size := rng.randf_range(0.38, 0.67)
			_place(groups, kind, p + offset, rng, Vector3.ONE * size)


	func _place(groups: Dictionary, group: int, p: Vector2, rng: RandomNumberGenerator,
			size: Vector3, distant := false) -> void:
		var batch_id := STAND if distant else group
		var frame: Basis = _map.basis(p.x, p.y) * Basis(Vector3.UP, rng.randf() * TAU)
		if not groups.has(batch_id):
			groups[batch_id] = []
		var pose := Transform3D(frame.scaled_local(size), _map.point(p.x, 0.0, p.y))
		var entries: Array = groups[batch_id]
		entries.append({"tile":Soil.Field.tile_of(pose.origin), "pose":pose, "group":group,
			"index":entries.size(), "batch":null, "hidden":false})


func _publish(job: Dictionary) -> void:
	# Swap a complete patch, so a partially generated LOD never covers its predecessor.
	if _patches.has(job.key):
		_remove(job.key)
	var patch := {"lod":job.lod, "layers":[], "entries":[]}
	_patches[job.key] = patch
	for group in job.groups:
		var entries: Array = job.groups[group]
		var layer := MultiMeshInstance3D.new()
		if job.lod != NEAR or group >= HAZEL:
			layer.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var batch := MultiMesh.new()
		batch.transform_format = MultiMesh.TRANSFORM_3D
		batch.mesh = TEMPLATES[group]
		batch.use_custom_data = group == STAND
		batch.instance_count = entries.size()
		patch.entries.append_array(entries)
		for entry in entries:
			entry.batch = batch
			if group == STAND:
				batch.set_instance_custom_data(entry.index, Color(entry.group, 0, 0, 0))
			var tile: Vector3i = entry.tile
			if not _roots.has(tile):
				_roots[tile] = []
			_roots[tile].append(entry)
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
		var tile: Vector3i = entry.tile
		_roots[tile].erase(entry)
		if _roots[tile].is_empty():
			_roots.erase(tile)
	_patches.erase(key)


var removed_trees := {}


func hide_tree(at: Vector3) -> void:
	removed_trees[at] = true
	var tile := Soil.Field.tile_of(at)
	for entry in _roots.get(tile, []):
		if entry.pose.origin == at:
			_update_root(tile, entry)


func _update_root(tile: Vector3i, entry: Dictionary) -> void:
	var pose: Transform3D = entry.pose
	entry.hidden = removed_trees.has(pose.origin) or (_soil.field.cuts.has(tile) and _soil.distance(pose.origin) > 0.02)
	if entry.hidden:
		pose.basis = Basis(Vector3.ZERO, Vector3.ZERO, Vector3.ZERO)
	entry.batch.set_instance_transform(entry.index, pose)


func _refresh(tiles: Dictionary) -> void:
	for tile in tiles:
		if _roots.has(tile):
			for entry in _roots[tile]:
				_update_root(tile, entry)
