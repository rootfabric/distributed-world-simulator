extends RefCounted
const Grove = preload("grove.gd")
# Distances in millimetres. Cell quotas bound the allocator and snapshot size.
const SPACING := [1320,2210,3020]
const QUOTA := [2,2,2]
var bins := {}
var side: int

func _init(width: int):
	side=width

static func point(s: Dictionary,row: Dictionary) -> Vector2i:
	var width: int = s.opts.get("side",8)
	var key := hash([s.seed,row.key])
	if row.parent<0:
		return Vector2i(row.cell%width,row.cell/width)*4000+Vector2i(1820+key%360,1820+(key/360)%360)
	return Vector2i(row.cell%width,row.cell/width)*4000+Vector2i(170+key%3660,170+(key/3660)%3660)

func place(cell: int,tier: int,pos: Vector2i) -> bool:
	var slot := cell*3+tier
	if bins.has(slot) and bins[slot].size()>=QUOTA[tier]:
		return false
	var radius: int = SPACING[tier]
	for z in range(maxi(0,(pos.y-radius)/4000),mini(side,(pos.y+radius)/4000+1)):
		for x in range(maxi(0,(pos.x-radius)/4000),mini(side,(pos.x+radius)/4000+1)):
			var key := (z*side+x)*3+tier
			if bins.has(key):
				for other in bins[key]:
					if pos.distance_squared_to(other)<radius*radius:
						return false
	if not bins.has(slot):
		bins[slot]=[]
	bins[slot].append(pos)
	return true

# Overlapping roots compete at the same depth. Reduce absorption capacity
# before the common field allocation, leaving unused stock in the soil.
func uptake(p: Dictionary) -> int:
	var tier := Grove.layer(p.g)
	var reach: int = SPACING[tier]*2
	var pos: Vector2i = p.site
	var pressure := 0
	for z in range(maxi(0,(pos.y-reach)/4000),mini(side,(pos.y+reach)/4000+1)):
		for x in range(maxi(0,(pos.x-reach)/4000),mini(side,(pos.x+reach)/4000+1)):
			var key := (z*side+x)*3+tier
			if bins.has(key):
				for other in bins[key]:
					if pos!=other:
						pressure+=maxi(0,100-int(pos.distance_squared_to(other)*100.0/(reach*reach)))
	return maxi(3+tier,10-pressure/50)

# Established plants may grow into one another. Only incoming seedlings
# are excluded by the current footprint of older neighbours.
var footprints := {}

func full(cell: int,tier: int) -> bool:
	var key := cell*3+tier
	return bins.has(key) and bins[key].size()>=QUOTA[tier]

func insert(cell: int,tier: int,pos: Vector2i,radius: int):
	var key := cell*3+tier
	if not bins.has(key):
		bins[key]=[]
	bins[key].append(pos)
	footprints[Vector3i(pos.x,tier,pos.y)]=radius

func register(p: Dictionary):
	var tier := Grove.layer(p.g)
	var radius: int = SPACING[tier]*(55+8*p.stage)/100
	if p.has("crown"):
		radius=clampi(radius+int(p.crown.get("reach",0))/5,800,3950)
	insert(p.cell,tier,p.site,radius)

func admit(cell: int,tier: int,pos: Vector2i) -> bool:
	if full(cell,tier):
		return false
	for z in range(maxi(0,cell/side-1),mini(side,cell/side+2)):
		for x in range(maxi(0,cell%side-1),mini(side,cell%side+2)):
			var key := (z*side+x)*3+tier
			if bins.has(key):
				for v in bins[key]:
					var r: int = footprints[Vector3i(v.x,tier,v.y)]
					if pos.distance_squared_to(v)<r*r:
						return false
	insert(cell,tier,pos,SPACING[tier]*55/100)
	return true
