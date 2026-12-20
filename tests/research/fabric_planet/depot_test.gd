extends SceneTree
const Stock = preload("res://scripts/research/fabric_planet/depot_stock.gd")
const Physics = Stock.Physics
const YardView = preload("res://scripts/research/fabric_planet/depot_view.gd")
const CELL := Vector2i(-5,-1)
const SIDE := Vector2(-7.2,-1)
var stock := Stock.new()
var n := 0
var errors := 0
var op := 0
var id := 0


func check(ok: bool, label: String) -> void:
	n += 1
	if not ok:
		push_error(label)
		errors += 1


func do_task(task: String, player := "P1") -> Dictionary:
	op += 1
	return stock.construct(player,"build","op-%d" % op,
		{"id":id,"task":task,"revision":stock.platforms[id].revision},SIDE,false,0,[])


func floor_plan() -> Dictionary:
	return {"piece":"floor","cell":CELL,"deck":false,"turn":0}


func _initialize() -> void:
	quit(1)
	check(stock.setup(["P1","P2"]), "setup")
	var built := stock.construct("P1","build","place",floor_plan(),SIDE,false,0,[])
	id = built.id
	check(built.ok and stock.audit(), "installation")
	var s: Dictionary = stock.platforms[id]
	stock.advance_platforms()
	check(s.report.limit_n == 1700.0 and is_equal_approx(s.report.ground_n,39.24), "dead load")
	check(is_equal_approx(s.report.settlement_m,19.62*(0.02/60e6 + 0.08/10e6 + 0.12/80000 + 0.02/10e6)), "series displacement")
	var req := {"id":id,"task":"put","revision":s.revision}
	var a := stock.construct("P1","build","fill",req,SIDE,false,0,[])
	var b := stock.construct("P1","build","fill",req,SIDE,false,0,[])
	check(a.ok and b.replay and s.items.size()==5 and stock.audit(), "idempotent fill")
	check(not stock.construct("P2","build","stale",req,SIDE,false,0,[]).ok, "stale writer")
	req.revision = s.revision
	check(not stock.construct("P2","build","far",req,Vector2.ZERO,false,0,[]).ok, "range")
	check(not stock.construct("P2","build","wrong",req,SIDE,true,0,[]).ok, "frame")
	req.load_n = -1
	check(not stock.construct("P2","build","fake",req,SIDE,false,0,[]).ok, "force injection")
	check(not stock.construct("P1","remove","lose",{"id":id,"revision":s.revision},SIDE,false,0,[]).ok, "loaded salvage")
	check(not do_task("switch").ok and do_task("take","P2").ok and stock.audit(), "transfer")
	check(stock.bags.P2.scrap.size()==41, "recipient")
	check(do_task("switch").ok, "barrel")
	for i in 3:
		do_task("put")
	var r := {"owner":"B","state":{"pos":Vector2(CELL),"ship_x":0.0}}
	stock.sample({"P1":r,"P2":r},{"P2":true})
	stock.advance_platforms()
	check(s.report.people_kg==157 and s.report.stored_kg==30, "connected mass")
	check(s.report.state=="overload" and s.damage==1, "excess")
	stock.sample({}, {})
	stock.advance_platforms()
	check(s.report.state=="damaged" and s.damage==1,"unload preserves damage")
	check(not stock.construct("P1","remove","dismount",{"id":id,"revision":s.revision},SIDE,false,0,[]).ok, "damaged salvage")
	stock.sample({"P2":r},{"P2":true})
	var events := []
	for i in 45:
		events.append_array(stock.advance_platforms())
	check(events==[id] and s.report.state=="broken" and s.breaks == 1,"one break")
	check(s.report.load_n==0 and s.report.ground_n>1700 and s.litres==30,"spill prevention")
	check(not do_task("put").ok and not do_task("repair").ok,"broken restrictions")
	for i in 3:
		do_task("take")
	check(not do_task("repair").ok,"standing on wreck")
	stock.sample({}, {})
	check(do_task("repair").ok and not do_task("repair").ok and s.repairs==1,"repair once")
	check(do_task("brace").ok and not do_task("brace").ok and stock.audit(), "reinforcement")
	stock.sample({"P1":r,"P2":r},{"P1":true,"P2":true})
	for i in 40:
		stock.advance_platforms()
	check(s.report.limit_n==3400 and s.damage==0 and s.report.people_kg==286, "two people after repair")
	stock.sample({}, {})
	check(stock.act("P2","handle","drop",Vector2(CELL),false,0).ok, "drop")
	stock.advance_platforms()
	check(s.report.loose_kg==2,"loose item")
	check(stock.act("P2","handle","lift",Vector2(CELL),false,0).ok,"pick")
	check(stock.construct("P1","remove","salvage",{"id":id,"revision":s.revision},SIDE,false,0,[]).ok and stock.audit(), "salvage")
	check(stock.bags.P1.kit.size()==2 and stock.platforms.is_empty(), "return both kits")
	var plan := floor_plan()
	plan.deck = true
	plan.cell = Vector2i.ONE
	var placed := stock.construct("P1","build","ship",plan,Vector2(19,1),true,18,[])
	stock.sample({"P2":{"owner":"C","state":{"pos":Vector2(19,1),"ship_x":18.0}}},{"P2":true})
	stock.advance_platforms()
	check(stock.platforms[placed.id].report.people_kg==157 and stock.audit(),"deck local")
	var fresh: Dictionary = stock.platforms[placed.id]
	check(fresh.revision > s.revision and fresh.damage == 0, "new installation")
	var rev: int = fresh.revision
	check(not stock.construct("P2","build","old-install",{"task":"put","id":placed.id,
		"revision":s.revision},Vector2(19,1),true,18,[]).ok and fresh.revision==rev, "old install rejected")
	var isolated := stock.projections(stock.walls,18)
	isolated[0].depot.damage = 30
	check(fresh.report.damage==0 and fresh.damage==0,"client copy")
	stock.sample({"P2":{"owner":"C","state":{"pos":Vector2(10,1),"ship_x":9.0}}},{"P2":true})
	stock.advance_platforms()
	check(fresh.report.people_kg==157 and fresh.report.state=="warning","moving deck contact")
	stock.sample({"P2":{"owner":"B","state":{"pos":Vector2(1,1),"ship_x":0.0}}},{"P2":true})
	stock.advance_platforms()
	check(fresh.report.people_kg==0,"no shore leak")
	var old := {"id":placed.id,"revision":rev}
	var pos := Vector2(19,1)
	check(not stock.construct("P1","remove","missing",{"id":placed.id},pos,true,18,[]).ok,"missing version")
	check(stock.construct("P1","remove","uninstall",old,pos,true,18,[]).ok,"versioned removal")
	check(stock.construct("P1","build","again",plan,pos,true,18,[]).id==placed.id,"same kit")
	check(not stock.construct("P1","remove","late",old,pos,true,18,[]).ok,"late removal")
	check(stock.construct("P1","remove","uninstall",old,pos,true,18,[]).replay and (
		stock.platforms.has(placed.id) and stock.audit()),"replay after reinstallation")
	var near := {"id":1,"deck":false,"pos":Vector2.ZERO,"depot":{}}
	var far := {"id":2,"deck":false,"pos":Vector2(2,0),"depot":{}}
	var mine := {"placed":[near,far],"owner":"B","pos":Vector2.ZERO}
	check(YardView.target_platform(mine,2)==far,"focus over closest")
	mine.placed.reverse()
	check(YardView.target_platform(mine,2)==far,"focus order")
	far.pos = Vector2(4,0)
	check(YardView.target_platform(mine,2)==near,"focus range")
	print("DEPOT_TEST ",n," checks ",errors," failures")
	quit(0 if errors==0 else 1)
