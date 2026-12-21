extends SceneTree
const P = preload("res://scripts/research/ecology/v2/living_patch/patch.gd")
const R = preload("res://scripts/research/ecology/v2/living_patch/record.gd")
func _init():
	var args := OS.get_cmdline_user_args()
	var side := int(args[0])
	var ticks := int(args[1])
	var model := P.new()
	var s := model.create(20260912,"community","structural",{"grove":true,"side":side,"morph":true,"spatial":true})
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
			print(t," tiers ",counts," habits ",habits," shared ",dense," segments ",parts," births ",s.history.size()," us ",model.perf.us)
			if t%100==0 and t not in [100,1000,2000,ticks]:
				continue
			var file := FileAccess.open("res://artifacts/living/grove7-%d-%d.bin"%[side,t],FileAccess.WRITE)
			file.store_buffer(R.encode(s))
			file.close()
	times.sort()
	print("PASS median/p99 us ",times[ticks/2]," ",times[int(0.99*ticks)]," peak ",OS.get_static_memory_peak_usage())
	quit()
