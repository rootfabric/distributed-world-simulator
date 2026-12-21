extends SceneTree
const W = preload("res://scripts/research/ecology/v2/living_patch/mosaic.gd")

func _init():
	var state := FileAccess.get_file_as_bytes("res://artifacts/living/m10-v3-1000.bin")
	var models := [W.new(),W.new()]
	var times := [[],[]]
	for model in models:
		if not model.restore(state):
			quit(1)
			return
	for t in 256:
		for j in 2:
			var k := (t+j)%2
			var start := Time.get_ticks_usec()
			models[k].step(k==1)
			if t>=16:
				times[k].append(Time.get_ticks_usec()-start)
		if models[0].snapshot()!=models[1].snapshot():
			push_error("divergence at "+str(t))
			quit(1)
			return
	for k in 2:
		times[k].sort()
		print("parallel ",k," median/p99 us ",times[k][120]," ",times[k][237])
	print("PASS 256 identical states")
	quit()
