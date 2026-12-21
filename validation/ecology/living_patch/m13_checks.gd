extends SceneTree
const W = preload("res://scripts/research/ecology/v2/living_patch/landscape.gd")
const PREFIX := "res://artifacts/living/m13-main-%d.bin"

func check(m) -> bool:
	for t in [0,50000,75000]:
		if not m.restore(FileAccess.get_file_as_bytes(PREFIX%t)):
			return false
		if not m.step(500):
			return false
		print("restored ",t," advanced to ",m.tick)
	var state: PackedByteArray = FileAccess.get_file_as_bytes(PREFIX%0)
	if not m.restore(state) or not m.step(500) or m.snapshot()!=FileAccess.get_file_as_bytes(PREFIX%500):
		return false
	var damaged := state.duplicate()
	damaged[0]=0
	if m.restore(damaged) or m.restore(state.slice(0,-4)):
		return false
	var full := FileAccess.get_file_as_bytes(PREFIX%100000)
	if not m.restore(FileAccess.get_file_as_bytes(PREFIX%99536)) or not m.step(464) or m.snapshot()!=full:
		return false
	print("season replay exact")
	if not m.restore(full):
		return false
	var times := []
	for i in 32:
		var start := Time.get_ticks_usec()
		if not m.step(8):
			return false
		times.append(Time.get_ticks_usec()-start)
	times.sort()
	var target: PackedByteArray = m.snapshot()
	print("warm 8 steps incl transfer median/max us ",times[16]," ",times[31])
	if m.pipe.is_empty() or not m.restore(full) or not m.file_step(256) or target!=m.snapshot():
		return false
	if not m.restore(full):
		return false
	m.drought=true
	if not m.step(256) or m.snapshot()==target:
		return false
	return true

func _init():
	var m := W.new()
	var ok := check(m)
	m.shutdown()
	print("M13 CHECKS ","PASS" if ok else "FAIL")
	quit(0 if ok else 1)
