extends SceneTree
const P = preload("res://scripts/research/ecology/v2/living_patch/patch.gd")
const R = preload("res://scripts/research/ecology/v2/living_patch/record.gd")
func _init():
	var model := P.new()
	var s := R.decode(FileAccess.get_file_as_bytes("res://artifacts/living/grove7-8-220.bin"))
	if s.is_empty():
		quit(1)
		return
	var frozen := R.encode(s)
	var checkpoint := P.new().step(s,false)
	var shuffled := s.duplicate()
	shuffled.plants=s.plants.duplicate()
	shuffled.bank=s.bank.duplicate()
	shuffled.plants.reverse()
	shuffled.bank.reverse()
	if checkpoint!=P.new().step(shuffled,true):
		push_error("ordering")
		quit(1)
		return
	var sums := {}
	for t in 24:
		var next := model.step(s,true)
		if t==0:
			if frozen!=R.encode(s) or not R.valid(next):
				push_error("source mutation")
				quit(1)
				return
		s=next
		for k in model.perf:
			sums[k]=sums.get(k,0)+model.perf[k]
	for k in sums:
		sums[k]/=24
	print("mean ",sums," digest ",R.checksum(R.encode(s)).hex_encode())
	quit()
