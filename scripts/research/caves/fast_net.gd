extends RefCounted
## Instance-based worker mesher with preallocated local buffers (no per-vertex
## Dictionary or shared-container accesses on worker threads).
## Geometry, normals and winding match scripts/research/surface_cave/adaptive_mesh.gd
## for the default Earth field (hill == null, coarse_join == 0, lunar_chart == null).

const AXES := [Vector3i.RIGHT, Vector3i.UP, Vector3i.BACK]
const CORNERS := [
	Vector3i(0, 0, 0), Vector3i(1, 0, 0), Vector3i(0, 1, 0), Vector3i(1, 1, 0),
	Vector3i(0, 0, 1), Vector3i(1, 0, 1), Vector3i(0, 1, 1), Vector3i(1, 1, 1)]
const EDGES := [[0, 1], [2, 3], [4, 5], [6, 7], [0, 2], [1, 3], [4, 6], [5, 7], [0, 4], [1, 5], [2, 6], [3, 7]]


class WorkerMesher:
	var grid_data := PackedFloat32Array()
	var gw := 0
	var gh := 0
	var gx0 := 0.0
	var gz0 := 0.0
	var gstep := 0.5
	var cell := 0.25
	var r_const := 1.0
	var soil_metres := 0.6
	var tint_soil := Color(0.31, 0.145, 0.061, 0.0)
	var tint_rock := Color(0.26, 0.20, 0.16, 0.5)
	var c_center := Vector3(0.0, -6371969.0, 0.0)

	var lat := PackedFloat64Array()
	var vmap := PackedInt32Array()
	var vals := PackedFloat64Array()
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()
	var depth := PackedFloat32Array()
	var damage := PackedFloat32Array()
	var cents := PackedVector3Array()

	var dim := 10
	var plane := 100
	var vdim := 11
	var vplane := 121
	var bfx := 0
	var bfy := 0
	var bfz := 0
	var size_cells := 8

	func setup_from_snapshot(snap: Dictionary) -> void:
		grid_data = snap["grid_data"]
		gw = int(snap["gw"])
		gh = int(snap["gh"])
		gx0 = float(snap["gx0"])
		gz0 = float(snap["gz0"])
		gstep = float(snap["gstep"])
		cell = float(snap["cell"])
		r_const = float(snap["r_const"])
		c_center = snap["c_center"]
		soil_metres = float(snap["soil_metres"])
		tint_soil = snap["tint_soil"]
		tint_rock = snap["tint_rock"]

	func setup_from_field(f) -> void:
		setup_from_snapshot({
			"grid_data": f.grid, "gw": f.grid_w, "gh": f.grid_h, "gx0": f.grid_x0, "gz0": f.grid_z0, "gstep": f.grid_step,
			"cell": f.cell, "r_const": f.RADIUS, "c_center": f.CENTER,
			"soil_metres": f._profiles.get("default", {}).get("metres", f.SOIL_DEPTH),
			"tint_soil": f.Materials.TYPES[f._profiles.get("default", {}).get("top", f.Materials.SOIL)].tint,
			"tint_rock": f.Materials.TYPES[f._profiles.get("default", {}).get("base", f.Materials.ROCK)].tint,
		})

	func natural_g(px: float, py: float, pz: float) -> float:
		if gw < 2 or gh < 2 or grid_data.size() < gw * gh or gstep <= 0.0:
			return 1e6
		var gx := (px - gx0) / gstep
		var gz := (pz - gz0) / gstep
		var ix := int(floor(gx))
		var iz := int(floor(gz))
		if ix < 0:
			ix = 0
		elif ix > gw - 2:
			ix = gw - 2
		if iz < 0:
			iz = 0
		elif iz > gh - 2:
			iz = gh - 2
		var fx := gx - float(ix)
		var fz := gz - float(iz)
		if fx < 0.0:
			fx = 0.0
		elif fx > 1.0:
			fx = 1.0
		if fz < 0.0:
			fz = 0.0
		elif fz > 1.0:
			fz = 1.0
		var i00 := iz * gw + ix
		if i00 < 0 or i00 + gw + 1 >= grid_data.size():
			return 1e6
		var h := lerpf(lerpf(grid_data[i00], grid_data[i00 + 1], fx), lerpf(grid_data[i00 + gw], grid_data[i00 + gw + 1], fx), fz)
		var dy := py + 6371969.0
		return sqrt(px * px + dy * dy + pz * pz) - 6371000.0 - h

	func build(key: Vector3i, stamps: PackedVector4Array) -> Dictionary:
		vertices.clear()
		normals.clear()
		colors.clear()
		indices.clear()
		depth.clear()
		cents.clear()
		cents.resize(stamps.size())
		for i in range(stamps.size()):
			var s := stamps[i]
			cents[i] = Vector3(s.x, s.y, s.z)

		size_cells = int(round(2.0 / cell))
		dim = size_cells + 2
		plane = dim * dim
		lat.resize(dim * dim * dim)
		bfx = key.x * size_cells
		bfy = key.y * size_cells
		bfz = key.z * size_cells
		var has_ball := false
		var min_bx := 999999
		var min_by := 999999
		var min_bz := 999999
		var max_bx := -999999
		var max_by := -999999
		var max_bz := -999999
		var r2 := r_const * r_const
		for lz in range(dim):
			var pz := float(bfz + lz - 1) * cell
			for ly in range(dim):
				var py := float(bfy + ly - 1) * cell
				var row_base := ly * dim + lz * plane
				for lx in range(dim):
					var px := float(bfx + lx - 1) * cell
					var v := natural_g(px, py, pz)
					var in_ball := false
					if v < r_const and not cents.is_empty():
						var nearest := INF
						for c: Vector3 in cents:
							var dx := px - c.x
							if dx * dx >= nearest:
								continue
							var dy := py - c.y
							if dy * dy >= nearest:
								continue
							var dz := pz - c.z
							var d2 := dx * dx + dy * dy + dz * dz
							if d2 < nearest:
								nearest = d2
								if nearest <= 0.0:
									break
						if nearest < r2:
							in_ball = true
						v = maxf(v, r_const - sqrt(nearest))
					if absf(v) < 0.00001:
						v = 0.00001
					lat[row_base + lx] = v
					if in_ball:
						has_ball = true
						var rx := lx - 1
						var ry := ly - 1
						var rz := lz - 1
						if rx < min_bx: min_bx = rx
						if ry < min_by: min_by = ry
						if rz < min_bz: min_bz = rz
						if rx > max_bx: max_bx = rx
						if ry > max_by: max_by = ry
						if rz > max_bz: max_bz = rz

		if not has_ball:
			damage.clear()
			return {"vertices": PackedVector3Array(), "normals": PackedVector3Array(), "indices": PackedInt32Array(), "colors": PackedColorArray(), "depth": PackedFloat32Array(), "damage": PackedFloat32Array(), "cuts": stamps}

		var m_cells := int(ceil(1.4 / cell))
		var x0 := maxi(0, min_bx - m_cells)
		var y0 := maxi(0, min_by - m_cells)
		var z0 := maxi(0, min_bz - m_cells)
		var x1 := mini(size_cells - 1, max_bx + m_cells)
		var y1 := mini(size_cells - 1, max_by + m_cells)
		var z1 := mini(size_cells - 1, max_bz + m_cells)

		vdim = dim + 1
		vplane = vdim * vdim
		vmap.resize(vdim * vdim * vdim)
		vmap.fill(-1)
		vals.resize(8)

		for z in range(z0, z1 + 1):
			var z_base := (z + 1) * plane
			for y in range(y0, y1 + 1):
				var yz_base := z_base + (y + 1) * dim
				for x in range(x0, x1 + 1):
					var inside: bool = lat[yz_base + (x + 1)] < 0.0
					# axis 0: X edge; u = UP, v = BACK (matches SurfaceNet AXES order)
					if inside != (lat[yz_base + (x + 2)] < 0.0):
						var a := vert(x, y, z)
						var b := vert(x, y - 1, z)
						var c := vert(x, y - 1, z - 1)
						var d := vert(x, y, z - 1)
						if inside:
							indices.append_array([a, d, c, a, c, b])
						else:
							indices.append_array([a, b, c, a, c, d])
					# axis 1: Y edge; u = BACK, v = RIGHT
					if inside != (lat[yz_base + dim + (x + 1)] < 0.0):
						var a2 := vert(x, y, z)
						var b2 := vert(x, y, z - 1)
						var c2 := vert(x - 1, y, z - 1)
						var d2 := vert(x - 1, y, z)
						if inside:
							indices.append_array([a2, d2, c2, a2, c2, b2])
						else:
							indices.append_array([a2, b2, c2, a2, c2, d2])
					# axis 2: Z edge; u = RIGHT, v = UP
					if inside != (lat[yz_base + plane + (x + 1)] < 0.0):
						var a3 := vert(x, y, z)
						var b3 := vert(x - 1, y, z)
						var c3 := vert(x - 1, y - 1, z)
						var d3 := vert(x, y - 1, z)
						if inside:
							indices.append_array([a3, d3, c3, a3, c3, b3])
						else:
							indices.append_array([a3, b3, c3, a3, c3, d3])

		damage.clear()
		damage.resize(vertices.size())
		return {"vertices": vertices.duplicate(), "normals": normals.duplicate(), "indices": indices.duplicate(), "colors": colors.duplicate(), "depth": depth.duplicate(), "damage": damage.duplicate(), "cuts": stamps}

	func vert(x: int, y: int, z: int) -> int:
		var vi := (x + 1) + (y + 1) * vdim + (z + 1) * vplane
		var existing := vmap[vi]
		if existing >= 0:
			return existing
		var qx := bfx + x
		var qy := bfy + y
		var qz := bfz + z
		vals[0] = lat[(x + 1) + (y + 1) * dim + (z + 1) * plane]
		vals[1] = lat[(x + 2) + (y + 1) * dim + (z + 1) * plane]
		vals[2] = lat[(x + 1) + (y + 2) * dim + (z + 1) * plane]
		vals[3] = lat[(x + 2) + (y + 2) * dim + (z + 1) * plane]
		vals[4] = lat[(x + 1) + (y + 1) * dim + (z + 2) * plane]
		vals[5] = lat[(x + 2) + (y + 1) * dim + (z + 2) * plane]
		vals[6] = lat[(x + 1) + (y + 2) * dim + (z + 2) * plane]
		vals[7] = lat[(x + 2) + (y + 2) * dim + (z + 2) * plane]

		var sum := Vector3.ZERO
		var count := 0
		for pair in EDGES:
			var a: int = pair[0]
			var b: int = pair[1]
			if (vals[a] < 0.0) == (vals[b] < 0.0):
				continue
			var t: float = vals[a] / (vals[a] - vals[b])
			var ca: Vector3i = CORNERS[a]
			var cb: Vector3i = CORNERS[b]
			sum += Vector3(ca.x + (cb.x - ca.x) * t, ca.y + (cb.y - ca.y) * t, ca.z + (cb.z - ca.z) * t)
			count += 1
		var sub := sum * 1.0 / float(count)
		var local := (Vector3(x, y, z) + sub) * cell
		var p := (Vector3(qx, qy, qz) + sub) * cell

		var n := Vector3.ZERO
		for i in 8:
			var off: Vector3i = CORNERS[i]
			n += (Vector3(off.x, off.y, off.z) * 2.0 - Vector3.ONE) * vals[i]
		var metres := maxf(0.0, -natural_g(p.x, p.y, p.z))

		var id := vertices.size()
		vmap[vi] = id
		vertices.append(local)
		normals.append(n.normalized() if n.length_squared() > 1e-14 else (p - c_center).normalized())
		depth.append(metres)
		colors.append(tint_soil if metres < soil_metres else tint_rock)
		return id
