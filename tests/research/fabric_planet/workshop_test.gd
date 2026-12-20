extends SceneTree
const Bench = preload("res://scripts/research/fabric_planet/workshop_stock.gd")
const Parts = Bench.Parts
const Hinge = Bench.Hinge
const Stream = preload("res://scripts/runtime/networked_gameplay/planet_duo/visibility_stream.gd")
const View = preload("res://scripts/research/fabric_planet/workshop_view.gd")
const SIDE := Vector2(-7.2,-1)
const EAST := Vector2(-4.4,-1)
const CELL := Vector2i(-5,-1)
var bench := Bench.new()
var n := 0
var errors := 0
var nonce := 0
var id := 0


func check(ok: bool, label: String) -> void:
	n += 1
	if not ok:
		errors += 1
		push_error(label)


func command(spec: Dictionary, p := "P1", pos := SIDE, kind := "build", bodies := []) -> Dictionary:
	nonce += 1
	return bench.construct(p,kind,"op%d" % nonce,spec,pos,false,0,bodies)


func work(action: String) -> Dictionary:
	return {"id":id,"rev":bench.sockets[id].revision,"work":action}


func plan(kind: String, turn := 3) -> Dictionary:
	return {"piece":kind,"cell":CELL,"deck":false,"turn":turn}


func parts() -> void:
	var pine := Parts.part(1,0,"pine",2.0,0.02)
	var oak := Parts.part(2,0,"oak",2.0,0.02)
	var thick := Parts.part(3,0,"pine",2.0,0.04)
	check(pine.mass == 20 and oak.mass == 30 and oak.axial_n_m > pine.axial_n_m,"density and modulus")
	check(thick.mass == 40 and thick.axial_n_m == 2 * pine.axial_n_m,"area")
	var planks := Parts.cut(pine,0.8)
	check(planks[0].mass == 8 and is_equal_approx(planks[1].mass,11.9) and (
		is_equal_approx(planks[2].mass,0.1) and planks[1].origin == pine.origin),"kerf")
	check(Parts.cut(pine,NAN).is_empty() and Parts.cut(pine,1.99).is_empty(),"bad length")
	for x in [0.25,0.75]:
		var f := Parts.assembly([{"mass":8.0,"x":0.5},{"mass":100/9.81,"x":x}],true)
		check(is_equal_approx(f.left - 4*9.81,100*(1-x)) and (
			is_equal_approx(f.right - 4*9.81,100*x) and is_equal_approx(f.com,f.right/(f.kg*9.81))),"reactions")
	var edge := [{"mass":10.0,"x":1.1}]
	check(not Parts.assembly(edge,false).stable and Parts.assembly(edge,true).left < 0,"uplift")


func dynamics() -> void:
	var part := {"length":1.0,"mass":12.0}
	var h := Hinge.new(Vector2.ZERO,0,part)
	check(h.inertia == 4.0,"inertia")
	h.advance(10*0.2,0.01,[])
	check(h.angle == 0 and h.speed == 0,"static friction")
	h.advance(10*0.8,0.01,[])
	check(h.speed > 0,"long arm")
	var ideal := Hinge.new(Vector2.ZERO,0,part)
	ideal.friction = 0.0
	ideal.advance(8,0.01,[])
	check(is_equal_approx(ideal.speed / 0.01,2.0),"acceleration")
	var ticks := 1
	while h.stop != "open" and ticks < 300:
		h.advance(8,0.01,[])
		ideal.advance(8,0.01,[])
		ticks += 1
		if ticks == 130:
			check(ideal.stop == "open" and h.stop == "free","friction delays opening")
	check(h.stop == "open" and h.speed == 0,"hard stop")
	h.advance(0,1.0,[])
	check(h.angle == PI/2,"no gravity about vertical axis")
	var box := h.point(0.9,PI/4)
	h.advance(-100.0,1.0,[[box,0.12]])
	check(h.stop == "blocked" and h.speed == 0 and h.angle > PI/4 and (
		not h.touches(box,0.12,h.angle)),"swept obstacle")
	h.advance(-100.0,1.0,[])
	check(h.stop == "closed" and h.speed == 0,"obstacle removed")


func sockets() -> void:
	check(bench.setup(["P1","P2"]), "setup")
	id = command(plan("door")).id
	check(id == 81 and command(plan("roof",0)).ok, "lintel")
	check(not command(work("mount")).ok and not command({"work":"pine"},"P2",EAST).ok,"need wood and bench")
	var cut := {"work":"pine"}
	check(command(cut).ok and bench.construct("P1","build","op%d" % nonce,cut,SIDE,false,0,[]).replay
		and bench.timber.hands.P1.size() == 2,"one blank per operation")
	check(not command(work("mount"),"P1",SIDE,"build",[Vector2(-6,-1)]).ok,"occupied opening")
	check(command(work("mount")).ok and bench.blocked(Vector2(-6,-1)),"closed collision")
	var s: Dictionary = bench.sockets[id]
	var serial: int = s.part.serial
	var old := work("push")
	var fake := old.duplicate()
	fake.torque = 100.0
	check(not command(fake).ok and not command(old,"P2",Vector2.ZERO).ok,"forged or distant effort")
	check(command(old).ok and command(old,"P2",EAST).ok,"two hands")
	for i in 20:
		bench.advance_hinges(1.0/30,[],0)
	check(s.hinge.angle == 0 and s.hinge.speed == 0,"opposite torques")
	check(command(work("lock")).ok and not command(work("push")).ok and (
		not command(work("detach")).ok and command(work("lock")).ok),"wedge")
	check(command(work("push")).ok,"push")
	var version := bench.public_revision
	var box: Dictionary = bench.loose.values()[0]
	var start: Vector2 = box.anchor
	box.anchor = s.hinge.point(1.0,PI/4)
	for i in 40:
		bench.advance_hinges(1.0/30,[],0)
	check(bench.public_revision > version and s.hinge.stop == "blocked","passive publication and crate")
	box.anchor = start
	check(command(work("detach")).ok and bench.walls.size() == 2 and bench.audit(),"frame and roof remain")
	check(command(work("mount")).ok and s.part.serial == serial and not command(old).ok,"ABA")
	check(not command({"id":id,"socket":s.revision},"P1",SIDE,"remove").ok,"attached frame")
	check(command(work("detach")).ok and not command({"id":id,"socket":s.revision},"P1",SIDE,"remove").ok,"supported roof")
	id = command(plan("wall",0)).id
	check(command(work("mount")).ok and bench.sockets[id].part.serial == serial,"reuse on shelf")
	s = bench.sockets[id]
	check(command(work("push")).ok and not command(work("detach")).ok and bench.audit(),"cargo retained")
	var f := bench.report(s)
	check(Stream.Index.valid_extra("joint",{"model":"wall","joint":f}) and f.left > f.right,"shelf schema")
	check(command(work("shift")).ok and bench.report(s).right > bench.report(s).left,"shift load")
	check(command(work("pull")).ok and command(work("detach")).ok and bench.audit(),"unload")
	for i in 4:
		check(command({"work":"oak"}).ok,"oak stock")
	check(not command({"work":"oak"}).ok and bench.audit(),"finite timber")


func depot_obstacle() -> void:
	bench = Bench.new()
	check(bench.setup(["P1","P2"]) and command({"work":"oak"}).ok,"fresh site")
	id = command(plan("door",0)).id
	check(command(work("mount")).ok,"hang oak")
	var h: Hinge = bench.sockets[id].hinge
	var floor_id: int = command(plan("floor",0)).id
	check(floor_id != 0,"install bin beside closed leaf")
	for container in ["box","barrel"]:
		if container == "barrel":
			check(command({"id":floor_id,"revision":bench.platforms[floor_id].revision,
				"task":"switch"}).ok,"change liner")
		h.advance(200.0,1.0,bench.obstacles(id,[],0))
		check(h.stop == "blocked" and h.angle > 0 and h.angle < 0.46,"swept "+container)
		h.advance(-200.0,1.0,bench.obstacles(id,[],0))
		check(h.stop == "closed","reverse away from bin")
	check(command({"id":floor_id,"revision":bench.platforms[floor_id].revision},
		"P1",SIDE,"remove").ok,"clear bin")
	h.advance(200.0,1.0,bench.obstacles(id,[],0))
	check(h.stop == "open","full travel")
	h.advance(-h.inertia * (PI/2 - 0.46) - h.friction,1.0,[])
	check(is_equal_approx(h.angle,0.46) and not command(plan("floor",0)).ok,
		"cannot install penetrating bin")
	check(command(plan("floor",2)).ok and bench.audit(),"rotated bin clears panel")


func stream() -> void:
	var out := Stream.new()
	var inbound := Stream.new()
	var h := Hinge.new(Vector2.ZERO,0,{"length":1.0,"mass":12.0})
	var state := {"model":"door","turn":0,"cell":CELL,"id":"item/81","kind":"building",
		"pos":SIDE,"publisher":"A","owner":"gateway","seq":2,"epoch":1,"deck":false,
		"order":1,"lod":"near","joint":bench.report({"revision":1,"hinge":h,"part":{"wood":"pine","mass":12.0}})}
	var initial := out.publish({state.id:state})
	check(inbound.receive(initial) == "","first pose")
	state = state.duplicate(true)
	state.seq = 8
	state.joint.angle = 0.7
	check(inbound.receive(out.publish({state.id:state})) == "","new pose")
	var stale := out.publish({state.id:initial.events[0].state})
	check(inbound.receive(stale) == "visibility revision" and (
		inbound.visible[state.id].joint.angle == 0.7),"reject older physics")
	stale.events[0].state.seq = state.seq
	check(inbound.receive(stale) == "visibility revision","conflicting physics at same tick")
	state.joint.items = [1,2,3]
	check(not Stream.Index.project({"kind":"building","state":state},1.0).has("joint"),"no private manifests")
	stale.events[0].state = state
	check(inbound.receive(stale) == "visibility fields","strict client")


func _initialize() -> void:
	quit(1)
	parts()
	dynamics()
	sockets()
	depot_obstacle()
	stream()
	print("WORKSHOP checks=",n," errors=",errors)
	quit(1 if errors else 0)
