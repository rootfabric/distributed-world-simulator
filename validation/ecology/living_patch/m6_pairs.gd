extends SceneTree
const P = preload("res://scripts/research/ecology/v2/living_patch/patch.gd")
const M = preload("res://scripts/research/ecology/v2/living_patch/meristem.gd")

func metrics(p: Dictionary,m: Dictionary) -> Dictionary:
	var axes := []
	if p.has("crown"):
		for w in p.crown.wood:
			if w.state!="gone":
				axes.append([w.start,w.end,M.radius(w)*(1.05 if p.g.habit<2 else 0.45),w.state])
	else:
		for w in m.body:
			if w.role=="support":
				axes.append([P.Arch.xyz(w.start_mm)*0.001,P.Arch.xyz(w.end_mm)*0.001,w.radius_mm*0.001,"live"])
	var kids := {}
	var orders := [0,0,0,0,0,0]
	var volume := {"live":0.0,"dry":0.0}
	var first := INF
	var order := {Vector3.ZERO:0}
	var longest := {}
	var main := {}
	for i in range(axes.size()-1,-1,-1):
		var a: Array = axes[i]
		var length: float = a[0].distance_to(a[1])+longest.get(a[1],0.0)
		if length>longest.get(a[0],0.0):
			longest[a[0]]=length
			main[a[0]]=a[1]
	for a in axes:
		kids[a[0]]=kids.get(a[0],0)+1
		if kids[a[0]]>1:
			first=minf(first,a[0].y)
		volume[a[3]]+=PI*a[2]*a[2]*a[0].distance_to(a[1])
		var rank: int = order.get(a[0],0)+int(main[a[0]]!=a[1] and a[0]!=Vector3.ZERO)
		order[a[1]]=rank
		orders[mini(rank,5)]+=1
	var radii := [0.,0.,0.,0.,0.,0.,0.,0.]
	var mask := {}
	var radius := 0
	for leaf in m.shadows:
		var v := Vector2(leaf[0],leaf[1])*0.001
		var j := posmod(roundi(v.angle()*8/TAU),8)
		radii[j]=maxf(radii[j],v.length())
		var center := Vector2i((v*10).round())
		var r := maxi(1,roundi(sqrt(leaf[2]/PI)/100))
		radius=maxi(radius,ceili(center.length())+r)
		for x in range(-r,r+1):
			for y in range(-r,r+1):
				if x*x+y*y<=r*r:
					mask[center+Vector2i(x,y)]=true
	var pixels := 0
	for x in range(-radius,radius+1):
		pixels+=2*floori(sqrt(radius*radius-x*x))+1
	return {"fork_m":first if is_finite(first) else null,"orders":orders,"radii_m":radii,"volume_m3":volume,"gap":1.-float(mask.size())/pixels}

func _init():
	var file := FileAccess.open("res://artifacts/living/pairs.jsonl",FileAccess.WRITE)
	for seed_value in range(20260912,20260922):
		var models := [P.new(),P.new()]
		var founders := {}
		var count := 0
		for i in 2:
			var s: Dictionary = models[i].create(seed_value,"community","structural",{"grove":true,"morph":bool(i)})
			for t in 44:
				s=models[i].step(s,true)
				if s.is_empty():
					quit(1)
					return
			for p in s.plants:
				if p.g.habit>=4 or p.age!=44 or p.stage<4:
					continue
				if not i:
					founders[p.id]=p
				elif founders.has(p.id) and founders[p.id].mass==p.mass:
					var q: Dictionary = founders[p.id]
					file.store_line(JSON.stringify({"seed":seed_value,"id":p.id,"habit":p.g.habit,"mass":p.mass,"r3":metrics(q,models[0].form(q)),"m6":metrics(p,models[1].form(p))}))
					count+=1
		print(seed_value," pairs ",count)
		if count==0:
			quit(1)
			return
	file.close()
	print("PAIRS PASS")
	quit()
