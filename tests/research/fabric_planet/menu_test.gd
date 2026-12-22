extends "res://tests/research/fabric_planet/chest_test.gd"


func transfer(move: String, code: int, slot := -1, p := "P1") -> Dictionary:
	var row: Dictionary = stock.platforms[id] if stock.platforms.has(id) else stock.sockets[id]
	return {"move":move,"id":id,"revision":row.revision,"change":stock.bags[p].change,
		"item":code,"slot":slot}


func nearby(p := "P1") -> Dictionary:
	return stock.storage_view(p,WEST,false,0).nearby[id]


func _initialize() -> void:
	quit(1)
	check(stock.setup(["P1","P2"]),"setup")
	id = send(plan("floor")).id
	tick(1)
	check(act("make") and act("lid"),"chest")
	var box: Stock.Chest = stock.stands[id]
	var a: int = stock.bags.P1.scrap[0].id
	var b: int = stock.bags.P1.scrap[1].id
	var other: int = stock.bags.P2.scrap[1].id
	check(not nearby().has("items") and not send(transfer("put",a)).ok,"closed")
	check(act("open") and not box.accessible(),"physical opening")
	tick(130)
	check(box.lid.stop == "prop" and box.accessible(),"automatic support")
	check(not send(transfer("put",other)).ok,"private ID")
	check(not send(transfer("put",a,4)).ok,"invalid slot")
	check(not send(transfer("put",a),"P1",WEST,"build",true).ok,"wrong deck")
	check(not send(transfer("put",a),"P1",Vector2.ZERO).ok,"reach")
	check(stock.storage_view("P2",Vector2.ZERO,false,0).nearby.is_empty(),"distant snapshot")
	var stale := transfer("put",a)
	check(stock.act("P1","craft","craft",WEST,false,0).ok and not send(stale).ok,"bag revision")
	var kit: int = -stock.bags.P1.kit.back().id
	var put := transfer("put",a,3)
	check(send(put).ok and stock.construct("P1","build","op%d"%nonce,put,WEST,false,0,[]).replay,"idempotence")
	check(not send(transfer("put",b,3)).ok and box.cargo.size()==1,"occupied")
	check(send(transfer("put",kit,0)).ok and send(transfer("put",b,2)).ok,"non-contiguous")
	var before: float = box.lower_stop()
	check(send(transfer("shift",kit,1)).ok and box.lower_stop() == before,"same row")
	var race := transfer("take",kit)
	check(send(transfer("take",kit,-1,"P2"),"P2").ok and not send(race).ok,"two players one kit")
	check(stock.bags.P2.kit.back().id == -kit and nearby().items == PackedInt32Array([0,0,b,a]),"fixed places")
	check(nearby().items == nearby("P2").items and box.report().occupied == 12,"both views")
	tick(1)
	var state := {"model":"floor","depot":stock.platforms[id].report,"chest":box.report()}
	check(Index.valid_extra("chest",state) and not state.chest.has("items"),"sparse public schema")
	state.chest.occupied = 1
	check(not Index.valid_extra("chest",state),"forged occupancy")
	check(send(transfer("shift",b,0)).ok and send(transfer("put",kit,2,"P2"),"P2").ok,"move back")
	check(box.lower_stop() < before,"clearance based on place")
	check(send(transfer("put_stack",stock.bags.P1.scrap[0].id)).ok and box.cargo.size()==4,"partial stack")
	check(not send(transfer("put",stock.bags.P1.scrap[0].id)).ok,"full")
	check(send(transfer("take_stack",a)).ok and box.cargo.size()==1,"matching stack only")
	var old := transfer("take",kit)
	check(act("lower") and not send(old).ok and not nearby().has("items"),"closing race")
	tick(30)
	check(act("open"),"raise again")
	tick(30)
	check(send(transfer("all",0)).ok and box.cargo.is_empty() and stock.audit(),"empty")
	check(act("lid") and act("wheels") and not act("lid"),"convert to cart")
	check(send(transfer("put",b,3)).ok and box.report().mode=="cart" and box.report().kg==10,"cart load")
	check(act("carry") and stock.towing("P1") and not stock.storage_view("P1",WEST,false,0).nearby.has(id),"depart")
	var origin := id
	id = send(plan("floor",1)).id
	var park := request("place")
	park.carried = box.body.id
	check(send(park,"P1",EAST).ok and stock.stands[id].slots[b]==3 and not stock.towing("P1"),"park")
	tick(1)
	check(stock.platforms[origin].report.stored_kg == 0 and stock.platforms[id].report.stored_kg==10,"single load")
	check(send(transfer("take",b),"P1",EAST).ok,"cart unload")
	id = send(plan("wall")).id
	check(send({"work":"pine"}).ok and send({"work":"mount","id":id,"rev":stock.sockets[id].revision}).ok,"shelf")
	check(stock.act("P1","craft","shelf_kit",WEST,false,0).ok,"spare kit")
	a = stock.bags.P1.scrap[0].id
	b = stock.bags.P1.scrap[1].id
	var item: int = stock.bags.P1.kit[0].id
	check(item>0 and not send(transfer("put",-item)).ok,"shelf constraint")
	var left: float = stock.report(stock.sockets[id]).left
	check(send(transfer("put",b)).ok and stock.report(stock.sockets[id]).left > left,"shelf reaction")
	check(send(transfer("put",a)).ok and send(transfer("take",b,-1,"P2"),"P2").ok,"shelf selection")
	check(nearby().items == PackedInt32Array([a]) and stock.bags.P2.scrap.back().id == b,"shelf identity")
	check(stock.audit() and stock.units == 80,"conservation")
	print("MENU checks=",checks," errors=",errors)
	quit(1 if errors else 0)
