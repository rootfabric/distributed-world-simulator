extends SceneTree
const Lab = preload("res://scripts/research/surface_cave/stream_lab.gd")
const Grid = Lab.Grid
const Basin = Grid.Watershed
const SEED := 20260726
var failed := false
var checks := 0


func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failed = true
		printerr("FAIL ",message)


func _sample(grid: Grid, site: int) -> Dictionary:
	var d := Grid.location(Lab.SITES[site])
	var basis := Grid.basis(d)
	var low := INF
	var high := -INF
	var incision := 0.0
	var change := 0.0
	var count := 0
	var heights := PackedFloat64Array()
	for y in range(-24,25):
		for x in range(-24,25):
			var v := (d+basis*Vector3(x,0,y)*100/Grid.R).normalized()
			var s := grid.rules.sample(v)
			var field := grid.watershed.sample(v,s,Grid.LAST)
			low = minf(low,field.x)
			high = maxf(high,field.x)
			heights.append(field.x)
			if field.y>.2: count += 1
			if field.y>incision:
				incision = field.y
				var dry := s.duplicate()
				dry.moisture = 0
				change = grid.watershed.sample(v,dry,Grid.LAST).x-field.x
	print("site=",site+1," min=",low," max=",high," cuts=",count," depth=",change)
	return {"heights":heights,"relief":high-low,"depth":change,"count":count}


func _initialize() -> void:
	var g := Grid.new()
	var old := Grid.new()
	var other := Grid.new()
	check(g.setup(true,true,SEED) and old.setup(false,false,SEED) and other.setup(true,true,SEED+1),"setup")
	for point in Lab.SITES:
		var d := Grid.location(point)
		var s := old.rules.sample(d)
		check(old.surface(d)==Grid.height(old.rules.sample(d.normalized())),"legacy elevation")
		check(g.rules.sample(d)==other.rules.sample(d),"detail seed preserves Earth")
		for kind in [1,2,3]:
			s.water_kind = kind
			check(g.watershed.sample(d,s,17)==Vector3(Grid.height(s),0,0),"water preserved")
	var plain := _sample(g,1)
	var upland := _sample(g,4)
	check(plain.relief<upland.relief and plain.depth<10.0,"plain")
	check(upland.count>plain.count and upland.depth>25,"wet hills")
	check(upland.heights!=_sample(other,4).heights,"new seed")
	check(other.setup(true,true,SEED),"restore seed")
	check(upland.heights==_sample(other,4).heights,"same seed, different cache history")
	var flow := g.watershed
	var donors := {}
	var uphill := 0
	for k in flow.outlets:
		var q: Vector3i = flow.outlets[k]
		if k==q: continue
		if flow.nodes[q].x>=flow.nodes[k].x: uphill += 1
		donors[q] = int(donors.get(q,0))+1
	var junctions := 0
	for n in donors.values():
		if n>=2: junctions += 1
	check(uphill==0 and junctions>10,"downhill confluences")
	print("junctions=",junctions," uphill=",uphill)
	var high := Grid.location(Lab.SITES[2])
	check(g.geology(high,4300,.6)!=old.geology(high,4300,.6),"new joints")
	for d in [Vector3.UP,Vector3.DOWN,Vector3(1,1,1).normalized(),Vector3(0,1,1).normalized()]:
		var delta := Vector3(1,-1,0)*1e-11
		check(absf(g.surface(d+delta)-g.surface(d-delta))<.05,"chart continuity")
	check(g.setup(false,false,SEED) and not g.watershed and not g.natural,"switch off")
	print("WATERSHED checks=",checks," failed=",failed)
	quit(1 if failed else 0)
