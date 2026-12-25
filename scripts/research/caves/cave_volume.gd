extends "res://scripts/world/earth/earth_excavation.gd"
## Stand voxel volume built on the simulation's EarthExcavation. Uses the same
## field.cuts, pages on disk (.v1), store, dig(), join_frames(), receive() and
## SHA256 checksum rule; _rebuild() runs our SurfaceNet-equivalent worker mesher
## in parallel with private buffers. No simulation file is modified.

const CaveFieldScript = preload("res://scripts/research/caves/cave_field.gd")
const HeightGrid = preload("res://scripts/research/caves/height_grid.gd")
const FastNet = preload("res://scripts/research/caves/fast_net.gd")

var rebuild_ms := 0.0
var last_meshed_tiles := 0
var last_total_tris := 0
var use_parallel := true
var use_fast_natural := true
var mesh_cell := 0.5

signal mesh_ready(full: bool, updated: Dictionary)

var _epoch := 0
var _jobs: Array = []


func _init() -> void:
	var cf = CaveFieldScript.new()
	cf.map = map
	cf.cell = mesh_cell
	field = cf
	use_fast_natural = true


static func _empty_tile_data(cuts_arr: PackedVector4Array) -> Dictionary:
	return {
		"vertices": PackedVector3Array(),
		"normals": PackedVector3Array(),
		"indices": PackedInt32Array(),
		"colors": PackedColorArray(),
		"depth": PackedFloat32Array(),
		"damage": PackedFloat32Array(),
		"cuts": cuts_arr,
	}


static func _build_slice(proto_field, keys: Array, lo: int, hi: int, out: Array, slot: int) -> void:
	# Private stamp copies for this worker's tiles only -> no shared atomic contention.
	var local_stamps := {}
	for i in range(lo, hi):
		var k: Vector3i = keys[i]
		local_stamps[k] = (proto_field.cuts.get(k, PackedVector4Array()) as PackedVector4Array).duplicate()
	var wm = FastNet.WorkerMesher.new()
	wm.setup_from_field(proto_field)
	wm.r_const = proto_field.RADIUS
	var part := {}
	for i in range(lo, hi):
		var key: Vector3i = keys[i]
		part[key] = wm.build(key, local_stamps[key])
	out[slot] = part


static func _build_private_job(snapshot: Dictionary, slice_stamps: Array, out: Array, slot: int) -> void:
	var wm = FastNet.WorkerMesher.new()
	wm.setup_from_snapshot(snapshot)
	var part := {}
	var stamps_map: Dictionary = slice_stamps[0]
	var keys: Array = slice_stamps[1]
	for k in keys:
		part[k] = wm.build(k, stamps_map.get(k, PackedVector4Array()))
	out[slot] = part


func snapshot_params() -> Dictionary:
	return {
		"grid_data": field.grid, "gw": field.grid_w, "gh": field.grid_h,
		"gx0": field.grid_x0, "gz0": field.grid_z0, "gstep": field.grid_step,
		"cell": field.cell, "r_const": field.RADIUS, "c_center": field.CENTER,
		"soil_metres": field._profiles.get("default", {}).get("metres", field.SOIL_DEPTH),
		"tint_soil": field.Materials.TYPES[field._profiles.get("default", {}).get("top", field.Materials.SOIL)].tint,
		"tint_rock": field.Materials.TYPES[field._profiles.get("default", {}).get("base", field.Materials.ROCK)].tint,
	}


func request_mesh_async(keys: Array, full: bool) -> void:
	_epoch += 1
	field.clear_cache()
	_ensure_grid_valid()
	var sorted_keys := keys.duplicate()
	sorted_keys.sort()
	if sorted_keys.is_empty():
		if full:
			tiles.clear()
			_digests.clear()
			checksum = ""
		mesh_ready.emit(full, {})
		return
	var slices := mini(16, sorted_keys.size())
	var out := []
	out.resize(slices)
	var slice_inputs := []
	slice_inputs.resize(slices)
	var ids := []
	for s in range(slices):
		var lo: int = s * sorted_keys.size() / slices
		var hi: int = (s + 1) * sorted_keys.size() / slices
		var sub_keys := sorted_keys.slice(lo, hi)
		var sm := {}
		for k: Vector3i in sub_keys:
			sm[k] = (field.cuts.get(k, PackedVector4Array()) as PackedVector4Array).duplicate()
		slice_inputs[s] = [sm, sub_keys]
	var snap := snapshot_params()
	var ctx := {"epoch": _epoch, "full": full, "ids": [], "out": out, "keys": sorted_keys, "t0": Time.get_ticks_msec()}
	for s in range(slices):
		var id := WorkerThreadPool.add_task(_build_private_job.bind(snap, slice_inputs[s], out, s), false, "cave_async_%d" % s)
		ctx.ids.append(id)
	_jobs.append(ctx)


func poll_jobs() -> void:
	if _jobs.is_empty():
		return
	var remaining := []
	for ctx: Dictionary in _jobs:
		var done := true
		for id: int in ctx.ids:
			if not WorkerThreadPool.is_task_completed(id):
				done = false
				break
		if not done:
			remaining.append(ctx)
			continue
		for id: int in ctx.ids:
			WorkerThreadPool.wait_for_task_completion(id)
		if int(ctx.epoch) != _epoch:
			continue
		var t_apply := Time.get_ticks_msec()
		var merged := {}
		for part: Dictionary in ctx.out:
			for k in part:
				merged[k] = part[k]
		var updated := {}
		var keys: Array = ctx.keys
		for key: Vector3i in keys:
			if not field.cuts.has(key):
				tiles.erase(key)
				_digests.erase(key)
				updated[key] = {}
				continue
			var data: Dictionary = merged.get(key, _empty_tile_data(field.cuts[key]))
			tiles[key] = data
			updated[key] = data
			_store_digest(key, data)
		_recompute_totals()
		rebuild_ms = float(Time.get_ticks_msec() - int(ctx.t0))
		mesh_ready.emit(bool(ctx.full), updated)
		var _ta := Time.get_ticks_msec() - t_apply
	_jobs = remaining


func _store_digest(key: Vector3i, data: Dictionary) -> void:
	var digest := HashingContext.new()
	digest.start(HashingContext.HASH_SHA256)
	digest.update(str(key).to_utf8_buffer())
	if not data.indices.is_empty():
		digest.update(data.vertices.to_byte_array())
		digest.update(data.indices.to_byte_array())
		digest.update(data.colors.to_byte_array())
	_digests[key] = digest.finish().hex_encode()


func _recompute_totals() -> void:
	last_total_tris = 0
	last_meshed_tiles = 0
	for data: Dictionary in tiles.values():
		if not data.is_empty() and not data.indices.is_empty():
			last_meshed_tiles += 1
			last_total_tris += data.indices.size() / 3
	var keys := _digests.keys()
	keys.sort()
	var hashes := PackedStringArray()
	for key in keys:
		if field.cuts.has(key):
			hashes.append(_digests[key])
	checksum = "".join(hashes).sha256_text() if not hashes.is_empty() else ""


func _rebuild(dirty: Dictionary) -> void:
	var t0 := Time.get_ticks_msec()
	_epoch += 1
	field.clear_cache()
	var dirty_keys := dirty.keys()
	dirty_keys.sort()
	var updated := {}
	var merged := {}

	if dirty_keys.is_empty():
		rebuild_ms = 0.0
		last_meshed_tiles = 0
		rebuilt.emit(updated)
		return

	if use_parallel and dirty_keys.size() >= 16:
		var slices := mini(16, dirty_keys.size())
		var out := []
		out.resize(slices)
		var ids := []
		for s in range(slices):
			var lo: int = s * dirty_keys.size() / slices
			var hi: int = (s + 1) * dirty_keys.size() / slices
			ids.append(WorkerThreadPool.add_task(_build_slice.bind(field, dirty_keys, lo, hi, out, s), false, "cave_vox_%d" % s))
		for id in ids:
			WorkerThreadPool.wait_for_task_completion(id)
		for part in out:
			for k in part:
				merged[k] = part[k]
	else:
		var arr := [merged]
		_build_slice(field, dirty_keys, 0, dirty_keys.size(), arr, 0)
		merged = arr[0]

	last_total_tris = 0
	last_meshed_tiles = 0
	for key: Vector3i in dirty_keys:
		if not field.cuts.has(key):
			tiles.erase(key)
			_digests.erase(key)
			updated[key] = {}
			continue
		var data: Dictionary = merged.get(key, _empty_tile_data(field.cuts[key]))
		tiles[key] = data
		updated[key] = data
		if not data.indices.is_empty():
			last_meshed_tiles += 1
			last_total_tris += data.indices.size() / 3
		var digest := HashingContext.new()
		digest.start(HashingContext.HASH_SHA256)
		digest.update(str(key).to_utf8_buffer())
		if not data.indices.is_empty():
			digest.update(data.vertices.to_byte_array())
			digest.update(data.indices.to_byte_array())
			digest.update(data.colors.to_byte_array())
		_digests[key] = digest.finish().hex_encode()
	field.clear_cache()
	var keys := _digests.keys()
	keys.sort()
	var hashes := PackedStringArray()
	for key in keys:
		if field.cuts.has(key):
			hashes.append(_digests[key])
	checksum = "".join(hashes).sha256_text() if not hashes.is_empty() else ""
	rebuild_ms = Time.get_ticks_msec() - t0
	rebuilt.emit(updated)


func prepare_field_for_rect(surface_key: String, rect: Rect2, margin := 35.0, grid_step := 0.5) -> float:
	_set_surface(surface_key)
	field.cell = mesh_cell
	var r := rect.grow(margin)
	var t0 := Time.get_ticks_msec()
	var g: Dictionary = HeightGrid.compute(map, r.position.x, r.position.y, r.end.x, r.end.y, grid_step)
	if not g.is_empty() and int(g.get("w", 0)) >= 2 and int(g.get("h", 0)) >= 2 and (g.get("data", PackedFloat32Array()) as PackedFloat32Array).size() >= int(g.w) * int(g.h):
		field.grid = g.data
		field.grid_w = int(g.w)
		field.grid_h = int(g.h)
		field.grid_x0 = float(g.x0)
		field.grid_z0 = float(g.z0)
		field.grid_step = float(g.step)
	else:
		_ensure_grid_valid(Rect2(r.position, r.size))
	field.fast_natural = use_fast_natural
	field._sync_grid_ref()
	field.clear_cache(true)
	return float(Time.get_ticks_msec() - t0)


func _ensure_grid_valid(rect := Rect2()) -> void:
	# Main-thread safety net: never launch worker meshing against an empty/short grid.
	if field.grid_w >= 2 and field.grid_h >= 2 and field.grid.size() >= field.grid_w * field.grid_h:
		return
	var r := rect
	if r.size.x < 40.0 or r.size.y < 40.0:
		r = Rect2(Vector2(-180.0, -180.0), Vector2(360.0, 360.0))
	var step := 0.5
	var gw := int(ceil(r.size.x / step)) + 1
	var gh := int(ceil(r.size.y / step)) + 1
	var data := PackedFloat32Array()
	data.resize(gw * gh)
	for iz in range(gh):
		var z := r.position.y + float(iz) * step
		for ix in range(gw):
			var x := r.position.x + float(ix) * step
			data[iz * gw + ix] = float(map.surface(Vector3(x, 6371969.0, z).normalized()))
	field.grid = data
	field.grid_w = gw
	field.grid_h = gh
	field.grid_x0 = r.position.x
	field.grid_z0 = r.position.y
	field.grid_step = step
	field.fast_natural = true
	field._sync_grid_ref()


# Write generated pages as standard .v1 voxel pages and stream them into this
# EarthExcavation volume via the native open()/focus() path.
func load_pages_from_generator(pages: Dictionary, base_folder: String, surface_key: String) -> bool:
	var dir_path: String = _path(surface_key, base_folder)
	if DirAccess.make_dir_recursive_absolute(dir_path) != OK:
		return false
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return false
	var strict_re := RegEx.create_from_string("^-?[0-9]+_-?[0-9]+_-?[0-9]+[.]v1$")
	for name in dir.get_files():
		if strict_re.search(name) == null:
			continue
		if DirAccess.remove_absolute(dir_path.path_join(name)) != OK:
			return false
	for chunk: Vector3i in pages:
		var pts: Array = pages[chunk]
		var file := FileAccess.open(dir_path.path_join("%d_%d_%d.v1" % [chunk.x, chunk.y, chunk.z]), FileAccess.WRITE)
		if file == null:
			return false
		for start in range(0, pts.size(), 4096):
			file.store_buffer(Pages.encode(chunk, pts.slice(start, start + 4096)))
		file.close()
	if not open(base_folder, surface_key):
		return false
	var focus_points := []
	for chunk: Vector3i in pages:
		focus_points.append((Vector3(chunk) + Vector3.ONE * 0.5) * Field.CHUNK)
	if focus_points.is_empty():
		_replace({}, store.revision)
		return true
	return focus(focus_points) != "error"


# Build synchronously on a pure in-memory page set (for tests and comparison).
func install_pages_memory(pages: Dictionary, surface_key: String) -> void:
	_set_surface(surface_key)
	var merged := {}
	for k in pages:
		merged[k] = pages[k]
	_replace(merged, int(pages.size()))
	active_cuts = 0
	for v in pages.values():
		active_cuts += v.size()


func finish_all_jobs() -> void:
	for ctx: Dictionary in _jobs:
		for id: int in ctx.ids:
			WorkerThreadPool.wait_for_task_completion(id)
	_jobs.clear()


func trace_ray(origin: Vector3, dir: Vector3, max_dist: float) -> Vector3:
	return trace(origin, dir.normalized(), max_dist)


# Writes generated pages to .v1 files, opens them through the native store, reads
# them back with Pages.decode into field.cuts/pages (proving disk round-trip), and
# meshes asynchronously on WorkerThreadPool (non-blocking for the UI).
func load_pages_async_disk(pages: Dictionary, base_folder: String, surface_key: String) -> bool:
	var dir_path: String = _path(surface_key, base_folder)
	if DirAccess.make_dir_recursive_absolute(dir_path) != OK:
		return false
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return false
	var strict_re := RegEx.create_from_string("^-?[0-9]+_-?[0-9]+_-?[0-9]+[.]v1$")
	for name in dir.get_files():
		if strict_re.search(name) == null:
			continue
		if DirAccess.remove_absolute(dir_path.path_join(name)) != OK:
			return false
	for chunk: Vector3i in pages:
		var pts: Array = pages[chunk]
		var file := FileAccess.open(dir_path.path_join("%d_%d_%d.v1" % [chunk.x, chunk.y, chunk.z]), FileAccess.WRITE)
		if file == null:
			return false
		for start in range(0, pts.size(), 4096):
			file.store_buffer(Pages.encode(chunk, pts.slice(start, start + 4096)))
		file.close()
	if not open(base_folder, surface_key):
		return false
	_epoch += 1
	field.pages = {}
	field.cuts = {}
	var dirty := {}
	active_cuts = 0
	# Let add_cut populate both field.pages and field.cuts (same as _replace).
	for chunk: Vector3i in pages:
		var raw := FileAccess.get_file_as_bytes(store.path(chunk))
		var pts := Pages.decode(chunk, raw)
		if pts.is_empty() and not pages[chunk].is_empty():
			return false
		for mm: Vector3 in pts:
			field.add_cut(mm, dirty)
			active_cuts += 1
	revision = store.revision
	last = {}
	# Clear previous tile cache that belonged to an earlier cave.
	tiles.clear()
	_digests.clear()
	request_mesh_async(dirty.keys(), true)
	return true
