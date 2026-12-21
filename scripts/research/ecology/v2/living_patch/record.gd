extends RefCounted
## Local LAB binary envelope. The digest detects damaged files. Never deserialize objects.
const MAX_BYTES := 128 * 1024 * 1024
const Patch = preload("patch.gd")
const Arch = preload("architecture.gd")

static func checksum(bytes: PackedByteArray) -> PackedByteArray:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(bytes)
	return ctx.finish()

static func encode(s: Dictionary) -> PackedByteArray:
	var data := var_to_bytes(s)
	return checksum(data) + data

static func decode(bytes: PackedByteArray) -> Dictionary:
	if bytes.size() <= 32 or bytes.size() > MAX_BYTES:
		return {}
	var payload := bytes.slice(32)
	if checksum(payload) != bytes.slice(0,32):
		return {}
	var s: Variant = bytes_to_var(payload)
	if not s is Dictionary or s.get("schema") != Patch.SCHEMA:
		return {}
	return s if valid(s) else {}

static func bounded(row: Dictionary, key: String, limit: int) -> bool:
	return row.get(key) is int and row[key] >= 0 and row[key] < limit

static func valid_genes(s: Dictionary,g: Dictionary) -> bool:
	if not s.opts.get("grove",false):
		return Arch.valid(g)
	if not bounded(g,"habit",8):
		return false
	var base := Patch.Grove.genes(g.habit)
	if g.get("version")!=2 or g.size()!=base.size():
		return false
	for k in Arch.LIMITS:
		if k in ["ripe","span"]:
			if g.get(k)!=base[k]:
				return false
		elif not bounded(g,k,Arch.LIMITS[k][1]+1) or g[k]<Arch.LIMITS[k][0]:
			return false
	return g.habit>=4 or g.buds<4 or g.split==0

static func linked(s: Dictionary, row: Dictionary, index: int, bank: bool) -> bool:
	if not row.get("g") is Dictionary or not valid_genes(s,row.g) or not bounded(row,"cell",s.cells.size()) \
			or not bounded(row,"line",4) or not row.get("parent") is int or not row.get("key") is String:
		return false
	if row.parent == -1:
		return not bank and row.get("generation") == 0 and row.get("born") == 0 and row.get("sent") == 0 \
			and row.cell == row.get("origin") and row.key == "start.%d" % row.cell
	if not bounded(row, "parent", index) or not bounded(row, "sent", s.tick + 1):
		return false
	var parent: Dictionary = s.history[row.parent]
	var age: int = row.sent - parent.born + int(parent.parent >= 0)
	if age < parent.g.ripe or age > parent.g.span or (age - parent.g.ripe) % (2 + parent.g.span / 12) != 0 or row.key.get_slice(".", 2) not in ["0","1"]:
		return false
	var expected := Patch.seed_for({"seed": s.seed, "tick": row.sent, "mutation": s.mutation, "opts": s.opts},
		{"id": row.parent, "g": parent.g, "cell": parent.cell, "line": parent.line}, row.key.get_slice(".", 2).to_int())
	var lifetime: int = Patch.Succession.LIFE[row.g.habit] if s.opts.get("succession",false) else Patch.LIFETIME
	if bank:
		return row == expected and s.tick <= row.sent + lifetime
	if not bounded(row, "born", s.tick + 1) or row.born < expected.wake or row.born > row.sent + lifetime:
		return false
	expected.erase("wake")
	expected.born = row.born
	expected.generation = parent.generation + 1
	return row == expected

static func valid_budget(p: Dictionary) -> bool:
	if not p.get("budget") is Dictionary:
		return false
	if p.age == 0:
		return p.budget.is_empty()
	for k in ["sun","water","food","use","light","maintenance","growth","demand","reproduction","heat","shed"]:
		if not bounded(p.budget,k,1000000):
			return false
	return p.budget.get("basal") is bool and p.budget.growth <= p.budget.demand

static func valid(s: Dictionary) -> bool:
	if s.get("schema") != Patch.SCHEMA or s.get("mode") not in ["empty","community","ancestor"]:
		return false
	for k in ["cells", "history", "plants", "bank", "events", "initial"]:
		if not s.get(k) is Array:
			return false
	if not bounded(s,"tick",1000000000) or not s.get("seed") is int or not s.get("opts") is Dictionary \
			or not s.get("flows") is Dictionary or s.get("mutation") not in ["structural","small","off"] \
			or s.bank.size() > Patch.MAX_BANK*(s.cells.size()/64) or s.history.size() > Patch.MAX_HISTORY:
		return false
	var grove: bool = s.opts.get("grove",false)
	var side = s.opts.get("side",8)
	var spatial = s.opts.get("spatial",false)
	if not spatial is bool or (spatial and (not grove or not s.opts.get("morph",false))):
		return false
	var forest = s.opts.get("succession",false)
	if not forest is bool or (forest and not spatial):
		return false
	if not side is int or (side not in [8,16] and not (side==32 and forest)) or (side==16 and not grove) or s.cells.size()!=side*side:
		return false
	for k in ["disperse","barrier","mineral","common","dry"]:
		if not s.opts.get(k) is bool:
			return false
	if s.opts.get("zero") not in ["","water","food","light"]:
		return false
	for k in ["rain","evap","runoff","transpired","sun","spent","recycled","shed","death","lost","launched","roots","basal"]:
		if not bounded(s.flows,k,9007199254740991):
			return false
	for c in s.cells:
		if not c is Dictionary or not Patch.F.valid_stock(c.get("stocks")) or not bounded(c,"light",1001) \
				or not bounded(c,"wet",8) or not bounded(c,"shade",1001) or not bounded(c,"litter",6):
			return false
		if grove:
			if forest and (not bounded(c,"humus",100000000) or not bounded(c,"wood_pool",100000000)):
				return false
			if not c.get("layers") is Array or c.layers.size()!=2:
				return false
			for stock in c.layers:
				if not Patch.F.valid_stock(stock) or stock.water_mg>128 or stock.organic_mg!=0:
					return false
	var seen := {}
	var i := 0
	for rows in [s.history, s.bank]:
		var bank := is_same(rows, s.bank)
		for row in rows:
			if not row is Dictionary or not linked(s,row,i,bank) or seen.has(row.key):
				return false
			seen[row.key] = true
			if not bank:
				i += 1
	var verify := []
	var sites := Patch.Neighborhood.new(side)
	var occupied := {}
	var model := Patch.new()
	for p in s.plants:
		if not p is Dictionary or not bounded(p,"id",i) or not bounded(p,"stage",6):
			return false
		var row: Dictionary = s.history[p.id]
		var slot: int = row.cell+s.cells.size()*Patch.Grove.layer(row.g) if grove else row.cell
		if row.cell != p.get("cell") or row.line != p.get("line") or row.g != p.get("g") or occupied.has(slot):
			return false
		if spatial:
			if not grove or p.get("site")!=Patch.Neighborhood.point(s,row):
				return false
			if forest:
				var tier := Patch.Grove.layer(p.g)
				if sites.full(p.cell,tier) or sites.footprints.has(Vector3i(p.site.x,tier,p.site.y)):
					return false
				sites.insert(p.cell,tier,p.site,1)
			elif not sites.place(p.cell,Patch.Grove.layer(p.g),p.site):
				return false
		else:
			occupied[slot] = true
		for k in ["age","mass","food","energy","stress","seeds","water"]:
			if not bounded(p,k,1000000):
				return false
		if p.age != s.tick - row.born + int(row.parent >= 0) or not valid_budget(p) or not p.get("reason") is String:
			return false
		if p.has("site")!=spatial:
			return false
		if p.has("crown")!=(s.opts.get("morph",false) and p.stage>0 and p.g.habit<4):
			return false
		if p.has("crown"):
			if not p.crown is Dictionary or not Patch.Crown.M.valid_body(p.crown):
				return false
			var measured: Dictionary = p.crown.duplicate()
			Patch.Crown.measure(measured)
			if forest and measured.reach!=p.crown.get("reach"):
				return false
			if measured.shadows!=p.crown.shadows or measured.height!=p.crown.height or measured.area!=p.crown.area:
				return false
		if p.stage > p.age or p.age >= p.g.span or p.stress >= ([6,9,13][Patch.Grove.layer(p.g)] if grove else 4) or p.mass != model.form(p).cost:
			return false
		if spatial and p.get("projected_stage",-1)==p.stage and p.get("projected_revision",-1)==p.get("crown",{}).get("revision",0):
			var probe: Dictionary = p.duplicate()
			probe.erase("projection")
			verify.append([p,probe])
	if not verify.is_empty():
		var copy := s.duplicate()
		copy.cells=s.cells.duplicate(true)
		copy.plants=verify.map(func(pair):return pair[1])
		model.canopy(copy)
		for pair in verify:
			if pair[0].get("projection")!=pair[1].projection:
				return false
	return Patch.totals(s) == s.initial
