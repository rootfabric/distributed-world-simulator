extends SceneTree
const P = preload("res://scripts/research/ecology/v2/living_patch/patch.gd")
const R = preload("res://scripts/research/ecology/v2/living_patch/record.gd")
func _init():
	var args := OS.get_cmdline_user_args()
	var side := int(args[0])
	var ticks := int(args[1])
	var seed_value := int(args[2]) if args.size()>2 else 20260912
	var model := P.new()
	var s := model.create(seed_value,"community","structural",{"grove":true,"side":side,"morph":true,"spatial":true,"succession":true})
	print("seed ",seed_value," width ",side*4," steps ",ticks)
	var times := []
	for t in range(1,ticks+1):
		var action: String = {72:"top",120:"dry",132:"rain",180:"clear"}.get(t,"")
		var prev := s
		s=model.step(s,true,action)
		if s.is_empty() or P.totals(s)!=s.initial:
			push_error(str(t)+model.error)
			quit(1)
			return
		times.append(model.perf.us)
		if t in [2,44,72,132,180,ticks]:
			var old := R.decode(R.encode(prev))
			if old!=prev or P.new().step(old,false,action)!=s or not R.valid(s):
				print("old ",old==prev," valid ",R.valid(s))
				push_error("replay "+str(t))
				quit(1)
				return
		if t in [4,16,44,71,72,100,120,131,160,180,220,320,ticks] or t%100==0:
			var counts := [0,0,0]
			var parts := 0
			var habits := [0,0,0,0,0,0,0,0]
			var multi := {}
			var dense := 0
			for p in s.plants:
				counts[P.Grove.layer(p.g)]+=1
				habits[p.g.habit]+=1
				var key: int = p.cell*3+P.Grove.layer(p.g)
				if multi.get(key,0)==1:
					dense+=1
				multi[key]=multi.get(key,0)+1
				if p.has("crown"):
					parts+=p.crown.wood.size()
			var recruits := [0,0,0,0,0,0,0,0]
			for i in range(s.history.size()-1,-1,-1):
				var row: Dictionary = s.history[i]
				if row.born<=t-200:
					break
				if row.parent>=0:
					recruits[row.g.habit]+=1
			var soil := 0
			for cell in s.cells:
				soil+=cell.wood_pool+cell.humus
			print("recent ",recruits," soil ",soil," bank ",s.bank.size())
			print(t," tiers ",counts," habits ",habits," shared ",dense," segments ",parts," births ",s.history.size()," us ",model.perf.us)
			if t%100==0 and t not in [100,1000,2000,3000,3200,4000,ticks]:
				continue
			if seed_value!=20260912:
				continue
			var file := FileAccess.open("res://artifacts/living/grove8-%d-%d.bin"%[side,t],FileAccess.WRITE)
			file.store_buffer(R.encode(s))
			file.close()
	times.sort()
	print("PASS median/p99 us ",times[ticks/2]," ",times[int(0.99*ticks)]," peak ",OS.get_static_memory_peak_usage())
	quit()
