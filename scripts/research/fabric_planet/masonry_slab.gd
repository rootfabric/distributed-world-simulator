extends "breach_slab.gd"
const Layout = preload("masonry_layout.gd")
const MORTAR := {"opening":430.0,"shear":600.0,"grain":0.0}
static var layout := Layout.new()


func assemble() -> void:
	if layout.groups.is_empty():
		layout.compile_template(MORTAR)
	assert(layout.groups.size()==1 and layout.groups[0].size()==layout.blocks.size())
	material_kg = layout.mass
	mass = layout.mass
	moment = layout.moment
	center = moment/mass


func _material(key: int) -> Dictionary:
	return MORTAR if layout.seams.has(key) else CONCRETE


func _crack_factor(key: int) -> float:
	return 1.65 if layout.seams.has(key) else 1.0


func block_at(at: Vector2) -> int:
	var id := cell(at)
	return layout.owner[id] if id>=0 and surface(id)>0.0 else -1


func _section(group: Array,spans: Array) -> Slab:
	var child := super._section(group,spans)
	# Straight mortar faces keep their exact boundary. Impact holes still
	# receive the irregular concrete rim from M1–M7.
	for id in child.depth:
		if child.depth[id]==L and (voids.has(id) or surface(id)>0.0):
			child.voids[id] = true
	return child


func members() -> Dictionary:
	var ids := {}
	for i in N:
		if surface(i)>0:
			ids[layout.owner[i]] = true
	return ids


func available(pair: Vector2i) -> float:
	var area := 0.0
	for key in layout.contacts[pair]:
		var cells: Vector2i = layout.seams[key]
		area += P*minf(surface(cells.x),surface(cells.y))*(1.0-bonds.get(key,0.0))
	return area


func _stock(ids: Array) -> Vector4:
	var kg := 0.0
	var moment := Vector3.ZERO
	for id in ids:
		var rect: Rect2i = layout.blocks[id]
		for y in range(rect.position.y,rect.end.y):
			for x in range(rect.position.x,rect.end.x):
				var i := y*NX+x
				var h := surface(i)
				var p := point(i)
				var m: float = h*P*P*RHO[kind]
				moment += m*Vector3(p.x,p.y,h/2)
				kg += m
	if kg>0:
		moment /= kg
	return Vector4(moment.x,moment.y,moment.z,kg)


# The chisel loads the real perimeter in shear. Interior contacts of a
# selected pair receive no work. Resolve exact column connectivity afterwards
# so a crack or perforation inside one block cannot bridge a broken joint.
func chisel(ids: Array,at: Vector2,work: float,only := Vector2i(-1,-1)) -> Dictionary:
	if ids.is_empty() or work<=0 or not is_finite(work) or not at.is_finite():
		return {}
	var g := Graph.new()
	var stock := _stock(ids)
	if stock.w<=0:
		return {}
	var source := g.add_part(Vector3(stock.x,stock.y,stock.z),stock.w)
	var neighbours := {}
	for id in ids:
		for pair in layout.touching[id]:
			if only.x>=0 and pair!=only:
				continue
			if pair.x in ids and pair.y in ids:
				continue
			var other: int = pair.x if pair.y==id else pair.y
			if not neighbours.has(other):
				var next := _stock([other])
				if next.w<=0:
					continue
				neighbours[other] = g.add_part(Vector3(next.x,next.y,next.z),next.w)
			for key in layout.contacts[pair]:
				var cells: Vector2i = layout.seams[key]
				var overlap := minf(surface(cells.x),surface(cells.y))
				var damage: float = bonds.get(key,0.0)
				if overlap<=0 or damage>=1:
					continue
				var p := (point(cells.x)+point(cells.y))*0.5
				var normal := Vector3.RIGHT if key%2 else Vector3.UP
				var index := g.connect_parts(source,neighbours[other],Vector3(p.x,p.y,overlap/2),normal,overlap*P,MORTAR)
				g.bonds[index].damage = damage
				g.bonds[index].key = key
	var result := g.load_front(range(g.parts.size()),Vector3(at.x,at.y,D),Vector3.BACK,work,source)
	if not result:
		return {}
	for link in g.bonds:
		if link.damage>0:
			bonds[link.key] = link.damage
	broken += result.severed
	result.erase("groups")
	result.sections = resolve().sections if result.severed else [self]
	return result
