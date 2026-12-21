extends RefCounted
## Individual persistent woody skeleton. Metres, integer dry matter and energy.
const Arch = preload("architecture.gd")
const Patch = preload("patch.gd")
const Record = preload("record.gd")
const VERSION := "eco.meristem.v2"
const LIMIT := 2048
const NAMES := ["Коническое дерево","Раскидистое дерево","Зонтичная крона","Плакучая крона","Многоствольный куст","Стелющийся куст"]
# Basal axes, clear bole, divergence, lateral vigour, gravity, whorl, internode, dominance.
const GENES := [
	[1,2,64,0.55,0.05,4,0.71,0.94],
	[1,4,48,0.83,0.13,2,0.57,0.76],
	[1,6,73,0.92,0.015,4,0.56,0.5],
	[1,4,54,0.78,-0.49,3,0.58,0.68],
	[8,1,41,0.76,0.14,1,0.26,0.55],
	[7,1,66,0.8,0.02,1,0.22,0.4]
]

static func plant(kind: int, seed_value: int) -> Dictionary:
	var g: Array = GENES[kind].duplicate()
	var p := {"kind":kind,"gene":g,"seed":seed_value,"wood":[],"buds":[],"next":0,
		"energy":80,"mass":0,"income":80,"spent":0,"water":0,"transport":0,"litter":0,"returned":0,"cuts":0,"pruned":0,"leader":-1,"layers":{}}
	for j in g[0]:
		var angle: float = j*2.39996
		var tilt: float = 0.0 if g[0]==1 else (78.0 if kind==5 else 8.0+j*7)
		bud(p,-1,Arch.axis(Vector3.UP,angle,tilt),0,0,1+j%3,1.0)
	return p

static func bud(p: Dictionary,parent: int,d: Vector3,order: int,age: int,wake: int,vigor: float) -> void:
	p.buds.append({"id":p.next,"parent":parent,"dir":d,"order":order,"rank":age,
		"wake":wake,"vigor":vigor,"status":"sleep","light":0})
	p.next += 1

static func garden(kinds: Array, seed_value := 19, stock := 50000000, distance_m := 0.0) -> Dictionary:
	var field := Patch.Field.create("grove",0,[0,0,0],1000,1,1,Patch.F.stock(stock),Patch.F.stock(100000000))
	var s := {"schema":VERSION,"tick":0,"field":field,"plants":[],"history":[],"spacing":distance_m,"stock":stock}
	for k in kinds:
		s.plants.append(plant(k,seed_value))
	return s

static func radius(segment: Dictionary) -> float:
	return sqrt(float(segment.load))*0.008

static func voxel(v: Vector3) -> Vector3i:
	return Vector3i((v*3.0).floor())

static func light(pos: Vector3, grid: Dictionary, screen: int) -> int:
	var power := 1000
	for h in [0.35,0.75,1.25,2.0,3.0]:
		if grid.has(voxel(pos+Vector3.UP*h)):
			power = power*78/100
	if grid.has("gradient"):
		var bias: Vector3 = grid.gradient
		power=power*clampi(grid.ambient+roundi(pos.dot(bias)*310),100,1000)/1000
	if screen:
		power = power*clampi(roundi(520+pos.x*screen*400),80,1000)/1000
	return power

static func random01(p: Dictionary,b: Dictionary,n: int) -> float:
	return float(hash([p.seed,b.id,n])%10000)/10000.0

static func origin(s: Dictionary,i: int) -> Vector3:
	return Vector3.RIGHT*s.spacing*i

static func propose(p: Dictionary,b: Dictionary,offset: Vector3,grid: Dictionary,screen: int) -> Dictionary:
	var start: Vector3 = Vector3.ZERO if b.parent<0 else p.wood[b.parent].end
	var g: Array = p.gene
	var length: float = g[6]*b.vigor*(0.78+0.43*random01(p,b,14))
	var aim: Vector3 = b.dir
	if b.order>0:
		aim.y += g[4] if b.order>=2 else maxf(0,g[4])
		if p.kind==2:
			aim.y = aim.y*0.52 + 0.06
	elif b.rank>0:
		aim.y += 0.14 if g[0]>1 else 0.55
	aim = aim.normalized()
	var best := {}
	var score := -INF
	for j in 7:
		var d := Arch.axis(aim,j*2.4+random01(p,b,9)*TAU,3+random01(p,b,j)*22)
		var end := (start+d*length).snapped(Vector3.ONE*0.001)
		if end.y<0.035:
			continue
		var world := end+offset
		var exposure := light(world,grid,screen)
		var value := exposure + 320*d.dot(aim) + 95*random01(p,b,j+30)
		if grid.has(voxel(world)) and voxel(world)!=voxel(start+offset):
			value -= 250
		if value>score:
			best = {"start":start,"end":end,"dir":d,"light":exposure}
			score = value
	return best

static func spawn(p: Dictionary,b: Dictionary,d: Vector3,id: int,t: int) -> void:
	var g: Array = p.gene
	var age: int = b.rank+1
	var order: int = b.order
	var continuation: bool = age < (19 if order==0 else maxi(2,10-order*2))
	if order==0 and p.kind in [1,3]:
		continuation = age<10
	if order==0 and g[0]>1:
		continuation = age<8
	if p.kind==2 and order==0:
		continuation = age<8
	if continuation:
		bud(p,id,d,order,age,t+1,b.vigor)
	if g[0]>1 and order>=1 and random01(p,b,121)<0.74:
		return
	if order>=4 or (order==0 and age<g[1]):
		return
	var count: int = g[5] if order==0 else (2 if random01(p,b,18)<0.32 else 1)
	for j in count:
		var phi := age*2.39996+j*TAU/count+random01(p,b,j+70)*0.46
		var side := Arch.axis(d,phi,g[2]*(0.72+random01(p,b,j+80)*0.48))
		var strength: float = b.vigor*(g[3] if order==0 else 0.76)
		var delay := 1+int(random01(p,b,j+50)*g[7]*3)
		bud(p,id,side,order+1,0,t+delay,strength)

# One added conducting unit runs through every ancestor to the root.
# Cost is proportional to the increment in cylindrical volume.
static func accept(p: Dictionary,b: Dictionary,c: Dictionary,t: int,grant: Dictionary) -> bool:
	var length := ceili(c.start.distance_to(c.end)*1000)
	var path := length
	if b.parent>=0:
		path += p.wood[b.parent].path
	var material := ceili(path/100.0)
	var transport := ceili(path/400.0)
	var cost := material+transport
	var water := ceili(material/3.0)
	if grant.food<material or grant.water<water or p.energy<cost or p.wood.size()>=LIMIT:
		return false
	grant.food -= material
	grant.water -= water
	p.energy -= cost
	p.spent += cost
	p.transport += transport
	p.mass += material
	p.water += water
	var parent: int = b.parent
	var own := material
	while parent>=0:
		var base: Dictionary = p.wood[parent]
		var below: int = 0 if base.parent<0 else p.wood[base.parent].path
		var increment := ceili(base.path/100.0)-ceili(below/100.0)
		base.tissue += increment
		own -= increment
		p.wood[parent].load += 1
		parent = p.wood[parent].parent
	var id: int = p.wood.size()
	p.wood.append({"parent":b.parent,"start":c.start,"end":c.end,"order":b.order,
		"tissue":own,"moisture":water,"state":"live","loss":0,"leaf":true,"dry_at":-1,"path":path,"load":1,"born":t,"light":c.light,"bud":b.id})
	spawn(p,b,c.dir,id,t)
	return true

# Paid pipe increments above a cut leave with the branch. The lower
# conducting wood remains in the trunk, even when the tip has gone.
static func drop(p: Dictionary,seg: Dictionary) -> void:
	if seg.state=="gone":
		return
	var amount: int = seg.tissue
	var water: int = seg.moisture
	p.mass -= amount
	p.litter += amount
	p.water -= water
	p.returned += water
	seg.state = "gone"
	seg.leaf = false

static func clean(p: Dictionary) -> void:
	p.buds = p.buds.filter(func(b): return b.parent<0 or p.wood[b.parent].state=="live")

static func season(p: Dictionary,t: int,offset: Vector3,grid: Dictionary,screen: int) -> int:
	var income := 0
	var margins := []
	var supported := []
	for seg in p.wood:
		margins.append(0)
		supported.append(false)
		if seg.state=="dry" and t-seg.dry_at>=3:
			drop(p,seg)
		if seg.state!="live":
			continue
		seg.light = light(seg.end+offset,grid,screen)
		var productive: bool = seg.load<=5 and (t-seg.born<=10 or grid.has("gradient"))
		seg.leaf = productive and seg.loss<2
		if seg.leaf:
			income += seg.light*40/1000
		margins[-1] = (seg.light-390 if productive else -35)
	# A supporting axis may be shaded itself while feeding productive tips.
	for i in range(p.wood.size()-1,-1,-1):
		var seg: Dictionary = p.wood[i]
		if seg.state!="live":
			continue
		seg.loss = maxi(0,seg.loss-1) if margins[i]>=0 else seg.loss+1
		if seg.loss>=2:
			seg.leaf = false
		if seg.parent>=0:
			margins[seg.parent]+=margins[i]
			supported[seg.parent]=true
		if seg.loss>=5 and not supported[i] and seg.order>0:
			seg.state="dry"
			seg.dry_at=t
			p.pruned+=1
	clean(p)
	return income

# Remove the upper leader, or alternate basal axes on shrubs.
static func cut(s: Dictionary,index := 0) -> int:
	var p: Dictionary = s.plants[index]
	var roots := []
	var shrub: bool = p.gene[0]>1
	var highest := 0.0
	for i in p.wood.size():
		var seg: Dictionary = p.wood[i]
		if seg.state!="live":
			continue
		highest = maxf(highest,seg.end.y)
		if seg.parent<0:
			roots.append(i)
	var severed := {}
	var count := 0
	for i in p.wood.size():
		var seg: Dictionary = p.wood[i]
		if seg.state=="gone":
			continue
		var remove: bool = (seg.parent<0 and roots.find(i)%2==0) if shrub else seg.end.y>highest*0.58
		if remove or severed.has(seg.parent):
			severed[i]=true
			drop(p,seg)
			count+=1
	if count==0:
		return 0
	p.cuts+=1
	clean(p)
	if shrub:
		for j in range(0,roots.size(),2):
			bud(p,-1,Arch.axis(Vector3.UP,j*2.4+p.cuts,30),0,0,s.tick+1,1.0)
	else:
		var winner := -1
		var best := -INF
		for i in p.wood.size():
			var seg: Dictionary = p.wood[i]
			if seg.state!="live":
				continue
			var score: float = seg.end.y+seg.light*0.0003+minf(0.8,seg.order*0.6)
			if score>best:
				best=score
				winner=i
		if winner>=0:
			var tip: Dictionary = p.wood[winner]
			tip.loss=0
			p.leader=p.next
			bud(p,winner,((tip.end-tip.start).normalized()+Vector3.UP*1.8).normalized(),0,0,s.tick+1,1.0)
	return count

# Low shoots can establish a root while remaining attached to the clone.
static func layer(p: Dictionary,t: int) -> void:
	if p.kind!=5:
		return
	for i in p.wood.size():
		var seg: Dictionary = p.wood[i]
		if seg.state!="live" or seg.end.y>0.12 or seg.end.length()<0.45:
			continue
		var paid: int = p.layers.get(i,0)
		if paid==0 and p.layers.keys().any(func(k): return p.wood[k].state=="live" and p.wood[k].end.distance_to(seg.end)<0.35):
			continue
		if paid>=3 or p.energy<4:
			continue
		p.energy-=4
		p.spent+=4
		p.layers[i]=paid+1
		if paid==2:
			bud(p,i,Vector3.UP,0,0,t+1,0.85)

static func step(s: Dictionary, screen := 0, reverse := false) -> bool:
	var grid := {}
	var occupied := {}
	var proposals := []
	var supplies := []
	var requests := []
	var t: int = s.tick+1
	for i in s.plants.size():
		var p: Dictionary = s.plants[i]
		for seg in p.wood:
			if seg.state=="gone":
				continue
			if seg.leaf:
				grid[voxel(seg.end+origin(s,i))] = true
			for cell in trace(seg,origin(s,i)):
				occupied[cell] = true
	for i in s.plants.size():
		var p: Dictionary = s.plants[i]
		var offset := origin(s,i)
		var income := season(p,t,offset,grid,screen)
		p.income += income
		p.energy += income
		var upkeep := mini(p.energy,p.wood.filter(func(w):return w.state=="live").size()+p.mass/140)
		p.energy -= upkeep
		p.spent += upkeep
		layer(p,t)
		var buds: Array = p.buds.duplicate()
		if reverse:
			buds.reverse()
		var need := 0
		for b in buds:
			if b.parent>=0 and not p.wood[b.parent].leaf and p.wood[b.parent].loss>=2:
				b.status = "dormant"
				continue
			if p.wood.size()>=LIMIT:
				b.status = "limit"
				continue
			if b.wake>t:
				continue
			var c := propose(p,b,offset,grid,screen)
			if c.is_empty():
				b.status = "blocked"
				continue
			b.light = c.light
			if c.light<110:
				b.status = "shade"
				continue
			var path: int = 0 if b.parent<0 else p.wood[b.parent].path
			need += ceili((path+ceili(c.start.distance_to(c.end)*1000))/100.0)
			var priority := int(c.light)+int(b.vigor*570)+int(random01(p,b,42)*90)
			proposals.append({"i":i,"b":b,"c":c,"priority":priority,"key":i*1000000+b.id})
		supplies.append({"food":0,"water":0})
		if need>0:
			for res in ["water_mg","nutrient_mg"]:
				requests.append(Patch.Ports.demand("p%d.%s"%[i,res],"p%d"%i,res,mini(need,900000),[500,0,500],0))
	if not requests.is_empty():
		var result := Patch.Field.allocate_demands(s.field,requests,"grove",0,s.field.revision)
		if not result.success:
			return false
		s.field = result.state
		for g in result.grants:
			supplies[int(g.organism_id.substr(1))]["water" if g.resource=="water_mg" else "food"] = g.granted
	proposals.sort_custom(func(a,b): return a.priority>b.priority if a.priority!=b.priority else a.key<b.key)
	for item in proposals:
		var p: Dictionary = s.plants[item.i]
		var b: Dictionary = item.b
		var c: Dictionary = item.c
		var cells := trace(c,origin(s,item.i))
		if cells.any(func(k): return occupied.has(k)):
			b.status = "blocked"
		elif accept(p,b,c,t,supplies[item.i]):
			for cell in cells:
				occupied[cell] = true
			b.status = "spent"
		else:
			b.status = "reserve"
	for i in s.plants.size():
		var p: Dictionary = s.plants[i]
		p.buds = p.buds.filter(func(b): return b.status!="spent")
		for res in ["water_mg","nutrient_mg"]:
			var left: int = supplies[i]["water" if res=="water_mg" else "food"]
			s.field.cells[0].stocks[res] += left
			s.field.ledger.outputs[res] -= left
	s.field = Patch.Field._seal_mutated_state(s.field)
	s.history.append(screen)
	s.tick = t
	return balanced(s)

# Coarse woody clearance, exempt the first 5 cm at the fork.
static func trace(c: Dictionary,offset: Vector3) -> Array:
	var cells := []
	var length: float = c.start.distance_to(c.end)
	var n := maxi(1,ceili((length-0.05)/0.025))
	for j in n:
		var point: Vector3 = c.end.lerp(c.start,j*0.025/length)
		cells.append(Vector3i(((point+offset)*20).floor()))
	return cells

static func balanced(s: Dictionary) -> bool:
	var food: int = s.field.cells[0].stocks.nutrient_mg
	var water: int = s.field.cells[0].stocks.water_mg
	for p in s.plants:
		if p.income!=p.energy+p.spent:
			return false
		food += p.mass+p.litter
		water += p.water+p.returned
	return food==s.stock and water==s.stock

# Local snapshot. Verify the pipe area, paid tissue and attachment chain.
static func valid_body(p: Dictionary) -> bool:
	for id in p.layers:
		if p.kind!=5 or id<0 or id>=p.wood.size() or p.layers[id] not in [1,2,3]:
			return false
	var fallen := 0
	var released := 0
	var moisture := 0
	var loads := []
	var material := 0
	var transport := 0
	for i in p.wood.size():
		var seg: Dictionary = p.wood[i]
		if seg.parent>=i or seg.parent< -1:
			return false
		var root: bool = seg.parent<0
		var anchor: Vector3 = Vector3.ZERO if root else p.wood[seg.parent].end
		var path: int = 0 if root else p.wood[seg.parent].path
		if seg.start!=anchor or seg.path!=path+ceili(anchor.distance_to(seg.end)*1000):
			return false
		if seg.state not in ["live","dry","gone"] or (seg.state!="live" and seg.leaf):
			return false
		if not root and seg.state!="gone" and p.wood[seg.parent].state=="gone":
			return false
		if seg.tissue!=(ceili(seg.path/100.0)-ceili(path/100.0))*seg.load or seg.moisture!=ceili(ceili(seg.path/100.0)/3.0):
			return false
		moisture+=seg.moisture
		if seg.state=="gone":
			fallen+=seg.tissue
			released+=seg.moisture
		loads.append(1)
		material += ceili(seg.path/100.0)
		transport += ceili(seg.path/400.0)
	for i in range(p.wood.size()-1,-1,-1):
		var seg: Dictionary = p.wood[i]
		if loads[i]!=seg.load:
			return false
		if seg.parent>=0:
			loads[seg.parent]+=loads[i]
	for b in p.buds:
		if b.parent>=p.wood.size() or b.parent< -1:
			return false
		if b.parent>=0 and p.wood[b.parent].state!="live":
			return false
	if fallen!=p.litter or released!=p.returned or moisture!=p.water+released:
		return false
	return material==p.mass+p.litter and transport==p.transport

static func restore(bytes: PackedByteArray) -> Dictionary:
	if bytes.size()<=32 or Record.checksum(bytes.slice(32))!=bytes.slice(0,32):
		return {}
	var s = bytes_to_var(bytes.slice(32))
	if not s is Dictionary or s.get("schema")!=VERSION or not Patch.F.validate_state(s.field).is_empty():
		return {}
	for p in s.plants:
		if not valid_body(p):
			return {}
	return s if balanced(s) else {}
