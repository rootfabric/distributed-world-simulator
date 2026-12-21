extends SceneTree
const Patch = preload("res://scripts/research/ecology/v2/living_patch/patch.gd")
func _init():
	for i in 4:
		var m := Patch.new()
		var s := m.create(20260912+i,"community","structural",{"grove":true})
		var damaged := {}
		var reborn := {}
		var cut := {}
		var recolonized := {}
		var offspring := {}
		for t in range(1,241):
			if t==150:
				for p in s.plants:
					if p.cell%8<4 and p.stage>=4:
						if p.g.habit<2:
							cut[p.cell]=true
						elif p.g.habit<4:
							damaged[p.id]=true
			s=m.step(s,true,"clear" if t==150 else "")
			if s.is_empty():
				push_error(m.error)
				quit(1)
				return
			if t>=150:
				for p in s.plants:
					if damaged.has(p.id) and p.stage==5:
						reborn[p.id]=true
					if cut.has(p.cell) and p.g.habit<2 and p.stage==5:
						recolonized[p.cell]=true
				for e in s.events:
					if e[0]=="birth":
						offspring[s.history[e[1]].g.habit]=true
		var sites := {}
		var genomes := {}
		for p in s.plants:
			sites[p.cell]=sites.get(p.cell,0)+1
			genomes[p.g]=true
		print(s.seed," all layers ",sites.values().count(3)," living genomes ",genomes.size()," regrew ",reborn.size(),"/",damaged.size()," new mature ",recolonized.size(),"/",cut.size()," recruiting forms ",offspring.size())
	quit()
