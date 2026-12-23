extends RefCounted
## Only edits are durable. Each immutable prefix is at most 32 strokes.
## Publish a replacement segment before applying an edit or telling clients.
const CAP := 32
const LIMIT := 32768
var root := ""
var version := 0
var tail: Array = []
var pages: Array[PackedByteArray] = []


func file(index: int) -> String:
	return root.path_join("%010d.moon" % index)


func open(path: String, apply: Callable) -> bool:
	if path.is_empty():
		return true
	root = path+".strokes-v1"
	if DirAccess.make_dir_recursive_absolute(root) != OK:
		return false
	var files := DirAccess.get_files_at(root)
	files.sort()
	for name in files:
		if not name.ends_with(".moon"):
			continue
		if file(pages.size()) != root.path_join(name) or version % CAP != 0:
			return false
		var bytes := FileAccess.get_file_as_bytes(file(pages.size()))
		var edits := decode(bytes,version)
		if edits.is_empty():
			return false
		for edit in edits:
			apply.call(edit)
		version += edits.size()
		tail = edits
		pages.append(bytes)
	return true


static func encode(start: int, edits: Array) -> PackedByteArray:
	var bytes := var_to_bytes([start,edits])
	var hash := HashingContext.new()
	hash.start(HashingContext.HASH_SHA256)
	hash.update(bytes)
	bytes.append_array(hash.finish())
	return bytes


static func decode(bytes: PackedByteArray,start: int) -> Array:
	if bytes.size() <= 32 or bytes.size() > LIMIT:
		return []
	var raw := bytes.slice(0,bytes.size()-32)
	var hash := HashingContext.new()
	hash.start(HashingContext.HASH_SHA256)
	hash.update(raw)
	if bytes.slice(bytes.size()-32) != hash.finish():
		return []
	var row = bytes_to_var(raw)
	if not row is Array or row.size() != 2 or row[0] != start or not row[1] is Array or row[1].size() > CAP:
		return []
	for op in row[1]:
		if not op is Array or op.size() != 4 or not op[0] is Vector3 or not op[0].is_finite() \
				or op[0].length() > 3700000000. or not op[1] is int or absi(op[1]) > 1000 \
				or op[1] == 0 or not op[2] is String or not op[3] is int:
			return []
	return row[1]


func append(edit: Array) -> bool:
	var index := int(version/CAP)
	var next: Array = [] if version % CAP == 0 else tail.duplicate()
	next.append(edit)
	var bytes := encode(index*CAP,next)
	if not root.is_empty():
		var dst := file(index)
		var f := FileAccess.open(dst+".tmp",FileAccess.WRITE)
		if f == null or not f.store_buffer(bytes):
			return false
		f.flush()
		var ok := f.get_error() == OK
		f.close()
		if not ok or DirAccess.rename_absolute(dst+".tmp",dst) != OK:
			return false
	if pages.size() == index:
		pages.append(bytes)
	else:
		pages[index] = bytes
	tail = next
	version += 1
	return true
