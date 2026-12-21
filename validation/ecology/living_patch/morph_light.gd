extends SceneTree
const M = preload("res://scripts/research/ecology/v2/living_patch/meristem.gd")

func _init():
	for kind in [1,4]:
		var wins := 0
		for seed_value in range(20260912,20260922):
			var means := []
			for screen in [-1,0,1]:
				var s := M.garden([kind],seed_value)
				for i in 15:
					if not M.step(s,screen):
						quit(1)
						return
				var mean := 0.0
				for seg in s.plants[0].wood:
					mean += seg.end.x
				means.append(mean/s.plants[0].wood.size())
			wins += int(means[2]>means[0])
			print(kind," ",seed_value," ",means)
		print("positive shift ",kind," ",wins,"/10")
	quit()
