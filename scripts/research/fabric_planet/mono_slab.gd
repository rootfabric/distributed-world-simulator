extends RefCounted
## M1-M5. One-sided plate in local coordinates. The intact back is z=0.
## Sparse depth and bond map, shared integer boundaries for all operations.
const NX := 64
const NY := 32
const N := NX*NY
const P := 6.0/NX
const D := 0.30
const L := 12
const DZ := D/L
const VOX := P*P*DZ
const RHO := [2400.0,2680.0]
const COST := [14100.0,26600.0]
const MATERIAL := ["Бетон","Камень"]
const MARGIN := 0.000001
# Detached panels have no anchored bottom row. Keep the largest connected
# island as the carrier and return the other islands through the usual path.
var free_panel := false
var packed_rows := {}
var rear := {} # back layer of a chip cut out of an already eroded column
var detached_strain := {}
var kind: int
var density: float
var material_kg: float
var mass: float
var center := Vector3(3,1.5,0.15)
var moment: Vector3
var depth := {} # removed layers, absent = intact
var strain := {} # unspent local damage in fractions of one layer
var bonds := {} # horizontal/vertical edges between lattice vertices
var boxes: Array[AABB] = []
var fallen := [] # last detached components, each an array of AABBs
var chips := []
var dust_kg := 0.0
var pieces_kg := 0.0
var revision := 0
var compiles := 0
var holes := 0
var visits := 0
var refined := 0
var last_us := 0
var bake_us := 0
var broken := 0
var _weights := {}
var voids := {} # original openings with straight reveals
var changed := PackedInt32Array() # last strike including detached sections


func _init(which := 0,bulk_density := 0.0) -> void:
	kind = which
	density = RHO[kind] if bulk_density<=0 else bulk_density
	material_kg = density*VOX*N*L
	mass = material_kg
	moment = mass*center
	boxes.append(AABB(Vector3.ZERO,Vector3(6,3,D)))
	compiles = 1


static func cell(point: Vector2) -> int:
	if point.x<0 or point.y<0 or point.x>=6 or point.y>=3:
		return -1
	return floori(point.x/P)+NX*floori(point.y/P)


static func point(i: int) -> Vector2:
	return Vector2(i%NX+0.5,floori(float(i)/NX)+0.5)*P


func surface(i: int) -> float:
	return (L-depth.get(i,0))*DZ


static func edge(x: int,y: int,vertical: bool) -> int:
	return ((NX+1)*y+x)*2+int(vertical)


static func origin(key: int) -> Vector2:
	var id := key>>1
	return Vector2(id%(NX+1),floori(float(id)/(NX+1)))*P


func _weakness(x: int,y: int) -> float:
	return maxf(maxf(bonds.get(edge(x,y,false),0.0),bonds.get(edge(x,y+1,false),0.0)),
		maxf(bonds.get(edge(x,y,true),0.0),bonds.get(edge(x+1,y,true),0.0)))


# Two square roots span the plate. Prune outside the footprint, integrate
# coarse peripheral patches, resolve the core down to individual columns.
func _refine(x: int,y: int,n: int,at: Vector2,r: float) -> float:
	var low := Vector2(x,y)*P
	var high := low+Vector2.ONE*(n*P)
	if at.distance_squared_to(at.clamp(low,high))>=r*r:
		return 0.0
	var dist := at.distance_to((low+high)*0.5)/r
	if n>1 and (n>2 or dist<0.8 or dist>=1.0):
		var h := n>>1
		return _refine(x,y,h,at,r)+_refine(x+h,y,h,at,r)+_refine(x,y+h,h,at,r)+_refine(x+h,y+h,h,at,r)
	refined += 1
	var total := 0.0
	for row in range(y,y+n):
		for col in range(x,x+n):
			var i := row*NX+col
			if depth.get(i,0)==L or at.distance_squared_to(point(i))>r*r:
				continue
			var d := dist if n==1 else 0.5*(dist+at.distance_to(point(i))/r)
			var noise := sin(i*137.71+kind*67.0)
			var w := pow(maxf(0.0,1-d*d),1.28)*(1+noise*(0.22 if kind==0 else 0.42))
			_weights[i] = w
			total += w
	return total


# A crack walks along material bonds. A fractured edge cannot transfer
# connectivity. Partial damage also lowers the cost of the next chip.
func _crack_factor(_key: int) -> float:
	return 1.0


func _crack(at: Vector2,r: float,energy: float) -> void:
	var start := Vector2i((at/P).round())
	for ray in (6 if kind==0 else 4):
		var angle := 0.31+ray*(TAU/(6 if kind==0 else 4))+0.15*sin(ray*43.1+start.x)
		var dir := Vector2.from_angle(angle)
		var here := start
		var reach := int((1.4+0.5*absf(sin(ray*3.7)))*r/P)
		for j in range(1,reach+1):
			var tip := Vector2i((Vector2(start)+dir*j+dir.orthogonal()*sin(j*1.3+ray)*0.53).round())
			if tip.x<0 or tip.y<0 or tip.x>NX or tip.y>NY:
				break
			while here!=tip:
				var step := Vector2i(signi(tip.x-here.x),0) if here.x!=tip.x else Vector2i(0,signi(tip.y-here.y))
				var lower := here.min(here+step)
				var key := edge(lower.x,lower.y,step.y!=0)
				var previous: float = bonds.get(key,0.0)
				var amount := sqrt(energy/(9200.0 if kind==0 else 15500.0))*(1.0-0.68*j/reach)
				bonds[key] = minf(1.0,previous+amount*_crack_factor(key))
				if previous<1 and bonds[key]>=1:
					broken += 1
				here += step


func _overlap(a: int,b: int) -> bool:
	return maxi(rear.get(a,0),rear.get(b,0)) < L-maxi(depth.get(a,0),depth.get(b,0))


# Compress connected runs per row before searching for islands. A complete
# horizontal cut separates rows even if neither lost any material.
func _components() -> Array:
	var nodes := []
	var prior := []
	var rooted := []
	var graph := []
	for y in NY:
		var row := []
		var x := 0
		while x<NX:
			if depth.get(y*NX+x,0)==L:
				x += 1
				continue
			var left := x
			x += 1
			while x<NX and depth.get(y*NX+x,0)!=L and bonds.get(edge(x,y,true),0.0)<1:
				if not rear.is_empty() and not _overlap(y*NX+x-1,y*NX+x):
					break
				x += 1
			var id := nodes.size()
			graph.append([])
			nodes.append(Vector3i(left,x,y))
			row.append(id)
			if y==0 and not free_panel:
				rooted.append(id)
			for lower in prior:
				var span: Vector3i = nodes[lower]
				for col in range(maxi(left,span.x),mini(x,span.y)):
					if bonds.get(edge(col,y,false),0.0)<1 and (rear.is_empty() or _overlap(y*NX+col-NX,y*NX+col)):
						graph[id].append(lower)
						graph[lower].append(id)
						break
		prior = row
	var seen := {}
	var islands := []
	for source in range(-1,nodes.size()):
		if seen.has(source):
			continue
		var stack := rooted if source==-1 else [source]
		var ids := PackedInt32Array()
		while not stack.is_empty():
			var id: int = stack.pop_back()
			if seen.has(id):
				continue
			seen[id] = true
			stack.append_array(graph[id])
			if source>=0:
				var span: Vector3i = nodes[id]
				for col in range(span.x,span.y):
					ids.append(span.z*NX+col)
		if source>=0:
			islands.append(ids)
	if free_panel and not islands.is_empty():
		var biggest := 0
		for i in range(1,islands.size()):
			if islands[i].size()>islands[biggest].size():
				biggest = i
		islands.remove_at(biggest)
	return islands


# Equal front/back intervals merge horizontally, then across courses.
static func pack(ranges: Dictionary, intact_default := false, region := Rect2i(0,0,NX,NY),rows := {}) -> Array[AABB]:
	var out: Array[AABB] = []
	var fallback := L if intact_default else 0
	var prior := {}
	for y in range(region.position.y,region.end.y):
		var row := {}
		if not rows.has(y):
			var runs: Array[Vector3i] = []
			var x := region.position.x
			while x<region.end.x:
				var span: int = ranges.get(y*NX+x,fallback)
				var start := x
				x += 1
				while x<region.end.x and ranges.get(y*NX+x,fallback)==span:
					x += 1
				if span:
					runs.append(Vector3i(start,x,span))
			rows[y] = runs
		for key: Vector3i in rows[y]:
			if prior.has(key):
				var id: int = prior[key]
				var b := out[id]
				b.size.y += P
				out[id] = b
				row[key] = id
			else:
				row[key] = out.size()
				var back := key.z>>4
				out.append(AABB(Vector3(key.x*P,y*P,back*DZ),Vector3((key.y-key.x)*P,P,((key.z&15)-back)*DZ)))
		prior = row
	return out


func _cut(i: int,amount: int) -> int:
	var front: int = L-depth.get(i,0)
	var back := front-amount
	depth[i] = L-back
	changed.append(i)
	var kg: float = VOX*amount*density
	mass -= kg
	moment -= Vector3(point(i).x,point(i).y,(back+front)*DZ*0.5)*kg
	if back==rear.get(i,0):
		depth[i] = L
		if strain.has(i):
			detached_strain[i] = strain[i]
		holes += 1
		strain.erase(i)
	return (back<<4)|front


func _compile() -> void:
	var live := {}
	for id in depth:
		live[id] = (int(rear.get(id,0))<<4)|(L-depth[id]) if depth[id]<L else 0
	if free_panel:
		for id in changed:
			packed_rows.erase(id/NX)
		boxes = pack(live,true,Rect2i(0,0,NX,NY),packed_rows)
	else:
		boxes = pack(live,true)
	compiles += 1
	mass = maxf(0,mass)
	center = moment/mass if mass>MARGIN else Vector3.ZERO


# Blueprint voids are excluded from the starting stock, not counted as debris.
func openings(rects: Array[Rect2i]) -> void:
	assert(revision==0 and depth.is_empty())
	for rect in rects:
		assert(Rect2i(0,0,NX,NY).encloses(rect))
		for y in range(rect.position.y,rect.end.y):
			for x in range(rect.position.x,rect.end.x):
				var id := y*NX+x
				if not depth.has(id):
					_cut(id,L)
					voids[id] = true
	_compile()
	material_kg = mass
	changed.clear()


func _radius(energy: float) -> float:
	return clampf(0.15+sqrt(energy)*0.008,0.18,1.62)


func _damage(id: int,numerator: float,total: float) -> int:
	var resistance: float = COST[kind]*VOX*(1-0.37*_weakness(id%NX,id/NX))
	var work: float = strain.get(id,0.0)+numerator/(total*resistance)
	var layers := mini(floori(work),L-depth.get(id,0))
	strain[id] = work-layers
	return layers


func strike(at: Vector2,energy: float,spread := 1.0) -> bool:
	if not at.is_finite() or not is_finite(spread) or spread<=0 or spread>1:
		return false
	var i := cell(at)
	if not is_finite(energy) or energy<=0 or i<0 or surface(i)<=0:
		return false
	var start := Time.get_ticks_usec()
	var before := mass
	var old_breaks := broken
	var old_holes := holes
	changed.clear()
	fallen.clear()
	detached_strain.clear()
	chips.clear()
	refined = 0
	var radius := _radius(energy)*spread
	var total := _refine(0,0,32,at,radius)+_refine(32,0,32,at,radius)
	var removed := {}
	visits = _weights.size()
	for id in _weights:
		var layers := _damage(id,energy*0.68*_weights[id],total)
		if rear.has(id):
			layers = mini(layers,L-depth.get(id,0)-rear[id])
		if layers:
			removed[id] = _cut(id,layers)
	_weights = {}
	_crack(at,radius,energy)
	var bake := Time.get_ticks_usec()
	if old_breaks!=broken or holes!=old_holes or (not rear.is_empty() and mass<before):
		for ids in _components():
			var section := {}
			for id in ids:
				section[id] = _cut(id,L-depth.get(id,0)-rear.get(id,0))
			if ids.size()==1 and section[ids[0]]<=2:
				dust_kg += section[ids[0]]*VOX*density
			else:
				fallen.append(pack(section))
	if mass<before:
		# Keep the largest pieces of ejecta, account for fines by mass.
		var candidates := _chunks(removed)
		candidates.sort_custom(func(a,b): return a.volume>b.volume)
		for group in candidates:
			if chips.size()<8 and group.volume>=VOX*3-MARGIN:
				chips.append(group.boxes)
			else:
				dust_kg += group.volume*density
		_compile()
		pieces_kg = material_kg-mass-dust_kg
	revision += 1
	bake_us = Time.get_ticks_usec()-bake
	last_us = Time.get_ticks_usec()-start
	return true

# Group only face-adjacent ejecta with overlapping depth. Split regions
# at coarse tile boundaries so a large bore does not eject one solid plug.
func _chunks(removed: Dictionary) -> Array:
	var result := []
	for source in removed.keys():
		if not removed.has(source):
			continue
		var origin_cell := Vector2i(source%NX,source/NX)
		var region := Rect2i((origin_cell/5)*5,Vector2i(5,5)).intersection(Rect2i(0,0,NX,NY))
		var group := {}
		var todo := [source]
		var count := 0
		while not todo.is_empty():
			var id: int = todo.pop_back()
			if not removed.has(id):
				continue
			var span: int = removed[id]
			removed.erase(id)
			group[id] = span
			count += (span&15)-(span>>4)
			for offset in [-NX,NX,1,-1]:
				var j: int = id+offset
				var other: int = removed.get(j,0)
				if other and region.has_point(Vector2i(j%NX,j/NX)) and maxi(span>>4,other>>4)<mini(span&15,other&15):
					todo.append(j)
		if count<3:
			dust_kg += count*VOX*density
		else:
			result.append({"volume":count*VOX,"boxes":pack(group,false,region)})
	return result
