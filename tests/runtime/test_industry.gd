extends SceneTree

const Frames = preload("res://scripts/runtime/networked_gameplay/planet_duo/frame_tree.gd")
const Space = preload("res://scripts/runtime/networked_gameplay/planet_duo/industry/space.gd")
const Plant = preload("res://scripts/runtime/networked_gameplay/planet_duo/industry/plant.gd")
const Executor = preload("res://scripts/runtime/networked_gameplay/planet_duo/industry/executor.gd")
const Campus = preload("res://scripts/runtime/networked_gameplay/planet_duo/industry/campus.gd")
const Driver = preload("res://scripts/runtime/networked_gameplay/planet_duo/industry/driver.gd")
var checks := 0
var failures := 0


func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("[FAIL] ",message)


func _init() -> void:
	var g := Frames.new()
	var wide := AABB(Vector3.ONE*-500,Vector3.ONE*1000)
	var local := AABB(Vector3.ONE*-3,Vector3.ONE*6)
	check(g.add("cosmos","",Transform3D.IDENTITY,wide,"A"),"root")
	check(g.add("planet","cosmos",Transform3D.IDENTITY,wide,"A"),"planet")
	var parent := "planet"
	for i in 12:
		var id := "deck/%d" % i
		check(g.add(id,parent,Transform3D.IDENTITY,local,"B"),"nested frame")
		parent = id
	check(not g.relocate("deck/0",parent,Transform3D.IDENTITY),"cycle")
	check(not g.add("bad","planet",Transform3D.IDENTITY,local,"E"),"overlap")
	var motion := Transform3D(Basis(Vector3.UP,0.6),Vector3(71,0,4))
	check(g.relocate("deck/0","planet",motion),"move subtree")
	check(g.resolve(motion.origin)==parent,"deepest domain")
	check(g.convert(motion * Vector3.ONE,"planet",parent).is_equal_approx(Vector3.ONE),"local pose")
	check(not g.remove_leaf("deck/0") and g.remove_leaf(parent),"remove only leaves")
	var area := Space.new()
	var deck := {"wait":"","owner":"C","state":area.frame(Vector2(-2.49,1),0)}
	var riders := {"P1":deck.duplicate(true),"P2":deck}
	check(Space.on_deck(riders),"ready after boarding")
	deck.wait = "step"
	check(not Space.on_deck(riders),"pending movement")
	var pier := area.integrate(Vector2(-2.49,1),Vector2.LEFT,0)
	deck.state = area.frame(pier,0)
	deck.wait = "warm"
	check(not Space.on_deck(riders),"disembarking")
	deck.wait = ""
	deck.owner = area.owner(pier,0)
	check(deck.owner == "B" and not Space.on_deck(riders),"cancel departure after disembark")
	var shut := Space.BUILT | Space.SHUT | 181
	var open := Space.BUILT | 181
	for v in [open,shut,open|Space.HALL,open|Space.HALL|Space.SHOP]:
		check(area.frame(Vector2(25,-7),v).domain=="shop","stable logical room")
		check(area.owner(Vector2(25,-7),v)==("E" if v&Space.SHOP else ("D" if v&Space.HALL else "A")),"placement")
	check(Space.sight(Vector2(25,-1),Vector2(25,-8),open),"open portals")
	check(not Space.sight(Vector2(25,-1),Vector2(25,-8),shut),"closed portal")
	check(Space.sight(Vector2(27,-1),Vector2(27,-8),shut),"two windows")
	check(not Space.sight(Vector2(27,-1),Vector2(27,-8),shut,false),"no contact across glass")
	for x in [25,27]:
		var pos := Vector2(x,-1)
		for i in 50:
			pos = area.integrate(pos,Vector2.UP,shut)
		check(pos.y > -2.4,"solid doorway")
	var pilot := Driver.new()
	var status := {"id":"P1","arrived":true,"phase":"LOAD","pos":Vector2(25,-1),"fixtures":{"plant/hall":{}}}
	pilot.drive(status)
	check(pilot.drive(status).is_empty() and pilot.step==2,"resume after manual construction")
	pilot.step = 1
	pilot.received({"result":"OK"})
	check(pilot.step==2,"build acknowledgement during manual movement")
	pilot.step = 4
	status.pos = Vector2(23,-1)
	check(pilot.drive(status).has("axis") and pilot.step==3,"navigate back before resuming action")
	var camp := Campus.new()
	for i in 1000:
		var point := Vector2(32*(i/10)+2,4*(i%10)+2)
		check(camp.locate(point)==camp.resolve(Vector3(point.x,0,point.y)),"campus resolution")
	var s := Plant.initial("shop",["P1","P2"])
	s.machine = true
	s.bags.P1.raw -= 32
	s.input = 32
	s.energized = true
	var ref := s.duplicate(true)
	for t in 501:
		Plant.advance(ref,t)
	for t in [17,23,182,273,500]:
		Plant.advance(s,t)
	check(s==ref and s.output==16 and Plant.conserved(s),"analytic equivalence")
	var command := {"p":"P1","pos":Vector2(25,-3),"domain":"hall","action":"drop","target":"","ship_x":18.0}
	var request := {"cmd":command,"tick":502,"layout":open,"power":true}
	check(Plant.run("shop",s,request)=="OK","drop")
	command.target = "item/1"
	command.p = "P2"
	command.pos = Vector2(25,-2)
	request.layout = shut
	check(Plant.run("shop",s,request)=="REACH","cannot pick through door")
	request.layout = open
	check(Plant.run("shop",s,request)=="OK","first pickup")
	command.p = "P1"
	check(Plant.run("shop",s,request)=="GONE" and Plant.conserved(s),"competing pickup")
	var stopped := Plant.initial("shop",["P1"])
	stopped.input = 10
	stopped.machine = true
	Plant.advance(stopped,1000)
	check(stopped.output==0,"no energy")
	stopped.energized = true
	Plant.advance(stopped,1024)
	check(stopped.output==1,"no backfill")
	var worker := Executor.new()
	var packet := {"request":1,"id":"shop","epoch":1,"op":"prepare","state":s}
	check(worker.handle(packet).checksum==hash(s),"verified snapshot")
	packet.op = "step"
	check(worker.handle(packet).has("error"),"shadow cannot write")
	packet.op = "grant"
	check(worker.handle(packet).checksum==hash(s),"activation")
	packet.op = "revoke"
	worker.handle(packet)
	for op in ["grant","step","prepare"]:
		packet.op = op
		check(worker.handle(packet).get("error")=="fenced","retired writer")
	print("Industry: %d assertions, %d failures" % [checks,failures])
	quit(int(failures != 0))
