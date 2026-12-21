extends SceneTree
const W = preload("res://scripts/research/ecology/v2/living_patch/basin.gd")
const PREFIX := "res://artifacts/living/m15-main-%d.bin"

func check(m) -> bool:
	for t in [0,500000,750000]:
		if not m.restore(FileAccess.get_file_as_bytes(PREFIX%t)):
			return false
		if not m.step(512):
			return false
		print("restored ",t," advanced to ",m.tick)
	var state: PackedByteArray = FileAccess.get_file_as_bytes(PREFIX%0)
	if not m.restore(state) or not m.step(512) or m.snapshot()!=FileAccess.get_file_as_bytes(PREFIX%512):
		return false
	var damaged := state.duplicate()
	damaged[0]=0
	if m.restore(damaged) or m.restore(state.slice(0,-4)):
		return false
	var full := FileAccess.get_file_as_bytes(PREFIX%1000000)
	if not m.restore(FileAccess.get_file_as_bytes(PREFIX%999536)) or not m.step(464) or m.snapshot()!=full:
		return false
	print("season replay exact")
	if not m.restore(full):
		return false
	var groups := PackedInt32Array()
	groups.resize(12)
	var trees := {}
	var shrubs := {}
	for b in 2500:
		var tile: PackedInt32Array = m.tiles[b]
		for a in range(W.BASE,tile.size(),W.STEM):
			var kind := tile[a]-1
			if kind<6:
				trees[tile[a+W.FAMILY]]=true
				if tile[a+W.MASS]<16:
					continue
			else:
				shrubs[tile[a+W.FAMILY]]=true
			groups[kind]+=1
	if trees.size()!=int(m.metrics[26]) or shrubs.size()!=int(m.metrics[27]):
		return false
	for i in 12:
		if groups[i]<1 or groups[i]!=int(m.metrics[1+i]):
			return false
	print("families ",trees.size()," ",shrubs.size()," full bytes ",full.size())
	for k in 16:
		if not m.step(1) or m.changed.size()>20 or m.transferred>=full.size():
			return false
		print("tick ",m.tick," changed ",m.changed.size()," bytes ",m.transferred)
	var shifted: PackedByteArray = m.snapshot()
	if not m.restore(full) or not m.step(16) or shifted!=m.snapshot() or not m.restore(full):
		return false
	for b in range(0,2500,4):
		m.evict(b)
	print("evicted ",m.paged.size())
	if m.paged.size()<100 or m.snapshot()!=full or not m.step(16) or m.snapshot()!=shifted or not m.restore(full):
		return false
	var times := []
	for i in 16:
		var start := Time.get_ticks_usec()
		if not m.step(8):
			return false
		times.append(Time.get_ticks_usec()-start)
	times.sort()
	var target: PackedByteArray = m.snapshot()
	print("warm 8 steps incl transfer median/max us ",times[8]," ",times[15])
	if m.pipe.is_empty() or not m.restore(full) or not m.step(128) or target!=m.snapshot():
		return false
	if not m.restore(full):
		return false
	m.drought=true
	if not m.step(128) or m.snapshot().slice(80)==target.slice(80):
		return false
	return true

func _init():
	var m := W.new()
	var ok := check(m)
	m.shutdown()
	print("M15 CHECKS ","PASS" if ok else "FAIL")
	quit(0 if ok else 1)
