extends SceneTree

const World = preload("res://scripts/runtime/networked_gameplay/planet_duo/relay_workshop.gd")
const Map = preload("res://scripts/runtime/networked_gameplay/planet_duo/relay_space.gd")

var checks := 0
var failures := 0


func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("[FAIL] ", label)


func _initialize() -> void:
	var w := World.new()
	check(w.setup(["P1","P2"],4) and w.audit(), "initial graph")
	var origin := Vector2(-7.2, -1)
	check(not w.act("P1","build","no-kit",origin,false,0).ok, "cannot build for free")
	var first := w.act("P1","craft","one",origin,false,0)
	var bag := w.snapshot("P1")
	check(first.ok and bag.materials.size() == 4 and bag.bundles.size() == 1, "recipe")
	check(w.act("P1","craft","one",origin,false,0).replay and w.snapshot("P1")==bag, "exact replay")
	check(not w.act("P2","craft","one",origin,false,0).ok, "different issuer")
	check(not w.act("P1","give","far",origin,false,0,"P2",3.01).ok, "too far")
	check(not w.act("P1","give","self",origin,false,0,"P1",0).ok, "self")
	check(w.act("P1","give","pass",origin,false,0,"P2",2.4).id==first.id, "gift")
	check(w.act("P1","give","pass",origin,false,0,"P2",2.4).replay, "retry gift")
	check(w.snapshot("P1").bundles.is_empty() and w.snapshot("P2").bundles.size()==1, "one owner")
	check(w.act("P2","handle","drop",Vector2.ONE,true,0).id==first.id, "deck drop")
	check(w.loose[first.id].deck and w.loose[first.id].anchor==Vector2.ONE, "deck frame")
	check(w.act("P1","handle","take",Vector2(17.75,1),true,18).id==first.id, "collect after translation")
	var site := Vector2(18.5,1.0)
	check(w.act("P1","build","put",site,true,18).id==first.id, "build")
	check(w.act("P2","craft","other",site,true,18).ok, "other actor")
	check(not w.act("P2","build","occupied",site,true,18).ok and w.snapshot("P2").bundles.size()==1,"blocked site")
	var projected := w.projections(w.walls,0)
	check(projected.size()==1 and projected[0].pos.is_equal_approx(Vector2(0.5,0.15)), "panel moved back")
	check(not w.act("P2","remove","remote",site,false,0).ok,"too far to remove")
	check(w.act("P1","remove","recover",Vector2(0.5,1),true,0).id==first.id,"salvage")
	check(w.act("P1","build","put",site,true,18).replay and w.walls.is_empty(), "stale retry")
	for i in range(2):
		check(w.act("P1","craft","more-%d"%i,origin,false,0).ok,"spend")
	check(not w.act("P1","craft","empty",origin,false,0).ok,"insufficient resources")
	check(w.audit(),"every original unit accounted for")
	w.bags.P1.kit.append(w.bags.P2.kit[0])
	check(not w.audit(),"duplicate detected")
	w.bags.P1.kit.pop_back()
	for i in 5:
		var point := Vector2(-7.2+i,0)
		check(w.act("P2","handle","q-%d"%i,point,false,0).ok and w.audit(),"conservation after Q")
	var space := Map.new()
	check(space.owner(Vector2(-9,0),0)=="A" and space.owner(Vector2(-5,0),0)=="B","shore and pier")
	var pos := Vector2(-0.8,1.1)
	for i in range(1,181):
		pos=space.integrate(pos,Vector2.LEFT,i)
		var frame := space.frame(pos,i)
		check(space.owner(pos,i)=="C" and frame.local_pos.is_equal_approx(Vector3(-0.8,0,1.1)), "stable on moving deck")
		check(frame.parent==("planet" if i<180 else "east"),"spatial parent")
	for i in range(183,363):
		pos=space.integrate(pos,Vector2.RIGHT,i)
	check(pos.is_equal_approx(Vector2(-0.8,1.1)) and space.frame(pos,362).parent=="west","round trip")
	for edge in [-2.5,-2.4,2.4,2.499]:
		var point := Vector2(edge,0)
		for version in range(1,364):
			var next := space.integrate(point,Vector2.ZERO,version)
			check(point.distance_to(next)<=0.15001 and space.owner(next,version)=="C","stay aboard at deck edge")
			point=next
	print("Relay workshop: %d assertions, %d failures" % [checks, failures])
	quit(int(failures>0))
