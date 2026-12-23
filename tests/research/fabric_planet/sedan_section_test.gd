extends SceneTree
const Section = preload("res://scripts/research/fabric_planet/sedan_model.gd")


func _initialize() -> void:
	var s := Section.new(true)
	var roof: int = s.ids.roof
	var mass: float = s.groups[0].kg
	var ok: bool = s.groups.size()==1 and s.graph.adjacent[roof].size()==6
	for i in 6:
		ok = s.release(s.posts[i]) and ok
		ok = ok and ((s.owner[roof]==s.owner[0])==(i<5))
	var total := 0.0
	for g in s.groups.values():
		total += g.kg
	ok = ok and is_equal_approx(mass,total)
	s = Section.new(true)
	for sill in s.sills:
		s.release(sill)
	ok = ok and s.owner[roof]!=s.owner[0]
	s = Section.new(true)
	for id in s.posts:
		s.damage(id,s.parts[id].center,Vector3.FORWARD,42000)
	ok = ok and s.owner[roof]!=s.owner[0]
	print("SEDAN_SECTION ok=",ok," kg=",mass," groups_after_hits=",s.groups.size())
	quit(int(not ok))
