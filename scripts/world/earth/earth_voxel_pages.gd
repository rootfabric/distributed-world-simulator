extends RefCounted
## A page owns the centres in one half-open 16 m cube. Coordinates on disk
## and in checkpoints are local millimetres, never a planet-sized int32.
const Field = preload("res://scripts/research/surface_cave/earth_field.gd")
const WIDTH := Field.CHUNK * 1000
const RECORD := 6
var root := ""
var projection = null
var revision := 0
var pad_edited := false
var _interest := {}


func _track_page(key: Vector3i) -> void:
	# Keep the whole graded range and its supporting ground intact during
	# live switches. Include the halo of pages on the edge of the pad.
	var delta := (Vector3(key) + Vector3.ONE * .5) * Field.CHUNK - Vector3(0, 0, -60)
	if Vector2(delta.x, delta.z).length() < 150. and absf(delta.y) < 170.:
		pad_edited = true


static func key_for(mm: Vector3) -> Vector3i:
	return Vector3i((mm / WIDTH).floor())


static func encode(key: Vector3i, points: Array) -> PackedByteArray:
	var data := PackedByteArray()
	data.resize(RECORD * points.size())
	var i := 0
	for mm: Vector3 in points:
		var local := Vector3i(mm - Vector3(key)*WIDTH)
		for axis in 3:
			data.encode_u16(i, local[axis])
			i += 2
	return data


static func decode(key: Vector3i, data: PackedByteArray) -> Array:
	var result := []
	if data.size() % RECORD or key.x < -410000 or key.x > 410000 or key.z < -410000 or key.z > 410000 or key.y < -810000 or key.y > 10000:
		return result
	for i in range(0, data.size(), RECORD):
		var local := Vector3(data.decode_u16(i),data.decode_u16(i+2),data.decode_u16(i+4))
		if local[local.max_axis_index()] >= WIDTH:
			return []
		result.append(Vector3(key)*WIDTH + local)
	return result


func open(folder: String) -> bool:
	root = folder
	if root.is_empty():
		return true
	if DirAccess.make_dir_recursive_absolute(root) != OK:
		return false
	# Recovery needs just lengths, not meshes or the history of distant pages.
	var dir := DirAccess.open(root)
	if dir == null:
		return false
	for name in dir.get_files():
		if not name.ends_with(".v1"):
			continue
		var page := FileAccess.open(root.path_join(name), FileAccess.READ)
		if page == null or page.get_length() % RECORD:
			return false
		var parts := name.get_basename().split("_")
		if parts.size() != 3:
			return false
		_track_page(Vector3i(int(parts[0]), int(parts[1]), int(parts[2])))
		revision += int(page.get_length()/RECORD)
	return true


# Rotate the whole store, including pages outside both clients' streaming
# windows. Refuse to move anything except a dedicated voxel directory.
func reset() -> bool:
	if not root.is_empty() and revision > 0:
		var dir := DirAccess.open(root)
		if dir == null or not dir.get_directories().is_empty():
			return false
		var page := RegEx.create_from_string("^-?[0-9]+_-?[0-9]+_-?[0-9]+[.]v1$")
		for name in dir.get_files():
			if page.search(name) == null:
				return false
		var archive := root.trim_suffix("/") + ".backup-" + Crypto.new().generate_random_bytes(8).hex_encode()
		dir = null
		if DirAccess.rename_absolute(root,archive) != OK:
			return false
		if DirAccess.make_dir_absolute(root) != OK:
			if DirAccess.rename_absolute(archive,root) != OK:
				push_error("EARTH_VOXEL_RECOVERY_REQUIRED " + archive)
			return false
		print("[earth_reset] terrain backup ",archive)
	pad_edited = false
	_interest.clear()
	revision = 0
	return true


func path(key: Vector3i) -> String:
	return root.path_join("%d_%d_%d.v1" % [key.x,key.y,key.z])


func append(mm: Vector3) -> bool:
	if not root.is_empty():
		var key := key_for(mm)
		var file := path(key)
		var page := FileAccess.open(file, FileAccess.READ_WRITE if FileAccess.file_exists(file) else FileAccess.WRITE)
		if page == null:
			return false
		page.seek_end()
		if not page.store_buffer(encode(key,[mm])):
			return false
		page.flush()
		if page.get_error() != OK:
			return false
	_track_page(key_for(mm))
	revision += 1
	return true


func window(points: Array, current: Dictionary) -> Dictionary:
	if root.is_empty() or points.is_empty():
		return {}
	var wanted := {}
	for point: Vector3 in points:
		var center := Field.chunk_of(point)
		for z in range(-1,2):
			for y in range(-1,2):
				for x in range(-1,2):
					wanted[center + Vector3i(x,y,z)] = true
	if wanted == _interest:
		return {}
	var selected := {}
	var changed := false
	for key in wanted:
		if current.has(key):
			selected[key] = current[key]
		else:
			# Only cold pages are read. Live edits arrive through the region
			# channel. The projection path is never opened for writing here.
			for source in [self,projection]:
				if source==null or not FileAccess.file_exists(source.path(key)):
					continue
				var decoded := decode(key,FileAccess.get_file_as_bytes(source.path(key)))
				if decoded.is_empty():
					return {"error":true}
				if not selected.has(key):
					selected[key] = []
				selected[key].append_array(decoded)
				changed = true
	_interest = wanted
	return {"pages":selected} if changed or selected.size() != current.size() else {}
