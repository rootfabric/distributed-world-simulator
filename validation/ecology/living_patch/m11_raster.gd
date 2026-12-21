extends SceneTree
const W = preload("res://scripts/research/ecology/v2/living_patch/strata.gd")

func reference(d: PackedInt32Array) -> Vector2i:
	var mask := PackedByteArray()
	mask.resize(65536)
	for a in range(0,d.size(),W.WIDTH):
		if d[a+W.HEIGHT]<500:
			continue
		var r := d[a+W.RADIUS]
		var x := d[a+W.X]
		var z := d[a+W.Z]
		for j in range(maxi(0,(z-r)/100),mini(256,(z+r)/100+1)):
			for i in range(maxi(0,(x-r)/100),mini(256,(x+r)/100+1)):
				var dx := i*100+50-x
				var dz := j*100+50-z
				if dx*dx+dz*dz<=r*r:
					mask[j*256+i]=1
	var covered := Vector2i.ZERO
	for i in mask.size():
		covered.x+=mask[i]
		if i%256>=192:
			covered.y+=mask[i]
	return covered

func _init():
	var model := W.new(22)
	var slow := 0
	var fast := 0
	var frames := 0
	var lines := FileAccess.get_file_as_string("res://artifacts/living/m11-main.log")
	for line in lines.split("\n"):
		if not line.contains("] cover "):
			continue
		var t := int(line.get_slice(" ",0))
		var path := "res://artifacts/living/m11-%d.bin"%t
		if not model.restore(FileAccess.get_file_as_bytes(path)) or model.tick!=t:
			push_error("snapshot "+path)
			quit(1)
			return
		var start := Time.get_ticks_usec()
		var counts := model.stats()
		fast+=Time.get_ticks_usec()-start
		start=Time.get_ticks_usec()
		var expected := reference(model.data)
		slow+=Time.get_ticks_usec()-start
		if expected!=Vector2i(counts[10],counts[11]) or not line.contains(str(counts)):
			push_error("metrics "+str(t))
			quit(1)
			return
		frames+=1
	# Exercise exact tangents, word boundaries and clipped disks at the edges.
	for j in 64:
		var a := j*W.WIDTH
		model.data[a+W.X]=(j%8)*3200+50
		model.data[a+W.Z]=25550 if j>=32 else 50
		model.data[a+W.HEIGHT]=500
		model.data[a+W.RADIUS]=(j%5)*100
	var n := model.stats()
	if frames==0 or reference(model.data)!=Vector2i(n[10],n[11]):
		quit(1)
		return
	print("PASS snapshots ",frames," reference raster us ",slow," packed full stats us ",fast)
	quit()
