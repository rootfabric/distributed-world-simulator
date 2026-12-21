extends SceneTree
const P = preload("res://scripts/research/ecology/v2/living_patch/patch.gd")
const R = preload("res://scripts/research/ecology/v2/living_patch/record.gd")

func _init():
	var model := P.new()
	var s := model.create(20260912,"community","structural",{"grove":true,"morph":true})
	for i in 44:
		s=model.step(s,true)
	var frozen := R.encode(s)
	var cut := model.step(s,true,"top")
	var shoots := 0
	var survivors := 0
	for i in 6:
		cut=model.step(cut,true)
	for p in cut.plants:
		if not p.has("crown") or not p.crown.cuts or p.g.habit>1:
			continue
		var old: Dictionary = s.plants.filter(func(q):return q.id==p.id)[0]
		for j in old.crown.wood.size():
			if old.crown.wood[j].end!=p.crown.wood[j].end:
				quit(1)
				return
		survivors+=1
		if p.crown.wood.any(func(w):return w.bud==p.crown.leader):
			shoots+=1
	var specimens := []
	for shade in [0,940]:
		var plant := {"id":1,"cell":27,"g":P.Grove.genes(1),"stage":5,"mass":72,"energy":90,"stress":0,"budget":{"use":4,"light":800,"growth":1,"maintenance":0}}
		var plot := model.create(20260912,"empty","structural",{"common":true,"grove":true,"morph":true})
		plot.cells[26].shade=shade
		for t in 14:
			plant.age=t+1
			P.Crown.advance(plant,plot,0)
		specimens.append(plant.crown.shadows)
	print("leader shoots ",shoots," / ",survivors," edge changed ",specimens[0]!=specimens[1])
	if frozen!=R.encode(s) or not R.valid(cut) or shoots==0 or specimens[0]==specimens[1]:
		quit(1)
		return
	print("GROUP PASS")
	quit()
