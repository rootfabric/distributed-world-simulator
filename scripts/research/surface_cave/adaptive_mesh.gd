extends RefCounted
## Surface nets. Each crossing belongs to the tile containing the lower
## endpoint. Its four vertices are defined by global lattice cells, so both
## sides of a tile boundary share positions even when rebuilt independently.
const Field = preload("res://scripts/research/surface_cave/earth_field.gd")
const AXES := [Vector3i.RIGHT, Vector3i.UP, Vector3i.BACK]
const CORNERS := [
	Vector3i(0,0,0),Vector3i(1,0,0),Vector3i(0,1,0),Vector3i(1,1,0),
	Vector3i(0,0,1),Vector3i(1,0,1),Vector3i(0,1,1),Vector3i(1,1,1)]
const EDGES := [[0,1],[2,3],[4,5],[6,7],[0,2],[1,3],[4,6],[5,7],[0,4],[1,5],[2,6],[3,7]]
var field: Field
var vertices := PackedVector3Array()
var normals := PackedVector3Array()
var colors := PackedColorArray()
var indices := PackedInt32Array()
var damage := PackedFloat32Array()
var depth := PackedFloat32Array()
var _index := {}
var _first: Vector3i


func _vertex(q: Vector3i, allow_coarse := true) -> int:
	if _index.has(q):
		return _index[q]
	# Collapse fine cells touching the lab onto the same dual vertex
	# as the coarse neighbour. Evaluate its original eight density samples.
	var step := 1
	var base := q
	if allow_coarse and field.coarse_join.size.x > 0. and field.coarse_join.has_point((Vector3(q)+Vector3.ONE*.5)*field.cell):
		step = 2
		base = Vector3i(q.x & ~1,q.y & ~1,q.z & ~1)
	var values := PackedFloat64Array()
	for offset in CORNERS:
		values.append(field.sample(base + offset*step))
	var sum := Vector3.ZERO
	var count := 0
	for pair in EDGES:
		var a: int = pair[0]
		var b: int = pair[1]
		if (values[a] < 0) == (values[b] < 0):
			continue
		sum += Vector3(CORNERS[a]).lerp(Vector3(CORNERS[b]), values[a] / (values[a] - values[b]))
		count += 1
	if count == 0:
		# A sub-cell feature with no crossing in the parent stays fine.
		return _vertex(q,false)
	var sub := Vector3(base-q) + sum * step / float(count)
	var p := (Vector3(q) + sub) * field.cell
	var n := Vector3.ZERO
	for i in 8:
		n += (Vector3(CORNERS[i]) * 2.0 - Vector3.ONE) * values[i]
	var id := vertices.size()
	_index[q] = id
	var local := (Vector3(q - _first) + sub) * field.cell
	var fracture := 0.0
	var material := ""
	var metres := maxf(0.0, -field.natural(p))
	if field.on_hill(p):
		var h = field.hill
		var best := INF
		var drop := 0.0
		for i in 8:
			var sample_id: Vector3i = q + CORNERS[i] + h.SHIFT
			drop += h.flex.get(sample_id,0.0)
			fracture = maxf(fracture,h.cracks.get(sample_id,0.0))
			if values[i] < 0 and absf(values[i]) < best:
				best = absf(values[i])
				material = h.material_at(sample_id)
		local.y -= drop / 8.0
		metres = maxf(metres,h.height_at(p.x,p.z)-p.y)
	damage.append(fracture)
	vertices.append(local)
	normals.append(n.normalized() if n.length_squared() > 1e-14 else (p - Field.CENTER).normalized())
	depth.append(metres)
	colors.append(Field.Materials.TYPES[field.surface_material(p, metres) if material.is_empty() else material].tint)
	return id


func build(source: Field, key: Vector3i) -> Dictionary:
	field = source
	var size := roundi(2.0 / field.cell)
	_first = key * size
	var lo := _first
	var hi := _first+Vector3i.ONE*size
	if field.lunar_chart != null and field.hill == null:
		lo = hi
		hi = _first
		for stroke: Vector4 in field.cuts[key]:
			var center := Vector3(stroke.x,stroke.y,stroke.z)
			var r := Vector3.ONE*(absf(stroke.w)+.54)
			lo = lo.min(Vector3i(((center-r)/field.cell).floor()))
			hi = hi.max(Vector3i(((center+r)/field.cell).ceil()))
		lo = lo.max(_first)
		hi = hi.min(_first+Vector3i.ONE*size)
	for z in range(lo.z,hi.z):
		for y in range(lo.y,hi.y):
			for x in range(lo.x,hi.x):
				var q := Vector3i(x,y,z)
				var inside := field.sample(q) < 0
				for i in 3:
					if inside == (field.sample(q + AXES[i]) < 0):
						continue
					var u: Vector3i = AXES[(i+1)%3]
					var v: Vector3i = AXES[(i+2)%3]
					var a := _vertex(q)
					var b := _vertex(q-u)
					var c := _vertex(q-u-v)
					var d := _vertex(q-v)
					indices.append_array(PackedInt32Array([a,d,c,a,c,b] if inside else [a,b,c,a,c,d]))
	return {"vertices":vertices, "normals":normals, "indices":indices, "colors":colors,
		"depth":depth, "damage":damage, "cuts":field.cuts.get(key,PackedVector4Array())}
