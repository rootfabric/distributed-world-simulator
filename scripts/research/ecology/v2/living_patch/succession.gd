extends RefCounted
const Grove = preload("grove.gd")
const Sites = preload("neighborhood.gd")
# Habit order follows Grove.NAMES. Units: model ticks and permille.
const LIFE := [36,60,32,28,15,21,24,28]
const SUN := [840,460,470,775,870,650,410,900]
const WET := [420,730,680,380,560,790,620,220]
const CROWDED := [6,6,11,11,14,14,14,14]

static func light(h: int,power: int) -> int:
	# Shade-tolerant leaves reach saturation sooner, with lower peak yield.
	var saturation: int = SUN[h]+240
	return mini(520+SUN[h]/3,power*980/saturation)

static func soil(c: Dictionary,enabled: bool) -> int:
	if not enabled:
		return 0
	var stocks: Dictionary = c.stocks
	if stocks.water_mg>5:
		var broken := mini(c.wood_pool,(c.wood_pool+31)/32)
		c.wood_pool-=broken
		c.humus+=broken
		var released := mini(c.humus,(c.humus+15)/16)
		c.humus-=released
		stocks.nutrient_mg+=released
		return released
	return 0

static func recruit(s: Dictionary,sites: Sites) -> Dictionary:
	var density := Grove.pressure(s.plants,sites.side)
	var candidates := []
	var sleeping := []
	var expired := []
	var n: int = s.cells.size()
	for p in s.plants:
		sites.register(p)
	for seed in s.bank:
		var h: int = seed.g.habit
		var age: int = s.tick-seed.sent
		if age>LIFE[h]:
			expired.append(seed)
			continue
		var cell: Dictionary = s.cells[seed.cell]
		var tier := Grove.layer(seed.g)
		# A dormant seed gets another opportunity after seasonal shifts.
		if s.tick<seed.wake or (s.tick-seed.wake)%4 or sites.full(seed.cell,tier) or cell.stocks.water_mg<20 or cell.stocks.nutrient_mg==0 or cell.light==0:
			sleeping.append(seed)
			continue
		var kin := density[h*n+seed.cell]
		var sun: int = cell.light*(1000-cell.last_shade)/1000
		var moisture: int = cell.wet*110+cell.stocks.water_mg*2
		var mismatch := absi(sun-SUN[h])+absi(moisture-WET[h])
		var draw := hash([seed.key,s.tick,s.seed])%1000
		# Local density dependence affects establishment even if no other
		# seed competes on this tick. No access to global species counts.
		if draw<clampi(kin*780/CROWDED[h]+mismatch/4-180,0,985):
			sleeping.append(seed)
			continue
		candidates.append([mismatch+kin*100+draw/5,seed.key,seed,tier])
	candidates.sort()
	var ready := []
	for entry in candidates:
		var seed: Dictionary = entry[2]
		if sites.admit(seed.cell,entry[3],Sites.point(s,seed)):
			ready.append(seed)
		else:
			sleeping.append(seed)
	var ordered := []
	for seed in sleeping:
		ordered.append([seed.key,seed])
	ordered.sort()
	sleeping=[]
	for entry in ordered:
		sleeping.append(entry[1])
	return {"kept":sleeping,"expired":expired,"ready":ready}

# Private specialization for grove requests with zero extent. The detached
# field uses one bucket per layer, cell and resource. Stable request IDs
# break ties when allocating indivisible remainder units.
static func allocate(field: Dictionary,demands: Array) -> Dictionary:
	var buckets := {}
	var result := {}
	for d in demands:
		var pos: Array = d.position_mm
		var index: int = pos[0]/1000+field.width*(pos[2]/1000)
		var key: int = 2*index+int(d.resource=="water_mg")
		if not buckets.has(key):
			buckets[key]=[]
		buckets[key].append([d.request_id,d.amount])
	for key in buckets:
		var claims: Array = buckets[key]
		var stock: Dictionary = field.cells[key/2].stocks
		var resource := "water_mg" if key%2 else "nutrient_mg"
		var available: int = stock[resource]
		var total := 0
		for c in claims:
			total+=c[1]
		if total<=available:
			for c in claims:
				result[c[0]]=c[1]
			stock[resource]-=total
			continue
		claims.sort()
		var left := available
		for c in claims:
			var amount: int = available*c[1]/total
			result[c[0]]=amount
			left-=amount
		for c in claims:
			if left==0:
				break
			if result[c[0]]<c[1]:
				result[c[0]]+=1
				left-=1
		stock[resource]=0
	return result
