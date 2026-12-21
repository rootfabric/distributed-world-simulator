extends SceneTree
const M = preload("res://scripts/research/ecology/v2/living_patch/patch.gd")
const R = preload("res://scripts/research/ecology/v2/living_patch/record.gd")
func _init():
	for mode in ["structural","small"]:
		var l := M.new()
		var r := M.new()
		var a := l.create(20260919,"community",mode,{"grove":true})
		var b := a.duplicate(true)
		for t in range(1,161):
			var action := "clear" if t==54 else ("dry" if t==82 else ("rain" if t==96 else ""))
			b.plants.reverse()
			b.bank.reverse()
			a=l.step(a,false,action)
			b=r.step(b,true,action)
			if a.is_empty() or R.encode(a)!=R.encode(b) or M.totals(a)!=a.initial:
				print("FAIL compare ",mode,t,l.error,r.error)
				quit(1)
				return
			if t in [1,44,54,92,160]:
				r=M.new()
				b=R.decode(R.encode(b))
				if a!=b:
					print("FAIL restore ",mode,t)
					quit(1)
					return
				var gen := {}
				var forms := {}
				for p in a.plants:
					gen[p.g]=true
					forms[p.g.habit]=true
				print(mode, " tick ",t," plants ",a.plants.size()," genotypes ",gen.size()," forms ",forms.size()," history ",a.history.size())
	print("VERIFIED")
	quit()
