extends RefCounted
## Binary transport for landscape.cpp. Only the kernel advances the model.
const COUNT := 16384
const GROUND := 42
const STEM := 30
const BASE := 14+GROUND*COUNT
const SHRUBS := BASE+STEM*COUNT
const MIN_BYTES := SHRUBS*4
const BYTES := MIN_BYTES+COUNT*4*32
const FORKS := 21
const FAMILY := 29
const BIN := "res://artifacts/living/landscape.exe"
enum { WET, WATER, BED, DOWN, SOIL, HUMUS, LOG, SHADOW, BUSH, BUSH_MASS, BUSH_AGE,
	BX, BZ, CLONE, BRUSH, EXPIRES, DRY, MEADOW, TALL, FERN, AGE0, AGE1, AGE2, AGE3, FLOWERS }
enum { SPECIES, X, Z, GENE, AGE, MASS, HEIGHT, RADIUS, STRESS, GENERATION, BIRTHS, DX, DZ, LIMBS }
var data := PackedInt32Array()
var tick := 0
var seed_value := 20260912
var drought := false
var adaptive := true
var tile := 36
var error := ""
var pipe := {}
var temp := "user://landscape-%d-%d" % [OS.get_process_id(),get_instance_id()]

func _init():
	run("init",str(seed_value),0)

func snapshot() -> PackedByteArray:
	var copy := data.duplicate()
	if not copy.is_empty():
		copy[7]=int(drought)
		copy[9]=int(adaptive)
		copy[10]=tile
	return copy.to_byte_array()

func restore(bytes: PackedByteArray) -> bool:
	if bytes.size()<MIN_BYTES or bytes.size()>BYTES or bytes.size()!=MIN_BYTES+32*bytes.decode_s32(44):
		return false
	var d := bytes.to_int32_array()
	if d[10]<0 or d[10]>=64 or d[9] not in [0,1] or d[0]!=1301 or d[2]<0 or d[2]>10000000 or d[7] not in [0,1]:
		return false
	var total := 0
	for i in COUNT:
		var a := 14+i*GROUND
		var b := BASE+i*STEM
		if d[b]<0 or d[b]>6:
			return false
		if d[b+X]<0 or d[b+X]>=51200 or d[b+Z]<0 or d[b+Z]>=51200 or d[b+RADIUS]<0 or d[b+RADIUS]>450:
			return false
		if absi(d[b+DX])>110 or absi(d[b+DZ])>110 or d[b+HEIGHT]<0 or d[b+HEIGHT]>2100:
			return false
		total+=d[a+SOIL]+d[a+HUMUS]+d[a+LOG]+d[b+MASS]
		for k in 4:
			if d[a+DRY+k]<0 or d[a+DRY+k]>100:
				return false
			total+=d[a+DRY+k]
	for a in range(SHRUBS,d.size(),8):
		if d[a]<1 or d[a]>6 or d[a+1]<1 or d[a+1]>50 or d[a+3]<0 or d[a+3]>=51200 or d[a+4]<0 or d[a+4]>=51200:
			return false
		total+=d[a+1]
	if total!=d[6]:
		return false
	data=d
	seed_value=d[1]
	tick=d[2]
	adaptive=d[9]!=0
	tile=d[10]
	drought=d[7]!=0
	error=""
	return true

func run(mode: String, source: String, steps: int) -> bool:
	var out := ProjectSettings.globalize_path(temp+".out")
	var messages := []
	var code := OS.execute(ProjectSettings.globalize_path(BIN),[mode,source,out,str(steps),"adaptive" if mode=="init" else ("dry" if drought else "normal")],messages,true,false)
	var ok := code==0 and restore(FileAccess.get_file_as_bytes(out))
	if FileAccess.file_exists(out):
		DirAccess.remove_absolute(out)
	if not ok:
		error="Ошибка ядра M13"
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
			var target := 56
			while bytes.size()<target:
				var chunk := channel.get_buffer(mini(65536,target-bytes.size()))
				if chunk.is_empty():
					break
				bytes.append_array(chunk)
				if bytes.size()==56:
					target=MIN_BYTES+32*bytes.decode_s32(44)
					if target<MIN_BYTES or target>BYTES:
						break
			if bytes.size()==target and bytes.decode_s32(8)==tick+steps and restore(bytes):
				return true
		shutdown()
		push_warning("Landscape pipe unavailable, retrying one batch with files")
	return file_step(steps)

func file_step(steps: int) -> bool:
	var path := ProjectSettings.globalize_path(temp+".in")
	var file := FileAccess.open(path,FileAccess.WRITE)
	if not file or not file.store_buffer(snapshot()):
		error="Ошибка записи M13"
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
	mask.resize(8192)
	var landscape := PackedByteArray()
	landscape.resize(COUNT)
	var d := data
	for i in COUNT:
		var g := 14+i*GROUND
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
		landscape[d[a+X]/400+128*(d[a+Z]/400)]=1
		var r := d[a+RADIUS]
		var x := d[a+X]+d[a+DX]
		var z := d[a+Z]+d[a+DZ]
		for j in range(maxi(0,(z-r+49)/100),mini(512,(z+r+50)/100)):
			var dz := j*100+50-z
			var half := int(sqrt(r*r-dz*dz))
			var left := maxi(0,(x-half+49)/100)
			var right := mini(512,(x+half+50)/100)
			if left>=right:
				continue
			var word := j*16+(left>>5)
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
		if (i&15)>=12:
			counts[11]+=filled
	for i in COUNT:
		var a := 14+i*GROUND
		if landscape[i] and d[a+BUSH_MASS] and d[a+DRY]+d[a+MEADOW]+d[a+TALL]+d[a+FERN]>=5:
			counts[28]+=1
	counts[30]=d[5]
	counts[1]=d[11]
	for a in range(SHRUBS,d.size(),8):
		counts[17+d[a]]+=1
	return counts
