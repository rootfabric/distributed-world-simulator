extends "mono_slab.gd"
## One damage field for perforation and separation. Coordinates stay in the
## original plate frame, even when the physical pieces move independently.
const Graph = preload("fracture_graph.gd")
const Slab = preload("mono_slab.gd")
const CONCRETE = Graph.MATERIALS[3]


func _components() -> Array:
	# N2 resolves all islands after the impact, including those touching
	# the base. Do not discard unsupported columns in the M1-M7 pass.
	return []


func _material(_key: int) -> Dictionary:
	return CONCRETE


func _join(g: Graph,a: int,b: int,id: int,vertical: bool) -> void:
	var key := edge(id%NX,id/NX,vertical)
	var damage: float = bonds.get(key,0.0)
	if damage>=1.0:
		return
	var overlap := minf(surface(id),surface(id-(1 if vertical else NX)))
	if overlap<=0.0:
		return
	var c := point(id)-Vector2(P*0.5,0) if vertical else point(id)-Vector2(0,P*0.5)
	var axis := Vector3.RIGHT if vertical else Vector3.UP
	var index := g.connect_parts(a,b,Vector3(c.x,c.y,overlap*0.5),axis,overlap*P,_material(key))
	g.bonds[index].damage = damage
	g.bonds[index].key = key


# Compress intact spans within a row, stopping at a vertical load plane.
# A horizontal load instead needs every interface on the selected row.
# Off the plane, a single surviving link between spans proves connectivity.
func resolve(cut := -1,vertical := true,work := 0.0,entry := 0.0) -> Dictionary:
	var g := Graph.new()
	var spans := []
	var prior := []
	for y in NY:
		var row := []
		var x := 0
		while x<NX:
			if surface(y*NX+x)<=0:
				x += 1
				continue
			var left := x
			var layers := 0
			var moment := Vector3.ZERO
			while x<NX:
				var id := y*NX+x
				var n: int = L-depth.get(id,0)
				if not n or (x>left and ((vertical and x==cut) or bonds.get(edge(x,y,true),0.0)>=1.0)):
					break
				var p := point(id)
				layers += n
				moment += Vector3(p.x,p.y,n*DZ*0.5)*n
				x += 1
			var node := g.add_part(moment/layers,layers*VOX*RHO[kind])
			spans.append(Vector3i(left,x,y))
			if row and spans[row.back()].y==left:
				_join(g,row.back(),node,y*NX+left,true)
			for previous in prior:
				var s: Vector3i = spans[previous]
				var all_links := not vertical and cut==y
				for col in range(maxi(s.x,left),mini(s.y,x)):
					if bonds.get(edge(col,y,false),0.0)<1.0:
						_join(g,previous,node,y*NX+col,false)
						if not all_links:
							break
			row.append(node)
		prior = row
	var items := range(spans.size())
	var groups := []
	var result := {"spent":0.0,"left":0.0,"severed":0}
	if work>0.0:
		var load_point := Vector3(cut*P,entry,D) if vertical else Vector3(entry,cut*P,D)
		result = g.load_front(items,load_point,Vector3.RIGHT if vertical else Vector3.UP,work)
		if not result:
			return {}
		groups = result.groups
		for link in g.bonds:
			if link.damage>0:
				bonds[link.key] = link.damage
		broken += result.severed
	else:
		groups = g.components(items)
	var sections := []
	if groups.size()==1:
		sections.append(self)
	else:
		for group in groups:
			sections.append(_section(group,spans))
	result.erase("groups")
	result.sections = sections
	result.spans = spans.size()
	return result


func _section(group: Array,spans: Array) -> Slab:
	var child: Slab = get_script().new(kind)
	var retained := PackedByteArray()
	retained.resize(N)
	child.holes = N
	child.mass = 0.0
	child.moment = Vector3.ZERO
	for i in group:
		var span: Vector3i = spans[i]
		for x in range(span.x,span.y):
			var id := span.z*NX+x
			retained[id] = 1
			child.holes -= 1
			var h := surface(id)
			var kg: float = h*P*P*RHO[kind]
			var p := point(id)
			child.moment += Vector3(p.x,p.y,h*0.5)*kg
			child.mass += kg
			if depth.has(id):
				child.depth[id] = depth[id]
			if strain.has(id):
				child.strain[id] = strain[id]
	for id in N:
		if not retained[id]:
			child.depth[id] = L
	for key in bonds:
		var anchor: int = key>>1
		var x := anchor%(NX+1)
		var y := floori(float(anchor)/(NX+1))
		if x>=NX or y>=NY or (x==0 if key%2 else y==0):
			continue
		var b := y*NX+x
		if retained[b] and retained[b-(1 if key%2 else NX)]:
			child.bonds[key] = bonds[key]
			if bonds[key]>=1.0:
				child.broken += 1
	child.material_kg = child.mass
	child._compile()
	return child
