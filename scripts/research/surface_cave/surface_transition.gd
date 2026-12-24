extends RefCounted
## Height patches are valid only over unedited, single-valued terrain.
## Their borders follow the very same face diagonals as the six tetrahedra.
const Field = preload("res://scripts/research/surface_cave/lab_earth_field.gd")
const STRIDE := 4 # 2 m between coarse corners
const SIDES := [Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT, Vector2i.UP]
var field: Field
var levels := {}


class Surface:
	var points := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()

	func add(p: Vector3, n: Vector3, tint: Color) -> int:
		points.append(p)
		normals.append(n)
		colors.append(tint)
		return points.size() - 1

	func triangle(a: int, b: int, c: int) -> void:
		indices.append(a)
		indices.append(b)
		indices.append(c)


func _init(source: Field) -> void:
	field = source


func _level(q: Vector2i) -> int:
	if not levels.has(q):
		var y := Field.CELLS.y - 1
		while y > 0 and field.value(Vector3i(q.x, y, q.y)) >= 0:
			y -= 1
		levels[q] = y
	return levels[q]


func _crossing(mesh: Surface, a: Vector3i, b: Vector3i) -> int:
	var u := field.value(a)
	var v := field.value(b)
	var t := -u / (v - u)
	var start := Field.ORIGIN + Vector3(a) * Field.STEP
	var end := Field.ORIGIN + Vector3(b) * Field.STEP
	var n := field.gradient(a).lerp(field.gradient(b), t).normalized()
	var id := field.material_at((a if u < 0 else b) * 2)
	return mesh.add(start.lerp(end, t), n, Field.Materials.TYPES[id].tint)


func _top(mesh: Surface, q: Vector2i) -> int:
	var a := Vector3i(q.x, _level(q), q.y)
	return _crossing(mesh, a, a + Vector3i.UP)


# The zero contour can cross horizontal edges too, e.g. when the two
# endpoint heights straddle a lattice plane. Retain every subdivision.
func _border(mesh: Surface, a: Vector2i, dir: Vector2i) -> Array[int]:
	var reverse := dir.x + dir.y < 0
	var start := a + dir * STRIDE if reverse else a
	var axis := -dir if reverse else dir
	var ids: Array[int] = []
	for i in STRIDE:
		var q := start + axis * i
		ids.append(_top(mesh, q))
		var lo := _level(q)
		var hi := _level(q + axis)
		var cuts: Array[int] = []
		for y in range(mini(lo, hi), maxi(lo, hi) + 1):
			var u := Vector3i(q.x, y, q.y)
			var v := u + Vector3i(axis.x, 0, axis.y)
			if (y <= lo) != (y <= hi):
				cuts.append(_crossing(mesh, u, v))
			if (y <= lo) != (y + 1 <= hi):
				cuts.append(_crossing(mesh, u, v + Vector3i.UP))
		# Clamped distances can make several intersections share a horizontal
		# coordinate on a cliff. Follow face connectivity in elevation order.
		if hi < lo:
			cuts.reverse()
		ids.append_array(cuts)
	ids.append(_top(mesh, start + axis * STRIDE))
	if reverse:
		ids.reverse()
	return ids


func patch(column: Vector2i) -> Surface:
	var mesh := Surface.new()
	var origin := column * Field.TILE
	for z in range(0, Field.TILE, STRIDE):
		for x in range(0, Field.TILE, STRIDE):
			var q := origin + Vector2i(x, z)
			var center := _top(mesh, q + Vector2i.ONE * (STRIDE / 2))
			for dir in SIDES:
				var end: Vector2i = q + dir * STRIDE
				var offset := q - origin
				if (dir.x and offset.y % Field.TILE == 0) or (dir.y and offset.x % Field.TILE == 0):
					var edge := _border(mesh, q, dir)
					for i in edge.size() - 1:
						mesh.triangle(center, edge[i], edge[i + 1])
				else:
					mesh.triangle(center, _top(mesh, q), _top(mesh, end))
				q = end
	return mesh


func horizon() -> Surface:
	var mesh := Surface.new()
	var count := Field.CELLS.x / STRIDE * 4
	var q := Vector2i(field.center.x / Field.STEP, field.center.z / Field.STEP)
	var rim: Array[int] = []
	for i in count:
		var dir: Vector2i = SIDES[i / (count / 4)]
		var edge := _border(mesh, q, dir)
		q += dir * STRIDE
		# A 2 m first ring joins each fine boundary polyline to one coarse edge.
		var outer: Array[int] = []
		for j in [edge.front(), edge.back()]:
			var p := field.center + (mesh.points[j] - field.center) * (1.0 + 2.0 / Field.HALF_WIDTH)
			p.y = field.ridge_height(p.x, p.z, field.earth_height(p.x, p.z))
			outer.append(mesh.add(p, Vector3.UP, Field.Materials.TYPES[Field.Materials.SOIL].tint))
		for k in edge.size() - 1:
			mesh.triangle(edge[k], outer[0], edge[k + 1])
		mesh.triangle(edge.back(), outer[0], outer[1])
		rim.append(outer[0])
	for ring in range(1, 17):
		var r := Field.HALF_WIDTH + 2.0 + 0.5 * ring * ring
		var next: Array[int] = []
		for i in count:
			var p := mesh.points[rim[i]] - field.center
			p *= r / maxf(absf(p.x), absf(p.z))
			p += field.center
			p.y = field.ridge_height(p.x, p.z, field.earth_height(p.x, p.z)) + smoothstep(Field.HALF_WIDTH + 2.0, 64.0, r) * (
				6.0 + 18.0 * field.noise.get_noise_2d(p.x * 0.12, p.z * 0.12)) * field.horizon_scale
			next.append(mesh.add(p, Vector3.UP, Field.Materials.TYPES[Field.Materials.SOIL].tint))
		for i in count:
			var j := (i + 1) % count
			mesh.triangle(rim[i], next[i], rim[j])
			mesh.triangle(rim[j], next[i], next[j])
		rim = next
	return mesh
