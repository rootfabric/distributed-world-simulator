extends RefCounted
## Two alternating slots. The previous generation survives a short write.
## A corrupt or foreign slot never replaces a valid regional image.
const MAGIC := 0x45525332
const LIMIT := 64 * 1024 * 1024


static func _digest(data: PackedByteArray) -> PackedByteArray:
	var context := HashingContext.new()
	context.start(HashingContext.HASH_SHA256)
	context.update(data)
	return context.finish()


static func write(root: String, snapshot: Dictionary) -> bool:
	var bytes := var_to_bytes(snapshot)
	if bytes.is_empty() or bytes.size()>LIMIT:
		return false
	var path := root.path_join("state-%d.bin" % (snapshot.serial%2))
	var file := FileAccess.open(path,FileAccess.WRITE)
	if file==null:
		return false
	file.store_32(MAGIC)
	file.store_32(bytes.size())
	file.store_buffer(_digest(bytes))
	file.store_buffer(bytes)
	file.flush()
	var ok := file.get_error()==OK and file.get_position()==40+bytes.size()
	file.close()
	return ok


static func latest(root: String,role: String) -> Dictionary:
	var best := {}
	for slot in 2:
		var path := root.path_join("state-%d.bin" % slot)
		if not FileAccess.file_exists(path):
			continue
		var file := FileAccess.open(path,FileAccess.READ)
		if file==null or file.get_length()<40 or file.get_32()!=MAGIC:
			continue
		var length := file.get_32()
		if length>LIMIT or length<1 or file.get_length()!=40+length:
			continue
		var digest := file.get_buffer(32)
		var data := file.get_buffer(length)
		if _digest(data)!=digest:
			continue
		var image = bytes_to_var(data)
		if not image is Dictionary or image.get("role")!=role or image.get("version")!=2:
			continue
		if image.get("serial",0)>best.get("serial",0) and image.serial%2==slot:
			best = image
	return best
