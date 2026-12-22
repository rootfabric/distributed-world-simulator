extends SceneTree
const Stock = preload("res://scripts/runtime/networked_gameplay/planet_duo/build_stock.gd")
const Shadow = preload("res://scripts/research/fabric_planet/builder_shadow.gd")
const Model = Shadow.Model
var checks := 0
var errors := 0


func check(ok: bool, what: String) -> void:
	checks += 1
	if not ok:
		printerr("FAIL ", what)
		errors += 1


func plan(kind: String, turn := 0, cell := Vector2i(-5,-1), deck := false) -> Dictionary:
	return {"piece":kind, "turn":turn, "cell":cell, "deck":deck}


func wait_for(observer) -> Dictionary:
	var until := Time.get_ticks_msec() + 5000
	while Time.get_ticks_msec() < until:
		var result: Dictionary = observer.snapshot()
		if result.status != "pending":
			return result
		OS.delay_msec(1)
	return {"status":"timeout"}


func _initialize() -> void:
	quit(1)
	var p := {1:plan("wall"), 2:plan("door", 1), 3:plan("roof"), 4:plan("floor")}
	var result := Model.evaluate(p)
	print("STATIC ", result)
	if result.get("status") != "ready":
		return
	var parts: Array = result.parts
	var weight := 31.4 * 9.81
	check(absf(parts[0].kg - 62.8) < 1e-8, "wall volume")
	check(absf(parts[1].kg - (5.0-1.2*2.14)*0.16*78.5) < 1e-8, "door void")
	check(absf(parts[2].kg - 31.4) < 1e-8 and absf(parts[3].kg - 31.4) < 1e-8, "slabs")
	# Door-to-wall compliance ratio from the two successive vertical sections.
	var ratio := (2.14 / 0.8 + 0.36 / 2.0) / (2.5 / 2.0)
	var left: float = parts[0].load_n - parts[0].kg * 9.81
	var right: float = parts[1].load_n - parts[1].kg * 9.81
	check(absf(left / right - ratio) < 1e-9, "R3 stiffness split")
	check(absf(left + right - weight) < 1e-7, "roof equilibrium")
	check(absf(parts[2].settlement_m - left * 2.5 / (2e11*0.0032)) < 1e-12, "settlement")
	check(absf(result.mass_kg * 9.81 - result.reaction_n) < 1e-7, "base balance")
	check(Model.evaluate({4:p[4],3:p[3],2:p[2],1:p[1]}) == result, "order")
	var shared := Model.evaluate({11:plan("window",3), 12:p[3], 13:plan("roof",0,Vector2i(-7,-1))})
	check(shared.parts[0].links == [12,13], "one edge, two roofs")
	check(absf(shared.parts[0].load_n - shared.parts[0].kg*9.81 - 2*weight) < 1e-6, "shared load")
	var deck := Vector2i.ONE
	var aboard := {7:plan("wall",0,deck,true), 8:plan("roof",0,deck,true)}
	check(Model.evaluate(aboard).parts[1].links == [7], "deck-local support")
	check(Model.evaluate({1:p[1],2:aboard[8]}).reason == "UNSUPPORTED_ROOF", "separate frames")
	check(Model.evaluate({1:p[1],2:p[1]}).reason == "OCCUPIED", "duplicate")
	check(Model.evaluate({1:plan("metal")}).reason == "INVALID_PLAN", "grammar")
	var stock = Stock.new()
	check(stock.setup(["P1","P2"]), "stock")
	var observer = Shadow.new()
	var at := Vector2(-7.2,-1)
	for i in [1,2,3,4]:
		var built := stock.construct("P1","build",str(i),p[i],at,false,0,[at])
		check(built.ok, "place " + str(i))
		observer.changed(stock.walls)
	var before := var_to_bytes([stock.walls,stock.bags,stock.receipts])
	var live := wait_for(observer)
	check(live.status == "ready" and live.generation == 4 and live.parts.size() == 4, "latest generation")
	check(absf(live.mass_kg-result.mass_kg) < 1e-8, "same analytical model")
	check(before == var_to_bytes([stock.walls,stock.bags,stock.receipts]) and stock.audit(), "no writes")
	live.parts.clear()
	check(observer.snapshot().parts.size() == 4, "output isolation")
	var removed := stock.construct("P2","remove","take",{"id":stock.receipts["1"].result.id},at,false,0,[])
	check(removed.ok, "remove one of two supports")
	observer.changed(stock.walls)
	var after := wait_for(observer)
	check(after.parts.size()==3 and after.generation==5, "invalidation")
	observer.changed(stock.walls)
	observer.changed({2:{"plan":plan("roof")}})
	check(wait_for(observer).status == "error", "refuse stale valid result")
	observer.changed({})
	check(wait_for(observer).parts.is_empty(), "empty")
	var excess := {}
	for i in range(Model.LIMIT + 1):
		excess[i+1] = {"plan":p[1]}
	observer.changed(excess)
	check(observer.snapshot().get("reason") == "LIMIT", "bounded input")
	observer.changed({1:{"plan":p[1]}})
	check(wait_for(observer).status == "ready", "recover after limit")
	observer.close()
	print("FABRIC_SHADOW ", checks, " checks ", errors, " failures")
	quit(0 if errors == 0 else 1)
