extends SceneTree
const Model = preload("res://scripts/research/fabric_planet/sedan_model.gd")


func _initialize() -> void:
	var m := Model.new(false,100000)
	var twin := Model.new(false,100000)
	var ok: bool = m.groups.size()==1 and m.doors.size()==4 and m.lamps.size()==4
	for id in m.parts.size():
		if m.owner[id]!=0:
			print("detached ",m.parts[id].key)
	ok = ok and is_same(m.pack.recipe,twin.pack.recipe)
	m.throttle(true)
	m.headlamps(true)
	ok = ok and m.watts==24072
	m.damage(m.cable,m.parts[m.cable].center,Vector3.FORWARD,274.0)
	ok = ok and m.watts==0
	m.circuit(true)
	ok = ok and m.watts==24072
	m.damage(m.battery,m.parts[m.battery].center,Vector3.FORWARD,274.0)
	ok = ok and m.pack.failed.size()==1 and not twin.pack.failed
	ok = ok and is_equal_approx(m.reserve(m.battery)+m.pack.isolated_j,twin.reserve(twin.battery))
	print("SEDAN_BUILD ok=",ok," parts=",m.parts.size()," kg=",m.groups[0].kg," links=",m.graph.bonds.size())
	quit(int(not ok))
