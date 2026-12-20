extends SceneTree
const Patch = preload("res://scripts/research/ecology/v2/living_patch/patch.gd")
const Record = preload("res://scripts/research/ecology/v2/living_patch/record.gd")
const Legacy = preload("res://scripts/research/ecology/v2/resource_lifecycle_runtime_v1.gd")
const Arch = Patch.Arch
var checks := 0
var failed := 0
var m := Patch.new()

func check(ok: bool, title: String) -> void:
	checks += 1
	if not ok:
		failed += 1
		push_error(title)

func _init() -> void:
	controls()
	genetics()
	neighbors()
	replay()
	print("LIVING_CHECKS checks=%d failed=%d" % [checks,failed])
	quit(int(failed != 0))

func controls() -> void:
	for line in 2:
		var s := m.create(13,"empty","off",{"common":true})
		m.found(s,27,line)
		var observed := false
		for i in 55:
			s = m.step(s,false)
			for p in s.plants:
				if p.stage == 5 and p.budget.demand == 0:
					observed = true
					check(p.budget.growth == 0,"growth without tips")
		check(observed and s.history.any(func(h): return h.generation >= 2),"seed to seed line %d" % line)
		print("line ",line, " births ",s.history.size()," uptake ",s.flows.roots," basal ",s.flows.basal)
	var stock := Arch.Body.stock(100)
	var legacy := Legacy._growth_grant(stock,{"growth":{"transfer_permille":500,"max_transfer":stock}},1000,
		{"received":Arch.Body.stock(),"tips":[]})
	check(legacy.energy_mj == 50,"legacy transfer fixture")
	for zero in ["water","food","light"]:
		var s := m.create(13,"community","off",{"zero":zero})
		for t in 45:
			s = m.step(s,false)
		check(s.plants.is_empty() and s.bank.is_empty() and s.flows.launched == 0 and Patch.totals(s)==s.initial,"zero "+zero)
	var a := m.create(10,"empty")
	a.cells[10].stocks.organic_mg = 87
	a.initial = Patch.totals(a)
	var b := a.duplicate(true)
	b.opts.mineral = false
	a = m.step(a)
	b = m.step(b)
	check(a.cells[10].stocks.nutrient_mg - b.cells[10].stocks.nutrient_mg == a.flows.recycled and a.flows.recycled>0 and b.flows.recycled==0,"recycling")

func genetics() -> void:
	var distinct := {}
	for line in 4:
		var g := Arch.founder(line)
		var full: Dictionary = Arch.compile(g)[5]
		distinct[Arch.Body.topology_signature(full.body)] = true
		check(full.order >= 1 and full.volume > 0 and full.depth>0 and full.reach>0 and full.area>0,"morphology")
		print("form ",line," ",[full.order,full.height,full.radius,full.volume,full.angles,full.depth,full.reach,full.area,full.cost])
		check(Arch.inherit_genes(g,0,"off") == g,"mutations disabled")
		check(Arch.inherit_genes(g,0,"small").rise != g.rise,"regulatory")
		check(Arch.inherit_genes(g,0,"structural").buds != g.buds,"structural")
	check(distinct.size() == 4,"topologies")
	var low := Arch.founder(0)
	low.rise = 50
	low.fork = 85
	low.blade = 340
	for module in Arch.compile(low)[5].body:
		if module.role not in ["attachment","absorber"]:
			check(module.end_mm[1] >= 10,"aerial tissue above soil")
	var invalid := Arch.founder(2)
	invalid.buds = 4
	check(not Arch.valid(invalid),"module bound")
	var s := m.create(20260912,"ancestor")
	for i in 64:
		s = m.step(s,false)
	var inherited := {}
	for h in s.history:
		inherited[h.g] = true
	var raised := {}
	for g in inherited:
		var garden := m.create(12,"empty","off",{"common":true})
		m.found(garden,27,0,g)
		for i in 8:
			garden = m.step(garden,false)
		if not garden.plants.is_empty():
			var body := m.form(garden.plants[0])
			raised[[body.height,body.area,body.depth,body.radius]] = true
	check(raised.size()>=2,"common garden divergence")
	print("common garden ",inherited.size()," genotypes, ",raised.size()," phenotypes")

func neighbors() -> void:
	var dry := m.create(20260921)
	for tick in range(1,151):
		dry = m.step(dry,false,"dry" if tick == 25 else ("rain" if tick == 107 else ""))
		if tick in [106,150]:
			check(dry.plants.is_empty() and dry.bank.is_empty(),"extinction is absorbing")
	var settled := {}
	for key in ["open","still","wall"]:
		var s := m.create(20260912,"ancestor","off",{"disperse": key!="still","barrier":key=="wall"})
		for t in 60:
			s = m.step(s,false)
		settled[key] = s.history.any(func(row): return row.cell%8 >= 4)
		if key == "still":
			check(s.history.all(func(row): return row.cell == 27),"no dispersal")
	check(settled.open and not settled.still and not settled.wall,"barrier and arrival")
	var a := m.create(8,"empty","off",{"common":true})
	m.found(a,28,1)
	m.found(a,27,0)
	for p in a.plants:
		p.stage = 5
	var b := a.duplicate(true)
	b.plants.pop_front()
	var shaded: int = m.canopy(a)[1].light
	var open: int = m.canopy(b)[1].light
	print("neighbor light ", shaded," -> ",open)
	check(shaded < open,"neighbor shading")

func replay() -> void:
	var a := m.create()
	var other := Patch.new()
	var b := other.create()
	var restored := false
	var counts := {}
	var before := PackedByteArray()
	for i in 150:
		if i < 32:
			before = Record.encode(a)
			b.plants.reverse()
			b = other.step(b,true)
		var next := m.step(a,false)
		if i < 32:
			check(Record.encode(a)==before and Record.encode(next)==Record.encode(b),"order/parallel/atomic %d" % i)
		a = next
		if not restored and not a.bank.is_empty() and a.plants.size()>20:
			var bytes := Record.encode(a)
			b = Record.decode(bytes)
			check(b == a,"restore propagules")
			bytes[-1] ^= 1
			check(Record.decode(bytes).is_empty(),"corruption")
			var broken := a.duplicate(true)
			broken.history.back().parent = broken.history.size()
			check(Record.decode(Record.encode(broken)).is_empty(),"invalid ancestry")
			for problem in ["mode","sun","stage","mass"]:
				broken = a.duplicate(true)
				var plant: Dictionary = broken.plants[0]
				match problem:
					"mode": broken.erase("mode")
					"sun": plant.budget.erase("sun")
					"stage": plant.stage = (plant.stage + 1) % 6
					"mass":
						plant.mass -= 1
						plant.food += 1
				check(Record.decode(Record.encode(broken)).is_empty(),"inconsistent snapshot "+problem)
			restored = true
		if a.history.size() >= 257:
			for n in [255,256,257]:
				var state := a.duplicate(true)
				state.history.resize(n)
				state.plants = state.plants.filter(func(p): return p.id<n)
				state.bank = state.bank.filter(func(seed): return seed.parent<n)
				state.initial = Patch.totals(state)
				counts[n] = Record.decode(Record.encode(state))==state and not m.step(state).is_empty()
			break
	check(restored and counts.size()==3 and not counts.values().has(false),"history boundaries")
	var full := a.duplicate(true)
	full.history.resize(Patch.MAX_HISTORY+1)
	check(m.step(full).is_empty() and m.error=="HISTORY_FULL","overflow")
	check(Record.decode(Record.encode({"schema":"old"})).is_empty(),"old schema")
	print("history ",counts)
