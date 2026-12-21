extends RefCounted
## Binary transport for canopy.cpp. Only the kernel advances the model.
const COUNT := 4096
const GROUND := 39
const STEM := 21
const BASE := 10+GROUND*COUNT
const BYTES := (BASE+STEM*COUNT)*4
const BIN := "res://artifacts/living/canopy.exe"
enum { WET, WATER, BED, DOWN, SOIL, HUMUS, LOG, SHADOW, BUSH, BUSH_MASS, BUSH_AGE,
	BX, BZ, CLONE, BRUSH, EXPIRES, DRY, MEADOW, TALL, FERN, AGE0, AGE1, AGE2, AGE3, FLOWERS }
enum { SPECIES, X, Z, GENE, AGE, MASS, HEIGHT, RADIUS, STRESS, GENERATION, BIRTHS, DX, DZ, LIMBS }
var data := PackedInt32Array()
var tick := 0
var seed_value := 20260912
var drought := false
var error := ""
var pipe := {}
var temp := "user://canopy-%d-%d" % [OS.get_process_id(),get_instance_id()]

func _init():
	run("init",str(seed_value),0)

func snapshot() -> PackedByteArray:
	var copy := data.duplicate()
	if not copy.is_empty():
		copy[7]=int(drought)
	return copy.to_byte_array()

func restore(bytes: PackedByteArray) -> bool:
	if bytes.size()!=BYTES:
		return false
	var d := bytes.to_int32_array()
	if d[0]!=1203 or d[2]<0 or d[2]>10000000 or d[7] not in [0,1]:
		return false
	var total := 0
	for i in COUNT:
		var a := 10+i*GROUND
		var b := BASE+i*STEM
		if d[a+BUSH]<0 or d[a+BUSH]>6 or d[b]<0 or d[b]>6:
			return false
		if d[b+X]<0 or d[b+X]>=25600 or d[b+Z]<0 or d[b+Z]>=25600 or d[b+RADIUS]<0 or d[b+RADIUS]>450:
			return false
		if absi(d[b+DX])>110 or absi(d[b+DZ])>110 or d[b+HEIGHT]<0 or d[b+HEIGHT]>2100:
			return false
		total+=d[a+SOIL]+d[a+HUMUS]+d[a+LOG]+d[a+BUSH_MASS]+d[b+MASS]
		for k in 4:
			if d[a+DRY+k]<0 or d[a+DRY+k]>100:
				return false
			total+=d[a+DRY+k]
	if total!=d[6]:
		return false
	data=d
	seed_value=d[1]
	tick=d[2]
	drought=d[7]!=0
	error=""
	return true

func run(mode: String, source: String, steps: int) -> bool:
	var out := ProjectSettings.globalize_path(temp+".out")
	var messages := []
	var code := OS.execute(ProjectSettings.globalize_path(BIN),[mode,source,out,str(steps),"dry" if drought else "normal"],messages,true,false)
	var ok := code==0 and restore(FileAccess.get_file_as_bytes(out))
	if FileAccess.file_exists(out):
		DirAccess.remove_absolute(out)
	if not ok:
		error="Ошибка ядра M12"
		push_error(error+" "+str(messages))
	return ok

func shutdown():
	if not pipe.is_empty():
		pipe.stdio.close()
		pipe.stderr.close()
		pipe.clear()

func step(steps := 1) -> bool:
	if data.is_empty() or steps<1 or steps>1024:
		return false
	if pipe.is_empty():
		pipe=OS.execute_with_pipe(ProjectSettings.globalize_path(BIN),["serve"])
	if not pipe.is_empty():
		var channel: FileAccess = pipe.stdio
		if channel.store_32(steps) and channel.store_buffer(snapshot()):
			var bytes := PackedByteArray()
			while bytes.size()<BYTES:
				var chunk := channel.get_buffer(BYTES-bytes.size())
				if chunk.is_empty():
					break
				bytes.append_array(chunk)
			if bytes.size()==BYTES and bytes.decode_s32(8)==tick+steps and restore(bytes):
				return true
		shutdown()
		push_warning("Canopy pipe unavailable, retrying one batch with files")
	return file_step(steps)

func file_step(steps: int) -> bool:
	var path := ProjectSettings.globalize_path(temp+".in")
	var file := FileAccess.open(path,FileAccess.WRITE)
	if not file or not file.store_buffer(snapshot()):
		error="Ошибка записи M12"
		return false
	file.close()
	var ok := run("advance",path,steps)
	DirAccess.remove_absolute(path)
	return ok

func stats() -> Array:
	var counts := []
	counts.resize(31)
	counts.fill(0)
	var mask := PackedInt64Array()
	mask.resize(2048)
	var canopy := PackedByteArray()
	canopy.resize(COUNT)
	var d := data
	for i in COUNT:
		var g := 10+i*GROUND
		if d[g+BUSH]:
			counts[1]+=1
			counts[17+d[g+BUSH]]+=1
		for k in 4:
			counts[0]+=d[g+DRY+k]
			counts[24+k]+=d[g+DRY+k]
			counts[29]+=(d[g+FLOWERS]>>k)&1
		var a := BASE+i*STEM
		if not d[a]:
			continue
		if d[a+MASS]<16:
			counts[2]+=1
			continue
		counts[11+d[a]]+=1
		counts[4-d[a]%2]+=1
		if d[a+HEIGHT]<500:
			continue
		canopy[d[a+X]/400+64*(d[a+Z]/400)]=1
		var r := d[a+RADIUS]
		var x := d[a+X]+d[a+DX]
		var z := d[a+Z]+d[a+DZ]
		for j in range(maxi(0,(z-r+49)/100),mini(256,(z+r+50)/100)):
			var dz := j*100+50-z
			var half := int(sqrt(r*r-dz*dz))
			var left := maxi(0,(x-half+49)/100)
			var right := mini(256,(x+half+50)/100)
			if left>=right:
				continue
			var word := j*8+(left>>5)
			var run := ((1<<(right-left))-1)<<(left&31)
			mask[word]|=run&0xffffffff
			if run>>32:
				mask[word+1]|=run>>32
	for i in mask.size():
		var bits := mask[i]
		bits-=(bits>>1)&0x55555555
		bits=(bits&0x33333333)+((bits>>2)&0x33333333)
		bits=(bits+(bits>>4))&0x0f0f0f0f
		var filled := ((bits*0x01010101)>>24)&63
		counts[10]+=filled
		if (i&7)>=6:
			counts[11]+=filled
	for i in COUNT:
		var a := 10+i*GROUND
		if canopy[i] and d[a+BUSH] and d[a+DRY]+d[a+MEADOW]+d[a+TALL]+d[a+FERN]>=5:
			counts[28]+=1
	counts[30]=d[5]
	return counts
