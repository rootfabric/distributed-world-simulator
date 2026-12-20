extends SceneTree

const Stock = preload("res://scripts/runtime/networked_gameplay/planet_duo/build_stock.gd")
const Rules = preload("res://scripts/runtime/networked_gameplay/planet_duo/build_rules.gd")
const Yard = preload("res://scripts/runtime/networked_gameplay/planet_duo/build_space.gd")
var checks := 0
var failures := 0
var world := Stock.new()
var origin := Vector2(-7.2,-1)


func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		printerr("[FAIL] ",label)
		failures += 1


func part(piece: String, turn: int, cell := Vector2i(-5,-1), deck := false) -> Dictionary:
	return {"piece":piece, "turn":turn, "cell":cell, "deck":deck}


func place(op: String, plan: Dictionary, others := []) -> Dictionary:
	return world.construct("P1","build",op,plan,origin,false,0,[origin]+others)


func remove(op: String, id: int) -> Dictionary:
	return world.construct("P2","remove",op,{"id":id},origin,false,0,[])


func _initialize() -> void:
	check(world.setup(["P1","P2"]) and world.audit(), "initial stock")
	var remote := Stock.new()
	var eye := Vector2(-10,-1)
	check(remote.setup(["P1","P2"]), "remote support setup")
	check(not remote.construct("P1","build","unsupported",part("roof",0),eye,false,0,[]).ok, "server rejects missing support")
	check(remote.construct("P2","build","wall",part("wall",1),origin,false,0,[]).ok, "remote wall")
	check(eye.distance_to(remote.projections(remote.walls,0)[0].pos) == 6, "support outside range")
	check(remote.construct("P1","build","cover",part("roof",0),eye,false,0,[]).ok, "server sees real support")
	var before := world.snapshot("P1")
	check(not world.act("P1","build","old",origin,false,0).ok, "reject legacy placement")
	for plan in [{}, part("wall",-1), part("wall",4),part("invalid",0),
			part("floor",0,Vector2i(3,-1)),part("floor",0,Vector2i(-5,-9)),
			part("floor",0,Vector2i(-6,-1)),part("roof",0),part("door",0,Vector2i.ONE,true)]:
		check(not place(str(plan),plan).ok, "reject " + str(plan))
	check(not place("in-player",part("wall",3),[Vector2(-6,-1)]).ok,"occupant protected")
	check(world.snapshot("P1")==before,"no charge on failure")
	var frame := place("a",part("door",3))
	check(frame.ok and world.snapshot("P1").materials.size()==34, "one kit")
	check(place("a",part("door",3)).replay, "retry")
	check(not place("a",part("floor",0)).ok,"changed retry")
	check(not world.construct("P2","build","b",part("window",1,Vector2i(-7,-1)),origin,false,0,[]).ok,"same edge")
	var cover := place("roof",part("roof",0))
	check(cover.ok and not remove("c",frame.id).ok, "roof supported")
	check(place("other",part("window",0)).ok and remove("d",frame.id).ok, "alternate support")
	check(remove("d",frame.id).replay and world.bags.P2.kit.size()==1, "refund once")
	var replacement := world.construct("P2","build","rebuild",part("wall",3),origin,false,0,[])
	check(replacement.id == frame.id and world.bags.P2.scrap.size()==36,"reuse kit")
	check(place("floor",part("floor",0)).ok, "floor under roof")
	check(world.audit(),"stock conserved")
	for angle in 4:
		for piece in Rules.PARTS:
			var plan := part(piece,angle)
			var centre := Rules.centre(plan,0)
			var rects := Rules.barriers([{"plan":plan}],0)
			check(Rules.blocked(rects,centre) == (piece in ["wall","window"]),"opening "+piece)
			if piece=="door":
				var side := Vector2(Rules.NORMALS[(angle+1)%4])
				check(Rules.blocked(rects,centre + side * 0.75), "door jamb")
	var door := [{"id":frame.id,"plan":part("door",3)}]
	check(Rules.pick(door, 0, Vector3(-8,1,-1),Vector3.RIGHT)==0,"ray through opening")
	check(Rules.pick(door, 0, Vector3(-8,1,-1.8),Vector3.RIGHT)==frame.id,"ray through post")
	var deck := part("window",2,Vector2i(1,1),true)
	var post := world.construct("P1","build","deck",deck,Vector2(3,1),true,3,[])
	check(post.ok and world.audit(),"moving window")
	for ship_x in 19:
		var row: Dictionary = world.projections(world.walls,ship_x).back()
		check(row.pos==Vector2(ship_x+1,2),"local deck")
	check(not remove("land",post.id).ok, "wrong frame")
	var space := Yard.new()
	for version in [0,181]:
		var pos := Vector2(-7,-1) if version==0 else Vector2(25,-1)
		for i in 200:
			var next := space.integrate(pos,Vector2.UP if i<80 else Vector2.RIGHT,version)
			check(next.distance_to(pos)<=0.150001 and space.owner(next,version)!="", "continuous yard")
			pos=next
		check(pos.y<=-9 and pos.y>=-10,"extended yard")
	# Join two rooms with a single shared doorway and check a roof on both sides.
	world = Stock.new()
	check(world.setup(["P1","P2"]), "second lot")
	origin = Vector2(-7,-5)
	var left := Vector2i(-9,-5)
	var right := Vector2i(-7,-5)
	var door_kit := place("link",part("door",1,left))
	check(door_kit.ok, "shared doorway")
	for cell in [left,right]:
		check(place(str(cell)+"floor",part("floor",0,cell)).ok, "joined floors")
		check(place(str(cell)+"roof",part("roof",0,cell)).ok, "shared support")
	check(not remove("unsafe",door_kit.id).ok, "remove neither support")
	check(place("left",part("wall",0,left)).ok and not remove("unsafe2",door_kit.id).ok, "right still attached")
	check(place("right",part("window",0,right)).ok and remove("safe",door_kit.id).ok, "both supported")
	check(world.audit(), "joined house")
	for i in 11:
		check(world.act("P1","craft","kit%d"%i,origin,false,0).ok, "craft before assembly")
	for i in 11:
		var cell := Vector2i(-11 + 2 * (i % 4), -9 + 2 * floori(i / 4.0))
		check(place("wall%d"%i,part("wall",1 if i in [5,6] else 2,cell)).ok, "build from loose kits")
	check(not place("empty",part("window",1,right)).ok and world.audit(), "no free parts")
	print("Builder: %d assertions, %d failures" % [checks, failures])
	quit(int(failures != 0))
