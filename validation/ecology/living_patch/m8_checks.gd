extends SceneTree
const P = preload("res://scripts/research/ecology/v2/living_patch/patch.gd")
const R = preload("res://scripts/research/ecology/v2/living_patch/record.gd")
var failures := 0

func check(ok: bool,label: String):
	if not ok:
		failures+=1
		push_error(label)

func grants():
	var reference := 0
	var optimized := 0
	for t in 32:
		var a := {"width":8,"depth":8,"cell_size_mm":1000,"origin_mm":[0,0,0],"cells":[],"operation_count":0,"revision":0,"ledger":{"outputs":P.F.stock()}}
		for i in 64:
			a.cells.append({"stocks":{"water_mg":(i*t)%65,"nutrient_mg":(i+t)%40}})
		var b := a.duplicate(true)
		var demands := []
		for i in 480:
			var id := "p%06d"%i
			var c := hash([t,i])%64
			var pos := [c%8*1000+500,0,c/8*1000+500]
			demands.append(P.Ports.demand(id+".w",id,"water_mg",1+i%10,pos,0))
			demands.append(P.Ports.demand(id+".n",id,"nutrient_mg",1+i%18,pos,0))
		if t%2:
			demands.reverse()
		var stamp := Time.get_ticks_usec()
		var full := P.Field._allocate_owned_batch(a,demands)
		reference+=Time.get_ticks_usec()-stamp
		stamp=Time.get_ticks_usec()
		var fast := P.Succession.allocate(b,demands)
		optimized+=Time.get_ticks_usec()-stamp
		check(full.success and a.cells==b.cells and full.grants.size()==fast.size(),"stocks")
		for grant in full.grants:
			check(fast[grant.request_id]==grant.granted,"grant")
	print("30720 claims reference/fast us ",reference," ",optimized)

func _init():
	grants()
	var soil := {"wood_pool":100,"humus":0,"stocks":{"nutrient_mg":0,"water_mg":0}}
	P.Succession.soil(soil,true)
	check(soil.wood_pool==100,"drought")
	soil.stocks.water_mg=100
	for i in 250:
		P.Succession.soil(soil,true)
		check(soil.wood_pool+soil.humus+soil.stocks.nutrient_mg==100,"soil balance")
	check(soil.stocks.nutrient_mg==100,"mineralization")
	check(P.Succession.light(1,300)>P.Succession.light(0,300) and P.Succession.light(1,1000)<P.Succession.light(0,1000),"light strategies")
	var model := P.new()
	var s := model.create(20260912,"community","structural",{"grove":true,"morph":true,"spatial":true,"succession":true})
	for i in 80:
		s=model.step(s,true)
	var bytes := R.encode(s)
	var copy := R.decode(bytes)
	if copy.is_empty():
		quit(1)
		return
	copy.bank.reverse()
	copy.plants.reverse()
	var next := model.step(s,true)
	check(P.new().step(copy,false)==next and R.encode(s)==bytes,"replay")
	check(model.perf.allocations==1 and P.totals(next)==s.initial,"allocation")
	copy.cells[0].wood_pool=-1
	check(not R.valid(copy),"invalid wood")
	print("M8 failures ",failures)
	quit(int(failures>0))
