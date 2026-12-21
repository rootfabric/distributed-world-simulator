extends SceneTree
const P = preload("res://scripts/research/ecology/v2/living_patch/patch.gd")

func _init():
	var file := FileAccess.open("res://artifacts/living/cohorts.csv",FileAccess.WRITE)
	file.store_line("seed,model,tick,grass,shrubs,trees,left_large_shrubs,left_large_trees,habits,births")
	for seed_value in range(20260912,20260922):
		for enabled in [false,true]:
			var model := P.new()
			var s := model.create(seed_value,"community","structural",{"grove":true,"morph":enabled})
			for t in range(1,221):
				# R3 has no top cut. Exclude it from both arms of this comparison.
				var action: String = {120:"dry",132:"rain",180:"clear"}.get(t,"")
				s=model.step(s,true,action)
				if s.is_empty() or P.totals(s)!=s.initial:
					push_error(str(seed_value)+" "+model.error)
					quit(1)
					return
				if t not in [44,119,131,160,179,180,220]:
					continue
				var n := [0,0,0]
				var left := [0,0,0]
				var habits := {}
				for p in s.plants:
					var tier := P.Grove.layer(p.g)
					habits[p.g.habit]=true
					n[tier]+=1
					if p.cell%8<4 and p.stage>=4:
						left[tier]+=1
				file.store_line("%d,%s,%d,%d,%d,%d,%d,%d,%d,%d"%[seed_value,"M6" if enabled else "R3",t,n[0],n[1],n[2],left[1],left[2],habits.size(),s.history.size()])
			file.flush()
			print(seed_value," morph ",enabled," complete")
	file.close()
	print("COHORTS PASS")
	quit()
