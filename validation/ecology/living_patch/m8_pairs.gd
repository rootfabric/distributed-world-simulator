extends SceneTree
const P = preload("res://scripts/research/ecology/v2/living_patch/patch.gd")

func _init():
	# Alternate execution order on the same machine and discard warm-up.
	for seed_value in range(20260912,20260916):
		var models := [P.new(),P.new()]
		var states := []
		var times := [[],[]]
		var field := [[],[]]
		for j in 2:
			states.append(models[j].create(seed_value,"community","structural",{"grove":true,"morph":true,"spatial":true,"succession":bool(j)}))
		for t in range(1,321):
			var action: String = {72:"top",120:"dry",132:"rain",180:"clear"}.get(t,"")
			for i in 2:
				var j: int = (i+t)%2
				var model: P = models[j]
				var s := model.step(states[j],true,action)
				if s.is_empty() or P.totals(s)!=s.initial:
					push_error(model.error)
					quit(1)
					return
				states[j]=s
				if t>80:
					times[j].append(model.perf.us)
					field[j].append(model.perf.field)
		for j in 2:
			var habits := [0,0,0,0,0,0,0,0]
			for p in states[j].plants:
				habits[p.g.habit]+=1
			times[j].sort()
			field[j].sort()
			print(seed_value," M",7+j," median/p99 us ",times[j][120]," ",times[j][237]," field ",field[j][120]," habits ",habits)
	print("M8 PAIRS PASS")
	quit()
