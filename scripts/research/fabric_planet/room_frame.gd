extends RefCounted
## Vertical displacement at each block. Face springs represent axial compliance
## or vertical shear. Positive displacement is down. All units are SI.
const Graph = preload("res://scripts/research/fabric_bake0/fabric_composition_r3_general_graph_v1.gd")
const Physics = preload("res://scripts/research/fabric_planet/depot_model.gd")
const PITCH := 0.55
const ORIGIN := Vector2(-7,-5)
const DRY := 0
const MORTAR := 1
const BOLT := 2
const STIFFNESS := [1.0e6,1.4e6,2.0e6]
const PRESS := [155.0,225.0,420.0]
const PULL := [0.0,48.0,195.0]
const SHEAR := [0.0,42.0,170.0]
const MAX_BLOCKS := 70
var cells := {}
var severed := {}
var groups := []
var edges := []
var falls := []
var version := 1
var failures := 0
var repairs := 0
var lifts := 0
var rebakes := 0
var reaction := 0.0
var mass := 0.0
var center := Vector3.ZERO
var peak := 0.0
var valid := true


static func inside(p: Vector3i) -> bool:
	return p.x >= -3 and p.x <= 3 and p.z >= -2 and p.z <= 2 and p.y >= 0 and p.y <= 5


static func world(p: Vector3i) -> Vector2:
	return ORIGIN + Vector2(p.x,p.z)*PITCH


static func local(p: Vector3i) -> Vector3:
	return (Vector3(p)+Vector3.UP*0.5)*PITCH


static func block(item: Dictionary, joint: int) -> Dictionary:
	return {"item":item,"joint":joint,"cargo":[],"damage":0,"ruin":false,
		"group":0,"drop":0.0,"ratio":0.0,"reaction":0.0}


func intact(p: Vector3i) -> bool:
	return cells.has(p) and not cells[p].ruin


func dirty() -> bool:
	if not severed.is_empty():
		return true
	for b in cells.values():
		if b.ruin or b.damage:
			return true
	return false


func restore() -> void:
	for b in cells.values():
		b.ruin = false
		b.drop = 0.0
		b.damage = 0
	severed.clear()
	repairs += 1
	compile()


func _joint(a: Vector3i, b: Vector3i) -> int:
	return mini(cells[a].joint,cells[b].joint)


func _faces(active: Array) -> Array:
	var links := []
	for p in active:
		for direction in [Vector3i.DOWN,Vector3i.RIGHT,Vector3i.BACK]:
			var other: Vector3i = p + direction
			var foot: bool = other.y < 0
			if not foot and not intact(other):
				continue
			var j: int = cells[p].joint if foot else _joint(p,other)
			var side: bool = direction != Vector3i.DOWN
			if (side and j == DRY) or severed.has([p,other]):
				continue
			var k: float = STIFFNESS[j]*(0.38 if side else 1.0)
			links.append({"a":p,"b":other,"foot":foot,"side":side,"joint":j,"k":k,
				"force":0.0,"ratio":0.0,"open":false})
	return links


func _components(active: Array) -> Dictionary:
	var next := {}
	for p in active:
		next[p] = []
	for e in edges:
		if e.foot or e.open:
			continue
		next[e.a].append(e.b)
		next[e.b].append(e.a)
	var seen := {}
	var supported := []
	var detached := []
	for p in active:
		if seen.has(p):
			continue
		seen[p] = true
		var cluster := [p]
		var anchored := false
		var i := 0
		while i < cluster.size():
			var q: Vector3i = cluster[i]
			anchored = anchored or q.y == 0
			for r in next[q]:
				if not seen.has(r):
					seen[r] = true
					cluster.append(r)
			i += 1
		if anchored:
			supported.append(cluster)
		else:
			detached.append(cluster)
	return {"stable":supported,"free":detached}


func _detach(cluster: Array) -> void:
	lifts += 1
	for p in cluster:
		cells[p].ruin = true
		cells[p].group = lifts
	falls.append({"parts":cluster,"v":0.0,"offset":0.0})


func _mass(p: Vector3i) -> float:
	return Physics.unit_kg()*(1+cells[p].cargo.size())


# Reuse FABRIC R3's dense solve with a distributed gravity RHS. No inverse
# and no per-tick solve while the loads and topology are unchanged.
func _equilibrium(active: Array) -> Array:
	var index := {}
	var matrix := []
	var rhs := []
	for p in active:
		index[p] = matrix.size()
		var row := []
		row.resize(active.size())
		row.fill(0.0)
		matrix.append(row)
		rhs.append(_mass(p)*Physics.G)
	for e in edges:
		if e.open:
			continue
		var a: int = index[e.a]
		matrix[a][a] += e.k
		if not e.foot:
			var b: int = index[e.b]
			matrix[b][b] += e.k
			matrix[a][b] -= e.k
			matrix[b][a] -= e.k
	var result := Graph.solve_dense(matrix,rhs)
	if not result.success:
		return []
	return result.details.x


func compile() -> void:
	version += 1
	rebakes += 1
	valid = false
	var active := []
	for p in cells:
		var b: Dictionary = cells[p]
		b.ratio = 0.0
		b.reaction = 0.0
		if not b.ruin:
			active.append(p)
	active.sort()
	edges = _faces(active)
	var x := []
	# Release dry contacts in tension. Reconsider open contacts after
	# redistribution. A disconnected piece can fall only when unanchored.
	for iteration in range(2*edges.size()+3):
		var parts := _components(active)
		groups = parts.stable
		if not parts.free.is_empty():
			for cluster in parts.free:
				_detach(cluster)
			active = active.filter(func(p): return intact(p))
			edges = _faces(active)
			continue
		x = _equilibrium(active)
		if x.size() != active.size():
			return
		var changed := false
		var index := {}
		for i in active.size():
			index[active[i]] = i
		for e in edges:
			var gap: float = x[index[e.a]]
			if not e.foot:
				gap -= x[index[e.b]]
			if e.joint == DRY and not e.foot and absf(gap) > 1e-12 and e.open != (gap < 0):
				e.open = gap < 0
				changed = true
			e.force = 0.0 if e.open else gap*e.k
		if not changed:
			_summarize(active)
			return


func _summarize(active: Array) -> void:
	reaction = 0.0
	mass = 0.0
	center = Vector3.ZERO
	peak = 0.0
	for p in active:
		mass += _mass(p)
		center += local(p)*_mass(p)
	if mass > 0:
		center /= mass
	for e in edges:
		var cap: float = SHEAR[e.joint] if e.side else (PRESS[e.joint] if e.force >= 0 else PULL[e.joint])
		e.ratio = absf(e.force)/maxf(cap,0.0001)
		var b: Dictionary = cells[e.a]
		b.ratio = maxf(b.ratio,e.ratio)
		if e.foot:
			b.reaction = e.force
			reaction += e.force
		peak = maxf(peak,e.ratio)
	valid = absf(reaction-mass*Physics.G) < 0.00001


func crush(p: Vector3i) -> void:
	var b: Dictionary = cells[p]
	b.ruin = true
	b.group = 0
	b.damage = Physics.FAILURE_TICKS
	failures += 1


func hit(p: Vector3i) -> void:
	cells[p].damage += 15
	if cells[p].damage >= Physics.FAILURE_TICKS:
		crush(p)
		compile()
	else:
		version += 1


# A crate reserves the whole cell above its carrier, including on a
# settled fragment. Placement and gravity use the same contact envelope.
func _occupy(occupied: Dictionary, p: Vector3i, height: int) -> void:
	var at := p-Vector3i.UP*height
	occupied[at] = true
	if not cells[p].cargo.is_empty():
		occupied[at+Vector3i.UP] = true


func solid_cells() -> Dictionary:
	var occupied := {}
	var moving := {}
	for g in falls:
		moving[cells[g.parts[0]].group] = true
	for p in cells:
		var b: Dictionary = cells[p]
		if not b.ruin or (b.group > 0 and not moving.has(b.group)):
			_occupy(occupied,p,roundi(b.drop/PITCH))
	return occupied


# Sweep each detached assembly to the first solid contact. Rubble remains
# distinct from the supporting model until lifted by a repair operation.
func _fall() -> void:
	var occupied := solid_cells()
	# Equal acceleration for all groups released in one event. Find the
	# nearest landing first so upper groups see the newly settled blocks.
	var pending := falls.duplicate()
	while not pending.is_empty():
		var distance := 99
		var first: Dictionary
		for g in pending:
			for p in g.parts:
				var clearance: int = p.y
				for i in range(1,p.y+1):
					if occupied.has(p-Vector3i.UP*i):
						clearance = i-1
						break
				if clearance < distance:
					distance = clearance
					first = g
		first.v += Physics.G/30.0
		first.offset = minf(distance*PITCH,first.offset+first.v/30.0)
		var landed: bool = first.offset >= distance*PITCH
		for p in first.parts:
			cells[p].drop = first.offset
			if landed:
				_occupy(occupied,p,distance)
		pending.erase(first)
		if landed:
			falls.erase(first)
	if falls.is_empty():
		version += 1


func tick() -> bool:
	if not falls.is_empty():
		_fall()
		return true
	if not valid or peak <= 1.0:
		return false
	var failed := []
	for p in cells:
		var b: Dictionary = cells[p]
		if not b.ruin and b.ratio > 1.0:
			b.damage += 1
			if b.damage >= Physics.FAILURE_TICKS:
				failed.append(p)
	for p in failed:
		var b: Dictionary = cells[p]
		for e in edges:
			if e.a == p and e.ratio == b.ratio:
				if e.side or e.force < 0:
					severed[[e.a,e.b]] = true
					b.damage = 0
					failures += 1
				else:
					crush(p)
				break
	if not failed.is_empty():
		compile()
	return true
