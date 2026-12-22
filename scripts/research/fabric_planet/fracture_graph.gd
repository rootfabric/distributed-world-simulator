extends RefCounted
## Topology and damage in material coordinates. No scene, support or mesh dependency.
## A part supplies center and mass. Each interface is inserted exactly once.
const MATERIALS := [
	{"title":"Гранит","rho":2680.0,"opening":2250.0,"shear":3600.0,"grain":0.08,"tint":Color.WHITE},
	{"title":"Песчаник","rho":2200.0,"opening":1080.0,"shear":1730.0,"grain":0.21,"tint":Color("ffd2a0")},
	{"title":"Сланец","rho":2750.0,"opening":1880.0,"shear":2940.0,"grain":0.83,"tint":Color("919dc0")},
	{"title":"Бетон","rho":2400.0,"opening":1500.0,"shear":2160.0,"grain":0.0,"tint":Color("d8d6cf")}
]
var parts := []
var bonds := []
var adjacent := []
var broken := 0


func add_part(center: Vector3, kg: float) -> int:
	assert(kg>0)
	parts.append({"center":center,"kg":kg})
	adjacent.append([])
	return parts.size()-1


func connect_parts(a: int,b: int,point: Vector3,normal: Vector3,area: float,material: Dictionary) -> int:
	assert(a!=b and area>0)
	var n := normal.normalized()
	var bedding: float = 1.0-material.grain*pow(absf(n.y),4)
	var index := bonds.size()
	adjacent[a].append(index)
	adjacent[b].append(index)
	bonds.append({"a":a,"b":b,"point":point,"normal":n,"area":area,"damage":0.0,
		"opening":area*material.opening*bedding,"shear":area*material.shear*bedding})
	return index


func components(ids: Array) -> Array:
	var unseen := {}
	for id in ids:
		unseen[id] = true
	var groups := []
	for seed in ids:
		if not unseen.erase(seed):
			continue
		var queue := [seed]
		var group := []
		while queue:
			var current: int = queue.pop_back()
			group.append(current)
			for index in adjacent[current]:
				var edge: Dictionary = bonds[index]
				if edge.damage>=1.0:
					continue
				var other: int = edge.a if edge.b==current else edge.b
				if unseen.erase(other):
					queue.append(other)
		groups.append(group)
	return groups


## A wedge loads the interfaces crossing the specified plane, starting at
## the point of entry. A local blow loads only interfaces around the struck part.
func front(ids: Array,point: Vector3,axis: Vector3,chip := -1) -> Array:
	var sign_by_id := {}
	for id in ids:
		sign_by_id[id] = id==chip if chip>=0 else axis.dot(parts[id].center-point)>=0
	var ordered := []
	for id in ids:
		for index in adjacent[id]:
			var e: Dictionary = bonds[index]
			if e.a!=id or e.damage>=1 or not sign_by_id.has(e.b) or sign_by_id[id]==sign_by_id[e.b]:
				continue
			ordered.append([point.distance_squared_to(e.point),index])
	ordered.sort_custom(func(a,b):return a[0]<b[0] if a[0]!=b[0] else a[1]<b[1])
	return ordered


func cost(e: Dictionary,direction: Vector3) -> float:
	var alignment: float = e.normal.dot(direction)
	return lerpf(e.shear,e.opening,alignment*alignment)


func load_front(ids: Array,point: Vector3,axis: Vector3,work: float,chip := -1) -> Dictionary:
	if work<=0 or axis.is_zero_approx() or ids.size()<2:
		return {}
	var direction := axis.normalized()
	var ordered := front(ids,point,direction,chip)
	if ordered.is_empty():
		return {}
	var before := broken
	var remaining := work
	var needed := 0.0
	for pair in ordered:
		var edge: Dictionary = bonds[pair[1]]
		var limit := cost(edge,direction)
		var left: float = limit*(1.0-edge.damage)
		needed += left
		if remaining<=0.0:
			continue
		if remaining>=left or edge.damage+remaining/limit>=1.0:
			edge.damage = 1.0
			remaining = maxf(0,remaining-left)
			broken += 1
		else:
			edge.damage += remaining/limit
			remaining = 0.0
	var groups := components(ids) if broken!=before else [ids]
	return {"groups":groups,"spent":work-remaining,"left":maxf(0,needed-work),
		"severed":broken-before}
