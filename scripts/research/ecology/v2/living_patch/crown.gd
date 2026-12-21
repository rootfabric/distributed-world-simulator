extends RefCounted
const M = preload("meristem.gd")
const Grove = preload("grove.gd")

# The grove owns biomass and water. The graph subdivides paid tissue into
# relative pipe weights, never a second withdrawal from the soil.
static func start(p: Dictionary,seed_value: int) -> Dictionary:
	var kind: int = [0,1,4,5][p.g.habit]
	if kind==1 and seed_value%3:
		kind=2 if seed_value%3==1 else 3
	var c := M.plant(kind,seed_value)
	var base := Grove.genes(p.g.habit)
	c.gene[6]*=float(p.g.rise)/base.rise
	c.gene[2]+=p.g.fork-base.fork
	c.gene[5]=clampi(c.gene[5]+p.g.buds-base.buds,1,5)
	c.clock=0
	c.revision=0
	return c

static func measure(c: Dictionary) -> void:
	c.revision+=1
	c.height=0
	c.reach=0
	c.shadows=[]
	for w in c.wood:
		if w.state=="gone":
			continue
		c.reach=maxi(c.reach,roundi(Vector2(w.end.x,w.end.z).length()*1000))
		c.height=maxi(c.height,roundi(w.end.y*1000))
		if w.leaf:
			c.shadows.append([roundi(w.end.x*1000),roundi(w.end.z*1000),0,roundi(w.end.y*1000)])
	var area := 0
	if not c.shadows.is_empty():
		area=mini(13500000 if c.kind<4 else 1700000,c.shadows.size()*(310000 if c.kind<4 else 42000))
		for leaf in c.shadows:
			leaf[2]=area/c.shadows.size()
	c.area=area

# Bud descriptors are immutable in grove growth. Copy only the queue and
# mutable segments, never the derived shadow list or immutable genotype.
static func writable(source: Dictionary) -> Dictionary:
	var c := source.duplicate()
	c.buds=source.buds.duplicate()
	c.layers=source.layers.duplicate()
	c.wood=source.wood.map(func(w):return w.duplicate())
	return c

static func trim(p: Dictionary) -> void:
	var c: Dictionary = writable(p.crown)
	M.cut({"plants":[c],"tick":c.clock})
	measure(c)
	p.crown=c

static func advance(p: Dictionary,s: Dictionary,angle: float) -> void:
	if p.stage==0 or p.g.habit>=4:
		return
	var fresh := not p.has("crown")
	var interval := 2 if p.g.habit<2 else 1
	var mature := 6
	if s.opts.get("succession",false):
		mature=12 if p.stress==0 and not s.opts.dry else 4
		if p.g.habit>=2:
			interval=2
	if not fresh and p.budget.growth==0 and p.age%(interval if p.stage<5 else mature)!=0:
		return
	var c: Dictionary = start(p,hash([s.seed,p.id])) if fresh else writable(p.crown)
	c.clock+=1
	var grid := {}
	for w in c.wood:
		if w.leaf:
			grid[M.voxel(w.end)]=true
	var side: int = s.opts.get("side",8)
	var gradient := Vector3.ZERO
	for v in [Vector2i.LEFT,Vector2i.RIGHT,Vector2i.UP,Vector2i.DOWN]:
		var x: int = p.cell%side+v.x
		var z: int = p.cell/side+v.y
		if x>=0 and z>=0 and x<side and z<side:
			var cell: Dictionary = s.cells[z*side+x]
			gradient+=Vector3(v.x,0,v.y)*(cell.light*(1000-cell.shade)/1000000.0-1.0)
	grid["gradient"]=gradient.rotated(Vector3.UP,-angle)
	grid["ambient"]=clampi(550+p.budget.light/2-120*p.stress,200,1000)
	M.season(c,c.clock,Vector3.ZERO,grid,0)
	var retired: int = c.wood.filter(func(w):return w.state=="gone").size()
	var limit := mini(M.LIMIT,retired+mini(p.mass*3,152 if c.kind<4 else 96))
	if p.budget.use>0 and p.stress==0 and c.wood.size()<limit:
		c.energy=p.energy
		M.layer(c,c.clock)
		p.budget.maintenance+=p.energy-c.energy
		p.energy=c.energy
		var grant := {"food":limit*100,"water":limit*100}
		c.energy=limit*100
		var queue: Array = c.buds
		if c.cuts>0:
			queue.sort_custom(func(a,b):return a.id>b.id)
		c.buds=[]
		var occupied := {}
		for w in c.wood:
			if w.state!="gone":
				occupied[Vector3i((w.end*12).round())]=true
		for b in queue:
			if c.wood.size()>=limit or b.wake>c.clock or (b.parent>=0 and c.wood[b.parent].loss>=2):
				c.buds.append(b)
				continue
			var proposal := M.propose(c,b,Vector3.ZERO,grid,0)
			if not proposal.is_empty() and proposal.light>=110:
				var key := Vector3i((proposal.end*12).round())
				if not occupied.has(key) and M.accept(c,b,proposal,c.clock,grant):
					occupied[key]=true
					continue
			c.buds.append(b)

	measure(c)
	p.crown=c
