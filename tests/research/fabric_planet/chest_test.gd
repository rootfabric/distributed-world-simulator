extends SceneTree
const Stock = preload("res://scripts/research/fabric_planet/chest_stock.gd")
const View = preload("res://scripts/research/fabric_planet/chest_view.gd")
const Index = preload("res://scripts/runtime/networked_gameplay/planet_duo/visibility_index.gd")
const Lid = Stock.Lid
const WEST := Vector2(-7.2,-1)
const EAST := Vector2(-4.8,0.45)
var stock := Stock.new()
var checks := 0
var errors := 0
var nonce := 0
var id := 0


func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		push_error(label)
		errors += 1


func send(spec: Dictionary, p := "P1", pos := WEST, kind := "build", deck := false) -> Dictionary:
	nonce += 1
	return stock.construct(p,kind,"op%d"%nonce,spec,pos,deck,0,[])


func request(key: String) -> Dictionary:
	return {"chest":key,"id":id,"revision":stock.platforms[id].revision}


func act(key: String, p := "P1", pos := WEST) -> bool:
	return send(request(key),p,pos).ok


func plan(piece: String, z := -1, turn := 0) -> Dictionary:
	return {"piece":piece,"cell":Vector2i(-5,z),"turn":turn,"deck":false}


func tick(count: int) -> void:
	for i in count:
		stock.advance_platforms()


func dynamics() -> void:
	var lid := Lid.new({},4.0)
	check(is_equal_approx(lid.gravity(),-9.81),"horizontal moment")
	check(is_equal_approx(lid.inertia,1.0/3),"edge inertia")
	lid.angle = PI/3
	lid.stop = "prop"
	check(is_equal_approx(lid.gravity(),-4.905),"60 degree moment")
	lid.step_lid(1,0,Lid.OPEN)
	check(lid.angle == PI/3 and lid.accessible(),"support carries full load")
	check(lid.control("prop"),"release support")
	lid.friction = 0
	lid.step_lid(0.01,0,Lid.OPEN)
	check(is_equal_approx(lid.speed,-0.14715) and not lid.accessible(),"initial acceleration")
	lid.step_lid(1,0,Lid.OPEN)
	check(lid.angle == 0 and lid.speed == 0 and lid.stop == "closed","lower stop")
	lid.control("raise")
	lid.step_lid(1,0,Lid.ceiling(0.105))
	check(lid.stop == "shelf" and absf(rad_to_deg(lid.angle)-40)<0.3 and not lid.accessible(),"swept bracket")
	lid.step_lid(4,0,Lid.OPEN)
	check(lid.stop == "closed","hand expires")
	lid.angle = PI/3
	lid.friction = 5.0
	lid.stop = "falling"
	lid.step_lid(1.0/30,0,Lid.OPEN)
	check(lid.speed == 0 and lid.angle == PI/3,"static friction")


func release_and_repair() -> void:
	var lid := Lid.new({},4.0)
	lid.control("raise")
	for i in 11:
		lid.step_lid(1.0/30,0,Lid.OPEN)
	check(lid.stop == "lifting" and lid.speed > 0 and lid.control("lower"),"release near upper stop")
	lid.step_lid(1.0/30,0,Lid.OPEN)
	check(lid.stop == "falling" and lid.speed == 0 and lid.angle == Lid.OPEN and (
		not lid.accessible() and not lid.control("prop")),"free impact never grants access")
	lid.step_lid(1.0/30,0,Lid.OPEN)
	check(lid.angle < Lid.OPEN and lid.speed < 0,"falls immediately after impact")

	lid = Lid.new({},4.0)
	lid.control("raise")
	var ceiling := Lid.ceiling(0.105)
	for i in 8:
		lid.step_lid(1.0/30,0,ceiling)
	check(lid.stop == "lifting" and lid.control("lower"),"release near bracket")
	lid.step_lid(1.0/30,0,ceiling)
	check(lid.stop == "falling" and lid.angle == ceiling and lid.speed == 0,"free impact on shelf")
	lid.step_lid(1.0/30,0,ceiling)
	check(lid.angle < ceiling and lid.speed < 0,"free drop from bracket")

	stock = Stock.new()
	check(stock.setup(["P1","P2"]),"repair site")
	id = send(plan("floor")).id
	var wall: int = send(plan("wall")).id
	check(send({"work":"pine"}).ok and send({"work":"mount","id":wall,
		"rev":stock.sockets[wall].revision}).ok and act("make") and act("lid"),"assembly below bracket")
	stock.contacts.P1 = [false,Vector2i(-5,-1)]
	stock.contacts.P2 = [false,Vector2i(-5,-1)]
	tick(35)
	stock.contacts.clear()
	check(stock.platforms[id].breaks == 1 and act("raise"),"overload before lift")
	tick(20)
	var box: Stock.Chest = stock.stands[id]
	check(box.lid.angle > Lid.ceiling(0.105) and box.lid.stop == "shelf","low stand increases clearance")
	check(not send({"task":"repair","id":id,"revision":stock.platforms[id].revision}).ok and (
		box.lid.angle <= stock.upper_stop(id)),"repair cannot push lid through shelf")
	check(act("lower"),"release under shelf")
	tick(20)
	check(act("bolt") and act("carry") and send({"task":"repair","id":id,
		"revision":stock.platforms[id].revision}).ok and stock.audit(),"repair after removal")


func storage() -> void:
	check(stock.setup(["P1","P2"]), "setup")
	id = send(plan("floor")).id
	tick(1)
	check(act("make") and act("lid") and stock.audit(),"assemble")
	var box: Stock.Chest = stock.stands[id]
	var lid_id: int = box.lid.item.id
	var original: int = box.body.id
	var stale := request("put")
	check(not act("put") and not act("take"),"closed access")
	var fake := request("raise")
	fake.angle = PI/2
	check(not send(fake).ok and not send(request("raise"),"P1",WEST,"build",true).ok and (
		not act("raise","P1",Vector2.ZERO)),"forged pose, frame and reach")
	check(not send({"task":"put","revision":stale.revision,"id":id}).ok and (
		not send({"task":"switch","revision":stale.revision,"id":id}).ok),"legacy commands")
	check(not send({"revision":stale.revision,"id":id},"P1",WEST,"remove").ok,"occupied stand")
	check(not act("carry") and act("bolt") and not act("raise") and not act("lid") and act("bolt"),"bolt")
	var wall: int = send(plan("wall")).id
	check(send({"work":"pine"}).ok and send({"work":"mount","id":wall,"rev":stock.sockets[wall].revision}).ok,"shelf")
	check(act("raise"),"raise against shelf")
	var before := stock.public_revision
	tick(30)
	check(stock.public_revision > before and box.lid.stop == "shelf" and not act("put") and (
		not act("bolt") and not act("prop")),"shelf denies access")
	check(act("lower") and send({"work":"detach","id":wall,"rev":stock.sockets[wall].revision}).ok,"clear")
	tick(30)
	check(box.lid.angle == 0 and act("raise"),"close and lift")
	tick(30)
	check(act("prop") and not act("bolt"),"prop and no bolt")
	tick(130)
	check(box.lid.accessible() and not send({"work":"mount","id":wall,"rev":stock.sockets[wall].revision}).ok,
		"support and late bracket")
	check(not send(stale).ok,"old request")
	var kg: float = box.report().kg
	var com: Vector3 = box.report().center
	var put := request("put")
	check(send(put).ok and stock.construct("P1","build","op%d"%nonce,put,WEST,false,0,[]).replay,"one put")
	check(box.cargo.size() == 1 and box.report().kg == kg+2 and box.report().center.x < com.x,"mass and offset")
	var token: int = box.cargo[0].id
	check(act("tall") and act("lower"),"large cargo")
	tick(30)
	check(box.lid.stop == "cargo" and box.lid.angle > 0 and not act("bolt") and not act("take"),"jam")
	check(is_equal_approx(0.085*sin(box.lid.angle)-0.08*cos(box.lid.angle),0.03),"corner clearance")
	check(act("raise"),"free jam")
	tick(30)
	check(act("prop"),"prop again")
	var take := request("take")
	check(act("lower") and not send(take,"P2").ok and box.cargo.size() == 2,"close wins race")
	tick(30)
	check(act("raise"),"retry")
	tick(30)
	var close := request("lower")
	check(act("take","P2") and not send(close).ok and box.cargo.size() == 1,"take wins race")
	check(act("lower"),"gravity")
	tick(30)
	check(box.lid.angle == 0 and act("bolt") and act("carry","P2"),"pick up")
	check(stock.carried_chest("P2") == original and stock.audit(),"unique carried object")
	var old := id
	id = send(plan("floor",1)).id
	stock.contacts.P2 = [false,Vector2i(-5,1)]
	tick(1)
	var carried_load: float = stock.platforms[id].report.ground_n
	check(stock.platforms[id].report.stored_kg == 0 and stock.platforms[id].report.people_kg == 161,
		"kit recovered by P2 plus parcel travel with player")
	var place := request("place")
	place.carried = original+1
	check(not send(place,"P2",EAST).ok,"wrong parcel")
	place.carried = original
	check(send(place,"P2",EAST).ok and not send(place,"P2",EAST).ok,"place once")
	tick(2)
	check(is_equal_approx(stock.platforms[id].report.ground_n,carried_load),"no double count at handoff")
	check(stock.stands[id].cargo[0].id == token and stock.carried_chest("P2")==0 and (
		stock.platforms[old].report.stored_kg == 0 and stock.platforms[id].report.stored_kg == 10),"transfer mass")
	var state := {"model":"floor","depot":stock.platforms[id].report,"chest":box.report()}
	check(Index.valid_extra("chest",state),"public schema")
	state.chest.items = [token]
	check(not Index.valid_extra("chest",state),"no item manifests")
	check(act("bolt","P2",EAST) and act("lid","P2",EAST) and box.cargo[0].id == token,"detach retains load")
	check(not act("salvage","P2",EAST) and act("take","P2",EAST) and stock.bags.P2.scrap.back().id == token,
		"recover the same item")
	for i in 4:
		check(act("put","P2",EAST),"load every slot")
	check(not act("put","P2",EAST) and stock.audit(),"full chest")
	for i in 4:
		check(act("take","P2",EAST),"empty every slot")
	check(act("lid","P2",EAST) and box.lid.item.id == lid_id and stock.audit(),"same lid")
	check(act("lid","P2",EAST) and act("salvage","P2",EAST) and stock.audit(),"salvage")


func _initialize() -> void:
	quit(1)
	dynamics()
	storage()
	release_and_repair()
	print("CHEST checks=",checks," errors=",errors)
	quit(1 if errors else 0)
