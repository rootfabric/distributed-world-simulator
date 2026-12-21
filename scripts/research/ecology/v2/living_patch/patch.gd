extends RefCounted
## LAB-only patch owner. Published states and cached developmental graphs are immutable.
const Succession = preload("succession.gd")
const Neighborhood = preload("neighborhood.gd")
const Crown = preload("crown.gd")
const Grove = preload("grove.gd")
const Arch = preload("architecture.gd")
const Field = preload("../local_environment_field_v1.gd")
const F = preload("../environment_field_contract_v1.gd")
const Ports = preload("../organism_environment_ports_v1.gd")
const Worksets = preload("../population_workset_plan_v1.gd")
const SCHEMA := "eco.living-patch.v1"
const START := [0, 3, 5, 7, 17, 18, 21, 23, 32, 35, 37, 39, 49, 50, 53, 55]
const SEED_M := 15
const SEED_E := 27
const MAX_HISTORY := 65536
const MAX_BANK := 4096
const LIFETIME := 18
var cache := {}
var error := ""
var perf := {}

static func roll(s: Dictionary, id: int, event: String) -> int:
	return hash([s.seed, s.tick, id, event]) & 0x7fffffff

func form(p: Dictionary) -> Dictionary:
	var key: Dictionary = p.g
	if not cache.has(key):
		cache[key] = Grove.compile(p.g) if p.g.version==2 else Arch.compile(p.g)
	var m: Dictionary = cache[key][p.stage]
	if p.has("crown"):
		m=m.duplicate()
		m.height=p.crown.height
		m.area=p.crown.area
		m.shadows=p.crown.shadows
	return m

func create(seed_value := 20260912, mode := "community", mutations := "structural",
		options := {}) -> Dictionary:
	cache.clear()
	var s := {"schema": SCHEMA, "seed": seed_value, "tick": 0, "mode": mode,
		"mutation": mutations, "opts": {"disperse": true, "barrier": false, "mineral": true,
		"common": false, "zero": "", "dry": false}, "cells": [], "plants": [], "bank": [],
		"history": [], "events": [], "flows": {"rain": 0, "evap": 0, "runoff": 0,
		"transpired": 0, "sun": 0, "spent": 0, "recycled": 0, "shed": 0, "death": 0,
		"lost": 0, "launched": 0, "roots": 0, "basal": 0}, "initial": []}
	s.opts.merge(options, true)
	if s.opts.get("spatial",false) and not (s.opts.get("grove",false) and s.opts.get("morph",false)):
		return fail("SPATIAL_REQUIRES_MORPH_GROVE")
	var side: int = s.opts.get("side",8)
	if s.opts.get("succession",false) and not s.opts.get("spatial",false):
		return fail("M8_REQUIRES_SPATIAL")
	if side!=8 and (side!=16 or not s.opts.get("grove",false)) and not (side==32 and s.opts.get("succession",false)):
		return fail("PATCH_SIZE")
	for i in side*side:
		var x := (i % side)*8/side
		var z := (i / side)*8/side
		var wet := 5 if s.opts.common else x
		var sun := 900 if s.opts.common else 560 + z * 60
		s.cells.append({"stocks": {"water_mg": 0 if s.opts.zero == "water" else 35 + wet * 12,
			"nutrient_mg": 0 if s.opts.zero == "food" else (300 if s.opts.common else 150 + (7 - z) * 26),
			"organic_mg": 0}, "light": 0 if s.opts.zero == "light" else sun,
			"wet": wet, "shade": 0, "litter": 0})
	if s.opts.get("grove",false):
		for c in s.cells:
			if s.opts.get("succession",false):
				c.wood_pool=0
				c.humus=0
			c.layers = [F.stock(),F.stock()]
			for lower in c.layers:
				lower.water_mg = c.stocks.water_mg
				lower.nutrient_mg = c.stocks.nutrient_mg/2
		if mode=="ancestor":
			found(s,(side/2-1)*(side+1),0,Grove.genes(4))
		else:
			for i in side*side/2:
				var cell := (i*19+i/8*3)%64 if side==8 else (i*73+13)%(side*side)
				found(s,cell,i%4,Grove.genes(i%8 if side==8 else (i+i/8)%8))
	elif mode == "ancestor":
		found(s, 27, 0)
	elif mode == "community":
		for i in START.size():
			found(s, START[i], (i + i / 4) % 4)
	s.initial = totals(s)
	return s

func found(s: Dictionary, cell: int, line: int, genome := {}) -> void:
	var g := Arch.founder(line) if genome.is_empty() else genome
	germinate(s, {"line": line, "g": g, "origin": cell, "cell": cell, "parent": -1,
		"key": "start.%d" % cell, "sent": 0})
	s.initial = totals(s)

static func germinate(s: Dictionary, seed: Dictionary) -> void:
	var id: int = s.history.size()
	var generation: int = 0 if seed.parent == -1 else s.history[seed.parent].generation + 1
	var row := {"parent": seed.parent, "key": seed.key, "line": seed.line, "generation": generation,
		"origin": seed.origin, "cell": seed.cell, "sent": seed.sent, "born": s.tick, "g": seed.g}
	s.history.append(row)
	s.plants.append({"id": id, "line": row.line, "cell": row.cell, "g": row.g,
		"age": 0, "stage": 0, "mass": 0, "energy": SEED_E, "food": SEED_M, "water": 0,
		"stress": 0, "seeds": 0, "budget": {}, "reason": "проросток"})
	if s.opts.get("spatial",false):
		s.plants[-1].site=Neighborhood.point(s,row)
	s.events.append(["birth", id, row.parent, row.cell])

static func totals(s: Dictionary) -> Array:
	var water := 0
	var matter: int = SEED_M * s.bank.size()
	var energy: int = SEED_E * s.bank.size()
	for c in s.cells:
		for lower in c.get("layers",[]):
			water += lower.water_mg
			matter += lower.nutrient_mg
		water += c.stocks.water_mg
		matter += c.get("humus",0)+c.get("wood_pool",0)
		matter += c.stocks.organic_mg + c.stocks.nutrient_mg
	for p in s.plants:
		water += p.water
		matter += p.food + p.mass
		energy += p.energy
	var f: Dictionary = s.flows
	return [water + f.evap + f.transpired + f.runoff - f.rain, matter, energy + f.spent - f.sun]

static func decay(s: Dictionary, cell: int, mass: int, water: int, energy: int) -> void:
	var c: Dictionary = s.cells[cell]
	c.stocks.organic_mg += mass
	c.stocks.water_mg += water
	c.litter = 5
	s.flows.spent += energy

static func climate(s: Dictionary) -> void:
	var season: int = s.tick % 24
	var pulse := (5 if season < 9 else (2 if season < 17 else 1))
	for i in s.cells.size():
		var c: Dictionary = s.cells[i]
		var stock: Dictionary = c.stocks
		var rain: int = 0 if s.opts.dry or s.opts.zero == "water" else (3 + c.wet * 3) * pulse / 2
		var evap := mini(stock.water_mg, 2 + c.light / 250)
		if c.has("layers"):
			rain *= 2
			evap = evap*(1000-c.shade/2)/1000
		stock.water_mg += rain - evap
		if c.has("layers"):
			Grove.infiltrate(c)
		var runoff := maxi(0, stock.water_mg - 128)
		stock.water_mg -= runoff
		s.flows.rain += rain
		s.flows.evap += evap
		s.flows.runoff += runoff
		if c.has("humus"):
			s.flows.recycled+=Succession.soil(c,s.opts.mineral)
		var rate := mini(stock.organic_mg, 2 + stock.organic_mg / 6)
		if s.opts.mineral and stock.water_mg > 5:
			stock.organic_mg -= rate
			stock.nutrient_mg += rate
			s.flows.recycled += rate
		c.litter = maxi(0, c.litter - 1)
		if c.has("layers"):
			c.last_shade = c.shade
		c.shade = 0

static func settle(s: Dictionary) -> Neighborhood:
	var spatial: bool = s.opts.get("spatial",false)
	var sites := Neighborhood.new(s.opts.get("side",8))
	if s.opts.get("succession",false):
		var batch := Succession.recruit(s,sites)
		for seed in batch.expired:
			decay(s,seed.cell,SEED_M,0,SEED_E)
			s.flows.lost+=1
		for seed in batch.ready:
			germinate(s,seed)
		s.bank=batch.kept
		return sites
	var grove: bool = s.opts.get("grove",false)
	var occupied := {}
	if grove:
		var density := Grove.pressure(s.plants,s.opts.get("side",8))
		var ranked := []
		for seed in s.bank:
			var site: Dictionary = s.cells[seed.cell]
			var g: Dictionary = seed.g
			var exposure: int = site.light*(1000-site.get("last_shade",0))/1000
			var moisture: int = site.wet*110+site.stocks.water_mg*2
			var optimum: int = clampi((g.pitch-20)*17,60,940)
			var penalty := absi(moisture-optimum)+absi(exposure-(950-g.width*7))/2
			var rank := penalty + density[g.habit*s.cells.size()+seed.cell]*90 + roll(s,seed.parent,seed.key)%180
			ranked.append([rank,seed.key,seed])
		# Unique seed keys break ties before the payload. Native lexicographic
		# sorting avoids invoking a script comparator for every comparison.
		ranked.sort()
		s.bank=[]
		for entry in ranked:
			s.bank.append(entry[2])
	for p in s.plants:
		if spatial:
			sites.place(p.cell,Grove.layer(p.g),p.site)
		else:
			occupied[p.cell+s.cells.size()*Grove.layer(p.g) if grove else p.cell] = true
	var kept := []
	for seed in s.bank:
		var c: Dictionary = s.cells[seed.cell]
		var slot: int = seed.cell+s.cells.size()*Grove.layer(seed.g) if grove else seed.cell
		if s.tick - seed.sent > LIFETIME:
			decay(s, seed.cell, SEED_M, 0, SEED_E)
			s.flows.lost += 1
		elif s.tick >= seed.wake and not occupied.has(slot) and c.stocks.water_mg >= 20 \
				and c.stocks.nutrient_mg > 0 and c.light > 0:
			if spatial:
				if not sites.place(seed.cell,Grove.layer(seed.g),Neighborhood.point(s,seed)):
					kept.append(seed)
					continue
			else:
				occupied[slot] = true
			germinate(s, seed)
		else:
			kept.append(seed)
	s.bank = kept
	return sites

static func seed_for(s: Dictionary, p: Dictionary, slot: int) -> Dictionary:
	var key := "%d.%d.%d" % [p.id, s.tick, slot]
	var draw := roll(s, p.id, key)
	var side: int = s.opts.get("side",8)
	var x: int = p.cell % side
	var z: int = p.cell / side
	var dest: int = p.cell
	if s.opts.disperse and not (s.opts.get("spatial",false) and draw%3==0):
		var dx := x + (draw % 5) - 2
		var dz := z + ((draw / 5) % 5) - 2
		if dx >= 0 and dx < side and dz >= 0 and dz < side and (not s.opts.barrier or dx / (side/2) == x / (side/2)):
			dest = dz * side + dx
	return {"key": key, "parent": p.id, "origin": p.cell, "cell": dest,
		"line": p.line, "g": Grove.mutate(p.g,roll(s,p.id,key+".g"),s.mutation) if p.g.version==2 else Arch.inherit_genes(p.g, roll(s, p.id, key + ".g"), s.mutation),
		"sent": s.tick, "wake": s.tick + 1 + (draw / 25) % 6}

static func orientation(p: Dictionary) -> float:
	return fmod(float(p.id) * 2.39996323, TAU)

## Fixed solar direction. Higher canopies contribute first, including adjacent cells.
func canopy(s: Dictionary) -> Dictionary:
	var side: int = s.opts.get("side",8)
	var records := []
	var samples := {}
	for p in s.plants:
		var m := form(p)
		records.append([-m.height, p.id, p, m])
	records.sort()
	for row in records:
		var p: Dictionary = row[2]
		var m: Dictionary = row[3]
		var cell: Dictionary = s.cells[p.cell]
		var grove: bool = p.g.version==2
		var size := 4000 if grove else 1000
		var projected: Dictionary = p.get("projection",{}) if p.get("projected_stage",-1)==p.stage and p.get("projected_revision",-1)==p.get("crown",{}).get("revision",0) else {}
		var offset := Vector2i(2000,2000)
		if p.has("site"):
			offset=p.site%4000
		var light := 0
		var area := 0
		var sine := sin(orientation(p))
		var cosine := cos(orientation(p))
		for leaf in m.shadows if projected.is_empty() else []:
			var x := int(p.cell % side) + floori(((offset.x if grove else 500) + cosine*leaf[0] + sine*leaf[1] - 0.43*leaf[3]) / float(size))
			var z := int(p.cell / side) + floori(((offset.y if grove else 500) + cosine*leaf[1] - sine*leaf[0] + 0.23*leaf[3]) / float(size))
			var i: int = z * side + x if x >= 0 and x < side and z >= 0 and z < side else p.cell
			projected[i] = projected.get(i, 0) + leaf[2]
		if p.has("site"):
			p.projection=projected
			p.projected_stage=p.stage
			p.projected_revision=p.get("crown",{}).get("revision",0)
		for i in projected:
			var c: Dictionary = s.cells[i]
			light += c.light*(1000-c.shade)*projected[i]
			area += projected[i]
			c.shade = mini(940, c.shade + projected[i] / (17000 if grove else 640))
		var received: int = light / (1000 * area) if area else cell.light * (1000 - cell.shade) / 1000
		if s.opts.get("succession",false):
			received=Succession.light(p.g.habit,received)
		var demand: int = 0 if p.stage == 5 else form_at(p, p.stage + 1).cost - m.cost
		if grove and p.stage>0 and p.age < p.stage*p.g.ripe/5:
			demand = 0
		samples[p.id] = {"light": received, "area": mini(430000,m.area) if grove else m.area, "reach": m.reach,
			"depth": m.depth, "aerated": 1250 - 105 * cell.wet, "aridity": maxi(0, 4 - cell.wet), "demand": demand, "height": m.height, "modules": m.body.size()}
	return samples

func form_at(p: Dictionary, stage: int) -> Dictionary:
	return cache[p.g][stage]

static func prepare(p: Dictionary, sample: Dictionary, side := 8) -> Array:
	var position := [p.cell % side * 1000 + 500, 0, p.cell / side * 1000 + 500]
	var id := "p%06d" % p.id
	var basal: bool = p.stage == 0
	if p.g.version==2:
		var layer := Grove.layer(p.g) if p.stage>0 else 0
		position[2] += layer*side*1000
		var amount := maxi(0,sample.demand+(32 if p.stage>=4 else 0)-p.food)
		var requests := [Ports.demand(id+".w",id,"water_mg",mini(sample.get("uptake",10),maxi(1,10-p.water)),position,0)]
		if amount>0:
			requests.append(Ports.demand(id+".n",id,"nutrient_mg",mini(amount,sample.get("uptake",10)*18/10),position,0))
		return requests
	if basal and p.age >= 3:
		return []
	# Uptake falls where deep roots extend below the aerated soil horizon.
	var effective := mini(sample.depth, sample.aerated)
	var rate := 6 if basal else maxi(2, 12 + effective / 54 - maxi(0, sample.depth - effective) / 15)
	var need := maxi(0, sample.demand + (SEED_M * 2 + 2 if p.stage >= 4 else 0) - p.food)
	var water := mini(rate, maxi(0, 11 + sample.area / 38000 + sample.height / 720 - p.water))
	var out := []
	if water > 0:
		out.append(Ports.demand(id + ".w", id, "water_mg", water, position, sample.reach))
	if need > 0:
		out.append(Ports.demand(id + ".n", id, "nutrient_mg", mini(rate, need), position, sample.reach))
	return out

static func advance(p: Dictionary, sample: Dictionary, grants: Dictionary, s: Dictionary) -> Dictionary:
	var id := "p%06d" % p.id
	var water: int = grants.get(id + ".w", 0)
	var food: int = grants.get(id + ".n", 0)
	p.water += water
	p.food += food
	p.age += 1
	var transpiration: int = 3 + sample.area / 52500 + sample.height / 720 + sample.aridity * p.g.width * mini(sample.area,250000) / 7250000
	if p.g.version==2:
		transpiration = 1+sample.area/145000+Grove.layer(p.g)
	var use := mini(p.water, transpiration)
	p.water -= use
	var sun := 0
	if sample.area > 0 and use > 0:
		sun = mini(66, (19 + sample.area / 11000) * sample.light / 700) * use / transpiration
	p.energy += sun
	var maintenance := mini(p.energy, 2 + p.mass / 23 + sample.height / 350)
	if p.g.version==2:
		maintenance = mini(p.energy,1+p.mass/18+sample.height/1800)
	p.energy -= maintenance
	var growth := 0
	var paid := 0
	var shed := 0
	var seeds := []
	var needs_water: bool = use < transpiration
	var starved: bool = use * 2 < transpiration or p.energy == 0 or (p.stage == 0 and p.age >= 3)
	p.stress = p.stress + 1 if starved else maxi(0, p.stress - 1)
	p.reason = "созревание" if p.stage == 5 else "рост"
	if needs_water:
		p.reason = "нехватка воды"
	elif p.energy < sample.demand:
		p.reason = "нехватка света"
	elif p.food < sample.demand:
		p.reason = "нехватка питания"
	elif sample.demand > 0 and (p.stage > 0 or p.age <= 3):
		growth = sample.demand
		p.mass += growth
		p.food -= growth
		p.energy -= growth
		p.stage += 1
	if p.stage == 5 and p.age >= p.g.ripe and not needs_water:
		p.reason = "накопление семян"
		if (p.age - p.g.ripe) % (2 + p.g.span / 12) == 0:
			# A grass colony allocates a smaller seed budget than
			# a woody individual. Unused reserves remain in the plant.
			var yield_count := 1 if p.has("site") and p.g.habit>=4 else 2
			for j in yield_count:
				if p.food < SEED_M or p.energy < SEED_E + 3:
					p.reason = "нехватка питания" if p.food < SEED_M else "нехватка света"
					break
				seeds.append(seed_for(s, p, j))
				p.seeds += 1
				p.food -= SEED_M
				p.energy -= SEED_E
				paid += SEED_E
				p.reason = "расселение"
		# Renew senescent leaf tissue only if the replacement is funded.
		if p.food > 0 and p.energy > 1:
			shed = 1
			p.food -= 1
			p.energy -= 1
	var heat := maxi(0, p.energy - 96)
	p.energy -= heat
	p.budget = {"sun": sun, "water": water, "food": food, "use": use, "light": sample.light,
		"maintenance": maintenance, "growth": growth, "demand": sample.demand, "reproduction": paid,
		"heat": heat, "shed": shed, "basal": sample.area == 0}
	var death := ""
	if p.age >= p.g.span:
		death = "age"
	elif p.stress >= ([6,9,13][Grove.layer(p.g)] if p.g.version==2 else 4):
		death = "stress"
	if s.opts.get("morph",false) and death=="":
		Crown.advance(p,s,orientation(p))
	return {"plant": p, "seeds": seeds, "death": death}

static func work(index: int, units: Array, results: Array, samples: Dictionary, grants: Dictionary, s: Dictionary, phase: String) -> void:
	var out := []
	for p in units[index]:
		if phase == "prepare":
			out.append_array(prepare(p, samples[p.id], s.opts.get("side",8)))
		else:
			out.append(advance(p, samples[p.id], grants, s))
	results[index] = out

## R2F scheduling policy on the flat LAB record format. Fixed-size output slots,
## one global A4 boundary. No worker can publish or change the source snapshot.
static func dispatch(units: Array, samples: Dictionary, grants: Dictionary, s: Dictionary, phase: String, parallel: bool) -> Array:
	var results := []
	results.resize(units.size())
	if parallel and units.size() > 1:
		var task := WorkerThreadPool.add_group_task(work.bind(units, results, samples, grants, s, phase),
			units.size(), mini(4, units.size()))
		WorkerThreadPool.wait_for_group_task_completion(task)
	else:
		for i in units.size():
			work(i, units, results, samples, grants, s, phase)
	var out := []
	for batch in results:
		if not batch is Array:
			return [null]
		out.append_array(batch)
	return out

static func retire(s: Dictionary, p: Dictionary, cause: String) -> void:
	var woody: int = p.mass*3/4 if s.opts.get("succession",false) and p.g.habit<4 else 0
	if woody:
		s.cells[p.cell].wood_pool+=woody
	decay(s, p.cell, p.mass + p.food-woody, p.water, p.energy)
	s.flows.death += 1
	s.events.append([cause, p.id, p.line, p.cell])

func fail(reason: String) -> Dictionary:
	error = reason
	return {}

func step(source: Dictionary, parallel := true, action := "") -> Dictionary:
	var start := Time.get_ticks_usec()
	error = ""
	var side: int = source.opts.get("side",8)
	if source.schema != SCHEMA or source.plants.size() > ((6 if source.opts.get("spatial",false) else 3)*side*side if source.opts.get("grove",false) else 64) or source.bank.size() > MAX_BANK*(side/8)*(side/8):
		return fail("PATCH_LIMIT_OR_SCHEMA")
	if cache.size() > side*side*4:
		cache.clear()
	if source.history.size() > MAX_HISTORY:
		return fail("HISTORY_FULL")
	var s := source.duplicate()
	s.plants=source.plants.map(func(p):return p.duplicate())
	for key in ["cells", "flows", "opts"]:
		s[key] = source[key].duplicate(true)
	s.history = source.history.duplicate()
	s.events = []
	s.tick += 1
	s.plants.sort_custom(func(a,b): return a.id < b.id)
	if action == "clear":
		for p in s.plants.duplicate():
			if p.stage >= 4 and p.cell % side < side/2:
				if p.g.version==2:
					if Grove.layer(p.g)==0:
						continue
					if Grove.layer(p.g)==1:
						var stump: int = form(p).cost
						var retained: int = form_at(p,1).cost
						decay(s,p.cell,stump-retained,0,0)
						p.mass = retained
						p.stage = 1
						if p.has("crown"):
							Crown.trim(p)
						continue
				retire(s, p, "cut")
				s.plants.erase(p)
	elif action=="top":
		for p in s.plants:
			if p.has("crown") and p.stage>=4:
				Crown.trim(p)
	elif action == "dry" or action == "rain":
		s.opts.dry = action == "dry"
	climate(s)
	if s.opts.get("grove",false):
		Grove.exchange(s)
	var mark0 := Time.get_ticks_usec()
	var sites := settle(s)
	if s.history.size() > MAX_HISTORY:
		return fail("HISTORY_FULL")
	var mark1 := Time.get_ticks_usec()
	var samples := canopy(s)
	var entries := []
	var owners := {}
	var modules := 0
	for p in s.plants:
		var name := "p%06d" % p.id
		owners[name] = p
		entries.append({"state": {"individual_id": name}})
		if s.opts.get("spatial",false):
			samples[p.id].uptake=sites.uptake(p)
		modules += samples[p.id].modules
	# A13 plans stay bounded. All groups share one allocation below.
	var mark2 := Time.get_ticks_usec()
	var groups := []
	for offset in range(0,entries.size(),256):
		var plan := Worksets.create(entries.slice(offset,offset+256),16)
		if plan.is_empty():
			return fail("WORKSETS")
		groups.append_array(plan.worksets)
	var units := []
	for unit in groups:
		var members := []
		for key in unit.member_ids:
			members.append(owners[key])
		units.append(members)
	var mark3 := Time.get_ticks_usec()
	var demands := dispatch(units, samples, {}, s, "prepare", parallel)
	if not demands.is_empty() and demands[0] == null:
		return fail("PREPARE_RESULT")
	var mark4 := Time.get_ticks_usec()
	var grants := {}
	if not demands.is_empty():
		var field := {"width": side, "depth": side, "origin_mm": [0,0,0], "cell_size_mm": 1000,
			"cells": s.cells, "revision": 0, "operation_count": 0, "ledger": {"outputs": F.stock()}}
		if s.opts.get("grove",false):
			field.depth = side*3
			field.cells = s.cells.duplicate()
			for level in 2:
				for cell in s.cells:
					field.cells.append({"stocks":cell.layers[level]})
		if s.opts.get("succession",false):
			grants=Succession.allocate(field,demands)
		else:
			var result := Field._allocate_owned_batch(field, demands)
			if not result.success:
				return fail(result.error)
			for grant in result.grants:
				grants[grant.request_id] = grant.granted
	var mark5 := Time.get_ticks_usec()
	var changes := dispatch(units, samples, grants, s, "advance", parallel)
	var mark6 := Time.get_ticks_usec()
	if changes.size() != s.plants.size() or (not changes.is_empty() and changes[0] == null):
		return fail("WORKER_RESULT")
	s.plants = []
	for change in changes:
		var p: Dictionary = change.plant
		var b: Dictionary = p.budget
		s.flows.transpired += b.use
		s.flows.sun += b.sun
		s.flows.spent += b.maintenance + b.growth + b.heat + b.shed
		s.flows.shed += b.shed
		s.flows["basal" if b.basal else "roots"] += b.water + b.food
		s.cells[p.cell].stocks.organic_mg += b.shed
		s.bank.append_array(change.seeds)
		s.flows.launched += change.seeds.size()
		if change.death != "":
			retire(s, p, change.death)
		else:
			s.plants.append(p)
	if s.bank.size() > MAX_BANK*(side/8)*(side/8):
		return fail("BANK_FULL")
	if totals(s) != s.initial:
		return fail("RESOURCE_BALANCE")
	perf = {"settle":mark1-mark0,"light_roots":mark2-mark1,"plan":mark3-mark2,"requests":mark4-mark3,
		"field":mark5-mark4,"growth":mark6-mark5,"us": Time.get_ticks_usec() - start, "demands": demands.size(), "modules": modules,
		"worksets": units.size(), "allocations": int(not demands.is_empty())}
	return s
