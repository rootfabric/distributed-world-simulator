extends SceneTree
const W = preload("res://scripts/research/ecology/v2/living_patch/strata.gd")

func _init():
	var state := FileAccess.get_file_as_bytes("res://artifacts/living/m11-1000.bin")
	var models := [W.new(),W.new()]
	var times := [[],[]]
	for model in models:
		if not model.restore(state):
			quit(1)
			return
	# Compare the same canopy with and without the pioneer bank.
	var source: PackedInt32Array = models[0].data
	var moved := 0
	var sectors := 0
	for a in range(0,source.size(),W.WIDTH):
		if source[a+W.SPECIES] and (source[a+W.X]!=source[a+W.BASE_X] or source[a+W.Z]!=source[a+W.BASE_Z]):
			moved+=1
		sectors+=int(source[a+W.BRANCHES]!=0)
	if not moved or not sectors:
		push_error("missing dispersal offsets or branch history")
		quit(1)
		return
	print("offset stems ",moved," crowns with recorded sectors ",sectors)
	var seeds := 0
	for m in models:
		m.data=source.duplicate()
		for a in range(0,source.size(),W.WIDTH):
			m.data[a+W.BUSH]=1
			m.data[a+W.BUSH_MASS]=24
			m.data[a+W.BANK]=0
	var with_bank: PackedInt32Array = models[0].data.duplicate()
	var exposed: PackedInt32Array = models[1].data.duplicate()
	models[1].dormancy=false
	models[0].disperse(with_bank)
	models[1].disperse(exposed)
	for a in range(0,source.size(),W.WIDTH):
		seeds+=int(with_bank[a+W.BANK]>0)
		if with_bank[a+W.BRUSH]!=exposed[a+W.BRUSH]:
			push_error("shrub dispersal changed")
			quit(1)
			return
	if not seeds:
		quit(1)
		return
	print("shrub dispersal identical, dormant seeds ",seeds)
	for m in models:
		if not m.restore(state):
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
