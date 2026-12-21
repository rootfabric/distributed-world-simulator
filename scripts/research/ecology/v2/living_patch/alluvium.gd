extends RefCounted
## Only the native worker integrates the forest. A snapshot is 10000 sorted parcel records.
const BIN := "res://artifacts/living/alluvium.exe"
const COUNT := 250000
const GROUND := 52
const STEM := 38
const BASE := 1300
const BYTES := 420000000
const FAMILY := 29
enum { WET, WATER, SOIL, HUMUS, LOG, SHADOW, BUSH_MASS, DRY, MEADOW, TALL, FERN, FLOWERS }
enum { SPECIES, X, Z, GENE, AGE, MASS, HEIGHT, RADIUS, STRESS, GENERATION, BIRTHS, DX, DZ, LIMBS }
var data := PackedInt32Array()
var tiles := []
var tick := 0
var seed_value := 20260912
var drought := false
var error := ""
var pipe := {}
var metrics := PackedStringArray()
var transferred := 0
var changed := []
var soil_edits := []
var revisions := PackedInt64Array()
var revision := 0
var restores := 0
var paged := {}
var cache: FileAccess
var backing := "user://alluvium-page-%d-%d" % [OS.get_process_id(),get_instance_id()]

# Only the presentation copy is evicted. The worker still advances every parcel.
func evict(b: int):
	if paged.has(b) or tiles[b].size()==BASE:
		return
	if not cache:
		cache=FileAccess.open(backing,FileAccess.WRITE_READ)
	if not cache:
		return
	var raw: PackedByteArray = tiles[b].slice(BASE).to_byte_array()
	var compressed := raw.compress(FileAccess.COMPRESSION_ZSTD)
	if compressed.is_empty() or compressed.size()>=1024*STEM*4:
		return
	cache.seek(b*1024*STEM*4)
	if cache.store_buffer(compressed):
		paged[b]=Vector2i(compressed.size(),raw.size())
		tiles[b]=tiles[b].slice(0,BASE)

func tile_at(b: int,retain := true) -> PackedInt32Array:
	var tile: PackedInt32Array = tiles[b]
	if paged.has(b):
		var sizes: Vector2i = paged[b]
		cache.seek(b*1024*STEM*4)
		var bytes := cache.get_buffer(sizes.x).decompress(sizes.y,FileAccess.COMPRESSION_ZSTD)
		if bytes.size()!=sizes.y:
			error="Ошибка чтения участка"
			return PackedInt32Array()
		tile=tile.duplicate()
		tile.append_array(bytes.to_int32_array())
		if retain:
			tiles[b]=tile
			paged.erase(b)
	return tile

func close_cache():
	if cache:
		cache.close()
		cache=null
		DirAccess.remove_absolute(ProjectSettings.globalize_path(backing))
	paged.clear()

var temp := "user://alluvium-%d-%d" % [OS.get_process_id(),get_instance_id()]

func _init():
	var path := ProjectSettings.globalize_path(temp)
	if OS.execute(ProjectSettings.globalize_path(BIN),["init",str(seed_value),path,"0","normal"])!=0 or not restore(FileAccess.get_file_as_bytes(path)):
		error="Ошибка запуска M17"
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)

func shutdown():
	close_cache()
	stop_pipe()

func stop_pipe():
	if not pipe.is_empty():
		pipe.stdio.close()
		pipe.stderr.close()
		pipe.clear()

func snapshot() -> PackedByteArray:
	var header := data.duplicate()
	if header.is_empty():
		return PackedByteArray()
	header[7]=int(drought)
	var out := header.to_byte_array()
	for b in 10000:
		var tile := tile_at(b,false)
		if tile.is_empty():
			return PackedByteArray()
		out.append_array(PackedInt32Array([b,(tile.size()-BASE)/STEM]).to_byte_array())
		out.append_array(tile.to_byte_array())
	out.append_array(PackedInt32Array([-1]).to_byte_array())
	return out

func restore(bytes: PackedByteArray) -> bool:
	if bytes.size()<148 or bytes.size()>BYTES or bytes.size()%4 or bytes.decode_s32(0)!=1701:
		return false
	var next := []
	var offset := 144
	for b in 10000:
		if offset+8>bytes.size() or bytes.decode_s32(offset)!=b:
			return false
		var count := bytes.decode_s32(offset+4)
		offset+=8
		var end := offset+4*(BASE+count*STEM)
		if count<0 or count>1024 or end>bytes.size():
			return false
		next.append(bytes.slice(offset,end).to_int32_array())
		offset=end
	if offset+4!=bytes.size() or bytes.decode_s32(offset)!=-1:
		return false
	stop_pipe()
	return exchange(0,bytes,next)

func step(steps := 1) -> bool:
	if data.is_empty() or steps<1 or steps>1024:
		return false
	if exchange(steps,snapshot() if pipe.is_empty() else PackedByteArray(),tiles.duplicate()):
		return true
	error="Ошибка обмена M17"
	return false

func exchange(steps: int,state: PackedByteArray,next: Array) -> bool:
	if pipe.is_empty():
		pipe=OS.execute_with_pipe(ProjectSettings.globalize_path(BIN),["live"])
	if pipe.is_empty():
		return false
	if receive(steps,state,next):
		error=""
		return true
	stop_pipe()
	return false

func receive(steps: int,state: PackedByteArray,next: Array) -> bool:
	var channel: FileAccess = pipe.stdio
	if not channel.store_32(steps if state.is_empty() else -steps):
		return false
	if not state.is_empty() and not channel.store_buffer(state):
		return false
	if not channel.store_32(int(drought) if steps else state.decode_s32(28)):
		return false
	var size := channel.get_32()
	if size<148 or size>BYTES:
		return false
	var bytes := PackedByteArray()
	while bytes.size()<size:
		var chunk := channel.get_buffer(mini(65536,size-bytes.size()))
		if chunk.is_empty():
			return false
		bytes.append_array(chunk)
	var header := bytes.slice(0,144).to_int32_array()
	if header[0]!=1701 or header[2]!=(tick+steps if steps else state.decode_s32(8)):
		return false
	var offset := 144
	var edits := []
	var soils := []
	while offset+4<=size:
		var b := bytes.decode_s32(offset)
		offset+=4
		if b==-1:
			break
		if b<0 or b>=10000 or offset+4>size:
			return false
		var count := bytes.decode_s32(offset)
		offset+=4
		var end := offset+4*(BASE+maxi(count,0)*STEM)
		if count< -1 or count>1024 or end>size:
			return false
		var tile := bytes.slice(offset,end).to_int32_array()
		if count==-1:
			# External seed and water deliveries change queues but not the image.
			for j in 25:
				if tile[j*GROUND+35]!=next[b][j*GROUND+35]:
					soils.append(b)
					break
			tile.append_array(next[b].slice(BASE))
		else:
			edits.append(b)
		next[b]=tile
		offset=end
	var row := bytes.slice(offset).get_string_from_ascii().strip_edges().split(",")
	if row.size()!=(21 if steps else 62) or int(row[0])!=header[2]:
		return false
	transferred=size+state.size()+12
	changed=edits if steps else range(10000)
	if not steps:
		close_cache()
		revisions.resize(10000)
		restores+=1
	revision+=1
	if steps and data[34]!=header[34]:
		revisions.fill(revision)
	soil_edits=soils
	for b in soils:
		revisions[b]=revision
	for b in changed:
		revisions[b]=revision
		paged.erase(b)
	metrics=row
	data=header
	tiles=next
	tick=header[2]
	seed_value=header[1]
	drought=header[7]!=0
	return true

func stats() -> Array:
	var n := []
	n.resize(31)
	n.fill(0)
	for k in 16:
		var value := int(metrics[k+1])
		n[k+12]=value
		n[3 if k<6 else (1 if k<12 else 0)]+=value
	n[2]=int(metrics[17])
	n[10]=int(metrics[19])
	n[28]=int(metrics[18])
	n[29]=int(metrics[20])
	return n
