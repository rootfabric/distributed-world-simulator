extends RefCounted
## One instance per serial lane. No scene nodes or physics calls in workers.
const Layers = preload("../generation/surface_layers.gd")
const Volume = preload("../generation/planet_volume.gd")
const Patch = preload("../generation/terrain_patch.gd")
const Plants = preload("../generation/planting.gd")
const TILE := 0
const OVERVIEW := 1
const GROVE := 2
const CROWNS := 3
const Chart = preload("res://scripts/world/earth/earth_voxel_map.gd")
const MAX_BYTES := 1024 * 1024
var body: Layers.Generator
var volume: Volume
var identity := ""
var task := -1
var key := Vector4i()
var scope := ""
var result := {}
var _job := {}


func start(address: Vector4i, version: String, profile: Dictionary, edits: Dictionary, directory: String) -> void:
	key = address
	scope = version
	_job = {"profile": profile, "edits": edits, "dir": directory}
	task = WorkerThreadPool.add_task(_run, address.w < GROVE, "Planet surface")


func collect() -> bool:
	if task < 0 or not WorkerThreadPool.is_task_completed(task):
		return false
	WorkerThreadPool.wait_for_task_completion(task)
	task = -1
	return true


func stop() -> void:
	if task >= 0:
		WorkerThreadPool.wait_for_task_completion(task)
		task = -1


static func digest(bytes: PackedByteArray) -> PackedByteArray:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(bytes)
	return ctx.finish()


func crown_path(address: Vector4i) -> String:
	# A bounded direct map. The checksum, scope and full address validate every hit.
	var slot := posmod(scope.hash()+address.x*7919+address.y+address.z*257,65536)
	return _job.dir.path_join("forest-%d.bin" % slot)


static var _writer := Mutex.new()


static func _store(target: String, bytes: PackedByteArray) -> void:
	_writer.lock()
	var file := FileAccess.open(target,FileAccess.WRITE)
	if file != null:
		file.store_buffer(digest(bytes))
		file.store_buffer(bytes)
		file.close()
	_writer.unlock()


func path() -> String:
	if key.w == CROWNS:
		return crown_path(key)
	# Direct-mapped, bounded disk cache. Adjacent tiles have distinct slots.
	var side := 8 if key.w == TILE else 16
	var slot := posmod(key.x, side) + side * (posmod(key.y, side) + side * posmod(key.z, side))
	slot = posmod(slot + scope.hash(), side * side * side)
	return _job.dir.path_join("%d-%d.bin" % [key.w, slot])


func _read() -> PackedByteArray:
	if _job.dir.is_empty() or not FileAccess.file_exists(path()):
		return PackedByteArray()
	var file := FileAccess.open(path(), FileAccess.READ)
	if file == null or file.get_length() <= 32 or file.get_length() > MAX_BYTES + 32:
		return PackedByteArray()
	var checksum := file.get_buffer(32)
	var bytes := file.get_buffer(file.get_length() - 32)
	if digest(bytes) != checksum:
		return PackedByteArray()
	var packet = bytes_to_var(bytes)
	if packet is Dictionary and packet.get("scope") == scope and packet.get("key") == key:
		return bytes
	return PackedByteArray()


func _run() -> void:
	result = {}
	var bytes := _read()
	var cached := not bytes.is_empty()
	if not cached:
		if identity != scope:
			if body == null:
				body = Layers.create(_job.profile)
			if body == null:
				return
			volume = Volume.new(body)
			if not volume.restore(_job.edits):
				return
			identity = scope
		var data := _build(Vector3i(key.x, key.y, key.z))
		if data.is_empty():
			return
		bytes = var_to_bytes({"scope": scope, "key": key, "data": data})
		if bytes.size() > MAX_BYTES:
			return
		if not _job.dir.is_empty():
			_store(path(),bytes)
	var faces := PackedVector3Array()
	if key.w == TILE:
		var tile: Dictionary = bytes_to_var(bytes).data
		for idx in tile.indices:
			faces.append(tile.vertices[idx])
	result = {"bytes": bytes, "faces": faces, "cached": cached}
	if key.w == GROVE:
		var grove: Dictionary = bytes_to_var(bytes).data
		result.origin = grove.origin
		result.obstacles = grove.obstacles
		result.trunks = grove.trunks
		if not cached and _job.profile.terrain.has("overlay_m") and not _job.dir.is_empty():
			var address := Vector4i(key.x,key.y,key.z,CROWNS)
			var path_lod := crown_path(address)
			var summary := var_to_bytes({"scope":scope,"key":address,"data":{"origin":grove.origin,"trunks":grove.trunks}})
			_store(path_lod,summary)


func _build(cell: Vector3i) -> Dictionary:
	if key.w == TILE:
		var centre := (Vector3(cell) + Vector3.ONE * 0.5) * Volume.Samples.TILE
		if (volume.field == null or not volume.window.grow(-2).has_point(centre)) and not volume.focus(centre, 20):
			return {}
		var tile := volume.tile(cell)
		if tile.is_empty():
			return {}
		return {"origin": tile.origin, "vertices": tile.vertices, "indices": tile.indices,
			"normals": tile.normals, "colors": tile.colors}
	var level := Plants.level(body)
	if key.w == OVERVIEW:
		if _job.profile.terrain.has("overlay_m"):
			return Patch.build(body, cell, level, 32, 0, true)
		var patch := Patch.build(body, cell, level, 32)
		patch.normals = Patch.vertex_normals(patch)
		return patch
	var up := Layers.Generator.center(cell, level)
	var origin := up * (body.radius_m() + body.terrain.height(up))
	if not volume.focus(origin, 64):
		return {}
	var groups := {}
	var trunks := {}
	var obstacles := PackedVector4Array()
	var east := up.cross(Vector3.UP if absf(up.y) < 0.95 else Vector3.RIGHT).normalized()
	var north := east.cross(up)
	var frame := Basis(east, up, north)
	for item in Plants.page(body, cell, key.w == CROWNS):
		if _job.profile.terrain.has("overlay_m"):
			var distance: float = item.point.normalized().distance_to(Chart.direction(0,-60)) * Chart.RADIUS
			if distance < 3000 and float(posmod(String(item.id).hash(),10000))/10000.0 >= smoothstep(2200,3000,distance):
				continue
		if not volume.window.has_point(item.point) and not volume.focus(item.point, 64):
			return {}
		if not Plants.supported(item, volume):
			continue
		if not groups.has(item.kind):
			groups[item.kind] = PackedFloat32Array()
		var basis: Basis = frame * Basis(Vector3.UP, item.yaw).scaled_local(item.size)
		var offset: Vector3 = item.point - origin
		if item.mode == "trunk" and _job.profile.terrain.has("overlay_m"):
			# Earth level 17, six faces, 256 canopy candidates per page.
			var slot := int(String(item.id).get_slice("/flora3/", 1))
			var id := Vector2i((1 << 30) | (cell.x << 17) | cell.y, (cell.z << 8) | slot)
			# Keep the original Earth IDs for existing saves. Alternate profiles
			# have independent trees, even when the candidate slot is the same.
			if _job.profile.relief_mode != "drain" or int(_job.profile.seed) != 20260726:
				var digest_hex := ("%s/%s/%s" % [_job.profile.relief_mode, int(_job.profile.seed), item.id]).sha256_text()
				id = Vector2i((1 << 29) | digest_hex.left(7).hex_to_int(), digest_hex.substr(7,7).hex_to_int())
			trunks[id] = [item.kind, groups[item.kind].size() / 12, Transform3D(basis, item.point)]
		if item.kind == "stone":
			offset += up * item.size.y * 0.21
		if item.mode != "visual":
			# Positive height identifies a trunk, negative diameter a resting rock.
			obstacles.append(Vector4(offset.x, offset.y, offset.z, item.size.y if item.mode == "trunk" else -item.size.y))
		# Godot MultiMesh 3D buffer: three rows of the local 3 x 4 transform.
		groups[item.kind].append_array(PackedFloat32Array([
			basis.x.x, basis.y.x, basis.z.x, offset.x,
			basis.x.y, basis.y.y, basis.z.y, offset.y,
			basis.x.z, basis.y.z, basis.z.z, offset.z]))
	if key.w == CROWNS:
		return {"origin": origin, "trunks": trunks}
	return {"origin": origin, "groups": groups, "obstacles": obstacles, "trunks": trunks}
