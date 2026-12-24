extends RefCounted
## Indexed material sheet. Cells are triangles, not a rectangular parameter grid.
const Finish = preload("blender_finish.gdshader")
const EDGE := 0.089
const TILE := 0.38
const MAX_CELLS := 60000
var rest: PackedVector3Array
var pos: PackedVector3Array
var indices := PackedInt32Array()
var incident := []
var live := PackedByteArray()
var work := PackedFloat64Array()
var areas := PackedFloat64Array()
var tiles := []
var tile_of := PackedInt32Array()
var dirty := {}
var normals := PackedVector3Array()
var colors := PackedColorArray()
var material: Dictionary
var thickness := 0.0
var paint := ShaderMaterial.new()
var lost := 0
var depth := 0.0
var mass := 0.0
var original := 0.0
var bakes := 0
var updated := 0
var visited := 0
var last := ""
var limited := false


func _init(parent: Node3D,pts: PackedVector3Array,tri: PackedInt32Array,grade: Dictionary,mm: float,color: Color,template: Dictionary = {}) -> void:
	material = grade
	thickness = mm*0.001
	paint.shader = Finish
	paint.set_shader_parameter("tint",color)
	# Immutable topology and pristine mesh resources are shared. Only the
	# damaged car replaces a tile mesh or a copy-on-write packed array.
	if template.has("rest"):
		rest = template.rest
		pos = rest.duplicate()
		indices = template.indices
		incident = template.incident
		tile_of = template.tile_of
		areas = template.areas
		original = template.mass
		mass = original
		limited = template.limited
		work.resize(pos.size())
		live.resize(areas.size())
		live.fill(1)
		normals = template.normals.duplicate()
		colors = template.colors.duplicate()
		for src in template.tiles:
			var node := _node(parent)
			node.mesh = src.mesh
			tiles.append({"node":node,"ids":src.ids,"bounds":src.bounds,"vertices":src.vertices,"local":src.local})
		return
	rest = pts.duplicate()
	_refine(tri)
	pos = rest.duplicate()
	incident.resize(pos.size())
	for i in incident.size():
		incident[i] = []
	work.resize(pos.size())
	live.resize(indices.size()/3)
	live.fill(1)
	var by_key := {}
	for t in live.size():
		var a := indices[3*t]
		var b := indices[3*t+1]
		var c := indices[3*t+2]
		incident[a].append(t)
		incident[b].append(t)
		incident[c].append(t)
		var area := (pos[b]-pos[a]).cross(pos[c]-pos[a]).length()*0.5
		areas.append(area)
		original += area*material.density*thickness
		var key := Vector3i(((pos[a]+pos[b]+pos[c])/(3*TILE)).floor())
		if not by_key.has(key):
			by_key[key] = tiles.size()
			var node := _node(parent)
			tiles.append({"node":node,"ids":[]})
		var k: int = by_key[key]
		tile_of.append(k)
		tiles[k].ids.append(t)
	mass = original
	normals.resize(pos.size())
	colors.resize(pos.size())
	for i in pos.size():
		_refresh(i)
	for k in tiles.size():
		var tile: Dictionary = tiles[k]
		var remap := {}
		var vertices := PackedInt32Array()
		var local := PackedInt32Array()
		for t in tile.ids:
			for j in range(t*3,t*3+3):
				var i := indices[j]
				if not remap.has(i):
					remap[i] = vertices.size()
					vertices.append(i)
				local.append(remap[i])
		tile.vertices = vertices
		tile.local = local
		_publish(k)
	template.merge({"rest":rest,"indices":indices,"incident":incident,"tile_of":tile_of,
		"normals":normals.duplicate(),"colors":colors.duplicate(),"areas":areas,"mass":original,"tiles":[],"limited":limited})
	for tile in tiles:
		template.tiles.append({"mesh":tile.node.mesh,"ids":tile.ids,"bounds":tile.bounds,"vertices":tile.vertices,"local":tile.local})


func _node(parent: Node3D) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.material_override = paint
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(node)
	return node


# Bisect long edges consistently on both sides. If refinement exceeds
# the work budget, keep the original conforming mesh instead of a partial split.
func _refine(tri: PackedInt32Array) -> void:
	var mid := {}
	var pending := Array(tri)
	var count := tri.size()/3
	var initial := rest.size()
	while pending:
		var c: int = pending.pop_back()
		var b: int = pending.pop_back()
		var a: int = pending.pop_back()
		var ab := rest[a].distance_squared_to(rest[b])
		var bc := rest[b].distance_squared_to(rest[c])
		var ca := rest[c].distance_squared_to(rest[a])
		if maxf(ab,maxf(bc,ca))<=EDGE*EDGE:
			indices.append(a)
			indices.append(b)
			indices.append(c)
			continue
		count += 1
		if count>MAX_CELLS:
			limited = true
			rest.resize(initial)
			indices = tri.duplicate()
			return
		if bc>ab and bc>=ca:
			var tmp := a
			a = b
			b = c
			c = tmp
		elif ca>ab:
			var tmp := c
			c = b
			b = a
			a = tmp
		var edge := Vector2i(mini(a,b),maxi(a,b))
		if not mid.has(edge):
			mid[edge] = rest.size()
			rest.append((rest[a]+rest[b])*0.5)
		var i: int = mid[edge]
		pending.append_array([a,i,c,i,b,c])


func _refresh(i: int) -> void:
	var n := Vector3.ZERO
	var edge := 0.0
	for t in incident[i]:
		if live[t]:
			var j: int = t*3
			var a := pos[indices[j]]
			n += (pos[indices[j+2]]-a).cross(pos[indices[j+1]]-a)
		else:
			edge = 1.0
	normals[i] = n.normalized()
	colors[i] = Color(minf(1,work[i]/material.tear),rest[i].distance_to(pos[i]),edge)


func _publish(k: int) -> void:
	var tile: Dictionary = tiles[k]
	var points := PackedVector3Array()
	var ns := PackedVector3Array()
	var tint := PackedColorArray()
	var ids := PackedInt32Array()
	var local: PackedInt32Array = tile.local
	var j := 0
	for t in tile.ids:
		if live[t]:
			ids.append(local[j])
			ids.append(local[j+1])
			ids.append(local[j+2])
		j += 3
	if not ids:
		tile.node.mesh = null
		return
	for i in tile.vertices:
		points.append(pos[i])
		ns.append(normals[i])
		tint.append(colors[i])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = points
	arrays[Mesh.ARRAY_NORMAL] = ns
	arrays[Mesh.ARRAY_INDEX] = ids
	arrays[Mesh.ARRAY_COLOR] = tint
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
	tile.node.mesh = mesh
	tile.bounds = mesh.get_aabb().grow(.001)


func hit(origin: Vector3,ray: Vector3,limit: float) -> Dictionary:
	var result := {}
	for tile in tiles:
		if not tile.node.mesh or tile.bounds.intersects_ray(origin,ray)==null:
			continue
		for t in tile.ids:
			if not live[t]:
				continue
			var j: int = t*3
			var p = Geometry3D.ray_intersects_triangle(origin,ray,pos[indices[j]],pos[indices[j+1]],pos[indices[j+2]])
			if p==null:
				continue
			var distance := origin.distance_to(p)
			if distance<limit:
				limit = distance
				result = {"point":p,"distance":distance,"triangle":t,"part":"outer"}
	return result


func nearest(point: Vector3) -> Dictionary:
	var result := {}
	var best := INF
	for t in live.size():
		if live[t]:
			var j := 3*t
			var p := (pos[indices[j]]+pos[indices[j+1]]+pos[indices[j+2]])/3
			var d := p.distance_squared_to(point)
			if d<best:
				best = d
				result = {"triangle":t,"point":p}
	return result


func _erase(t: int) -> void:
	live[t] = 0
	lost += 1
	mass = maxf(0,mass-areas[t]*thickness*material.density)


# Only walk surviving incident triangles on this side of the surface.
# A folded return panel inside the radius is not reached across an air gap.
func strike(h: Dictionary,ray: Vector3,energy: float,compact: bool) -> bool:
	var seed: int = h.get("triangle",-1)
	if seed<0 or seed>=live.size() or not live[seed] or energy<=0 or not is_finite(energy):
		return false
	var radius := .145 if compact else .262
	var q: float = energy/(PI*radius*radius*material.density*thickness)
	var before := lost
	var stack := [seed]
	var seen := {seed:true}
	var changed := {}
	var moved := {}
	var at: Vector3 = h.point
	while stack:
		var t: int = stack.pop_back()
		for j in range(t*3,t*3+3):
			var i := indices[j]
			if moved.has(i):
				continue
			var d := at.distance_squared_to(pos[i])/(radius*radius)
			if d>=1:
				continue
			moved[i] = true
			var excess := maxf(0,q*(1-d)*(1-d)-material.dent)
			if excess>0:
				work[i] += excess
				var travel: float = .047*material.flex*pow(excess/(material.bend-material.dent),.72)
				var offset := (pos[i]-rest[i]+ray*minf(.105,travel)).limit_length(material.travel_mm*.001)
				pos[i] = rest[i]+offset
				depth = maxf(depth,offset.length())
			for f in incident[i]:
				if live[f] and not seen.has(f):
					seen[f] = true
					stack.append(f)
				if live[f] and excess>0:
					changed[f] = true
	visited = seen.size()
	var refresh := {}
	for t in changed:
		var j: int = 3*t
		if (work[indices[j]]+work[indices[j+1]]+work[indices[j+2]])/3.0>=material.tear:
			_erase(t)
		refresh[indices[j]] = true
		refresh[indices[j+1]] = true
		refresh[indices[j+2]] = true
	# Area-weighted normals are continuous across tile boundaries.
	for i in refresh:
		_refresh(i)
		for f in incident[i]:
			dirty[tile_of[f]] = true
	updated = dirty.size()
	if updated:
		for k in dirty:
			_publish(k)
		dirty.clear()
		bakes += 1
	last = "Пробоина" if lost>before else ("Вмятина" if updated else "Без остаточного прогиба")
	return true
