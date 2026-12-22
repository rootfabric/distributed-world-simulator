extends RefCounted
## One immutable running-bond layout, shared by walls and separated sections.
const Slab = preload("mono_slab.gd")
const Graph = preload("fracture_graph.gd")
const WIDTH := 8
const HEIGHT := 4
var owner := PackedInt32Array()
var blocks: Array[Rect2i] = []
var contacts := {}
var seams := {}
var touching := []
var mass := 0.0
var moment := Vector3.ZERO
var groups := []


func _init() -> void:
	owner.resize(Slab.N)
	owner.fill(-1)
	for course in Slab.NY/HEIGHT:
		var x := -WIDTH/2 if course%2 else 0
		while x<Slab.NX:
			var rect := Rect2i(x,course*HEIGHT,WIDTH,HEIGHT).intersection(Rect2i(0,0,Slab.NX,Slab.NY))
			var id := blocks.size()
			blocks.append(rect)
			touching.append([])
			for y in range(rect.position.y,rect.end.y):
				for col in range(rect.position.x,rect.end.x):
					assert(owner[y*Slab.NX+col]<0)
					owner[y*Slab.NX+col] = id
			x += WIDTH
	for i in Slab.N:
		assert(owner[i]>=0)
		if i%Slab.NX:
			_link(i-1,i,true)
		if i>=Slab.NX:
			_link(i-Slab.NX,i,false)


func compile_template(mortar: Dictionary) -> void:
	# Validate the blueprint as a load-bearing assembly before packing it.
	# Live damage later belongs to each wall, not to this shared graph.
	var g := Graph.new()
	mass = 0.0
	moment = Vector3.ZERO
	for id in blocks.size():
		var rect := blocks[id]
		var xy := centre(id)
		var p := Vector3(xy.x,xy.y,Slab.D*0.5)
		var kg: float = rect.get_area()*Slab.P*Slab.P*Slab.D*Slab.RHO[0]
		g.add_part(p,kg)
		moment += p*kg
		mass += kg
	for pair in contacts:
		var mid := Vector2.ZERO
		for key in contacts[pair]:
			var cells: Vector2i = seams[key]
			mid += (Slab.point(cells.x)+Slab.point(cells.y))*0.5
		mid /= contacts[pair].size()
		var normal := Vector3.RIGHT if contacts[pair][0]%2 else Vector3.UP
		var area: float = contacts[pair].size()*Slab.P*Slab.D
		g.connect_parts(pair.x,pair.y,Vector3(mid.x,mid.y,Slab.D/2),normal,area,mortar)
	groups = g.components(range(blocks.size()))


func _link(a: int,b: int,vertical: bool) -> void:
	if owner[a]==owner[b]:
		return
	var pair := Vector2i(owner[a],owner[b])
	var key := Slab.edge(b%Slab.NX,b/Slab.NX,vertical)
	if not contacts.has(pair):
		contacts[pair] = []
		touching[pair.x].append(pair)
		touching[pair.y].append(pair)
	contacts[pair].append(key)
	seams[key] = Vector2i(a,b)


func group(id: int,double: bool) -> Array:
	var ids := [id]
	if double:
		var rect := blocks[id]
		var right := rect.end.x<Slab.NX
		ids.append(id+1 if right else id-1)
	return ids


func centre(id: int) -> Vector2:
	return Vector2(blocks[id].get_center())*Slab.P
