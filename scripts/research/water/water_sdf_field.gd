extends RefCounted
## Local SDF rock field for the Stage 0 water test range.
## Sign convention matches EarthField.distance: < 0 is solid rock, > 0 is open air.
## Primitives apply in insertion order on top of base_solid (union for solid, difference for subtract).
##
## Primitives flagged `hole = true` are plumbing openings in structural rock (e.g. floor drain shafts):
## they ARE included in `distance`/`open_distance` (rock mesh and vertical opening area probes), and
## excluded from `solid_distance`/`open_solid_distance` so vertical column interval boundaries keep
## slabs intact — a drain hole becomes a vertical hydraulic edge between two levels, not a merged slot.

const KIND_BOX := 0
const KIND_SPHERE := 1
const KIND_CYL_Y := 2

var base_solid := false
var _kind := PackedByteArray()
var _subtract := PackedByteArray()
var _centers := PackedVector3Array()
var _sizes := PackedVector3Array()
var _bmin := PackedVector3Array()
var _bmax := PackedVector3Array()
var _enabled := PackedByteArray()
var _is_hole := PackedByteArray()
var _prim_names := PackedStringArray()

var domain_min := Vector3(-20, -2, -20)
var domain_max := Vector3(20, 20, 20)

# Baked grids: _vals = raw CSG distance(p) (for rock Surface Nets); _solid_vals = open_solid_distance(p) (for interval scans).
var grid_step := 0.5
var grid_min := Vector3.ZERO
var _nx := 0
var _ny := 0
var _nz := 0
var _vals := PackedFloat32Array()
var _solid_vals := PackedFloat32Array()
var _baked := false
var _inv_grid_step := 2.0


func add_box(center: Vector3, size: Vector3, subtract := false, label := "", enabled := true, hole := false) -> int:
	_kind.append(KIND_BOX)
	_subtract.append(1 if subtract else 0)
	_centers.append(center)
	_sizes.append(size * 0.5)
	_bmin.append(center - size * 0.5)
	_bmax.append(center + size * 0.5)
	_enabled.append(1 if enabled else 0)
	_is_hole.append(1 if hole else 0)
	_prim_names.append(label)
	_baked = false
	return _centers.size() - 1


func add_sphere(center: Vector3, radius: float, subtract := true, label := "", enabled := true, hole := false) -> int:
	_kind.append(KIND_SPHERE)
	_subtract.append(1 if subtract else 0)
	_centers.append(center)
	_sizes.append(Vector3(radius, radius, radius))
	_bmin.append(center - Vector3(radius, radius, radius))
	_bmax.append(center + Vector3(radius, radius, radius))
	_enabled.append(1 if enabled else 0)
	_is_hole.append(1 if hole else 0)
	_prim_names.append(label)
	_baked = false
	return _centers.size() - 1


func add_cyl_y(center: Vector3, radius: float, height: float, subtract := true, label := "", enabled := true, hole := false) -> int:
	_kind.append(KIND_CYL_Y)
	_subtract.append(1 if subtract else 0)
	_centers.append(center)
	_sizes.append(Vector3(radius, height * 0.5, radius))
	_bmin.append(center - Vector3(radius, height * 0.5, radius))
	_bmax.append(center + Vector3(radius, height * 0.5, radius))
	_enabled.append(1 if enabled else 0)
	_is_hole.append(1 if hole else 0)
	_prim_names.append(label)
	_baked = false
	return _centers.size() - 1


func update_box(index: int, center: Vector3, size: Vector3) -> void:
	if index < 0 or index >= _centers.size() or _kind[index] != KIND_BOX:
		return
	_centers[index] = center
	_sizes[index] = size * 0.5
	_bmin[index] = center - size * 0.5
	_bmax[index] = center + size * 0.5
	_baked = false


func set_enabled(index: int, value: bool) -> void:
	if index < 0 or index >= _enabled.size():
		return
	_enabled[index] = 1 if value else 0
	_baked = false


func is_enabled(index: int) -> bool:
	if index < 0 or index >= _enabled.size():
		return false
	return _enabled[index] != 0


func prim_count() -> int:
	return _centers.size()


func prim_name(index: int) -> String:
	return _prim_names[index]


static func _sd_box(p: Vector3, center: Vector3, half: Vector3) -> float:
	var qx: float = absf(p.x - center.x) - half.x
	var qy: float = absf(p.y - center.y) - half.y
	var qz: float = absf(p.z - center.z) - half.z
	var ox: float = maxf(qx, 0.0)
	var oy: float = maxf(qy, 0.0)
	var oz: float = maxf(qz, 0.0)
	return sqrt(ox * ox + oy * oy + oz * oz) + minf(maxf(qx, maxf(qy, qz)), 0.0)


func _prim_sd(i: int, p: Vector3) -> float:
	var c: Vector3 = _centers[i]
	var s: Vector3 = _sizes[i]
	match _kind[i]:
		KIND_BOX:
			return _sd_box(p, c, s)
		KIND_SPHERE:
			return p.distance_to(c) - s.x
		KIND_CYL_Y:
			var dxz: float = sqrt((p.x - c.x) * (p.x - c.x) + (p.z - c.z) * (p.z - c.z)) - s.x
			var dy2: float = absf(p.y - c.y) - s.y
			var ox2: float = maxf(dxz, 0.0)
			var oy2: float = maxf(dy2, 0.0)
			return sqrt(ox2 * ox2 + oy2 * oy2) + minf(maxf(dxz, dy2), 0.0)
	return 1e9


func _distance_filtered(p: Vector3, skip_holes: bool) -> float:
	var d: float = -1e9 if base_solid else 1e9
	for i in _centers.size():
		if _enabled[i] == 0:
			continue
		if skip_holes and _is_hole[i] != 0:
			continue
		var bm: Vector3 = _bmin[i]
		var bx: Vector3 = _bmax[i]
		var in_aabb: bool = p.x >= bm.x and p.x <= bx.x and p.y >= bm.y and p.y <= bx.y and p.z >= bm.z and p.z <= bx.z
		if not in_aabb and _subtract[i] == 0 and d <= 0.0:
			continue # Outside solid box is >= 0; inside rock already d < 0 -> min unchanged.
		var sd := _prim_sd(i, p)
		if _subtract[i] != 0:
			d = maxf(d, -sd)
		else:
			d = minf(d, sd)
	return d


func distance(p: Vector3) -> float:
	return _distance_filtered(p, false)


func solid_distance(p: Vector3) -> float:
	return _distance_filtered(p, true)


func _domain_bound_d(p: Vector3) -> float:
	var bx: float = minf(p.x - domain_min.x, domain_max.x - p.x)
	var bz: float = minf(p.z - domain_min.z, domain_max.z - p.z)
	var by: float = p.y - domain_min.y
	return minf(bx, minf(by, bz))


# Positive = open air inside test domain bounds, negative = rock or outside side/floor bounds.
# Top is open sky (no artificial glass lid above domain_max.y).
func open_distance(p: Vector3) -> float:
	var bound_d := _domain_bound_d(p)
	if bound_d < 0.0:
		return bound_d
	return minf(distance(p), bound_d)


func open_solid_distance(p: Vector3) -> float:
	var bound_d := _domain_bound_d(p)
	if bound_d < 0.0:
		return bound_d
	return minf(solid_distance(p), bound_d)


func bake_grid(step := 0.5) -> void:
	grid_step = step
	_inv_grid_step = 1.0 / step
	var pad := step * 3.0
	grid_min = domain_min - Vector3(pad, pad, pad)
	var gmax := domain_max + Vector3(pad, pad, pad)
	_nx = maxi(2, int(ceil((gmax.x - grid_min.x) / step)) + 1)
	_ny = maxi(2, int(ceil((gmax.y - grid_min.y) / step)) + 1)
	_nz = maxi(2, int(ceil((gmax.z - grid_min.z) / step)) + 1)
	var total := _nx * _ny * _nz
	_vals.resize(total)
	_solid_vals.resize(total)
	var has_holes := false
	for h in _is_hole:
		if int(h) != 0:
			has_holes = true
			break
	var idx := 0
	for iz in _nz:
		var pz := grid_min.z + float(iz) * step
		for iy in _ny:
			var py := grid_min.y + float(iy) * step
			for ix in _nx:
				var p := Vector3(grid_min.x + float(ix) * step, py, pz)
				var d_raw := distance(p)
				_vals[idx] = d_raw
				if has_holes:
					_solid_vals[idx] = open_solid_distance(p)
				else:
					_solid_vals[idx] = minf(d_raw, _domain_bound_d(p))
				idx += 1
	_baked = true


func baked_value(ix: int, iy: int, iz: int) -> float:
	var x: int = clampi(ix, 0, _nx - 1)
	var y: int = clampi(iy, 0, _ny - 1)
	var z: int = clampi(iz, 0, _nz - 1)
	return _vals[x + _nx * (y + _ny * z)]


func _sample_vals(vals: PackedFloat32Array, p: Vector3) -> float:
	if not _baked:
		return 0.0
	var gx := (p.x - grid_min.x) / grid_step
	var gy := (p.y - grid_min.y) / grid_step
	var gz := (p.z - grid_min.z) / grid_step
	var ix := int(floor(gx))
	var iy := int(floor(gy))
	var iz := int(floor(gz))
	if ix < 0 or iy < 0 or iz < 0 or ix >= _nx - 1 or iy >= _ny - 1 or iz >= _nz - 1:
		return 0.0 # Caller falls back when outside baked grid.
	var fx := gx - float(ix)
	var fy := gy - float(iy)
	var fz := gz - float(iz)
	var i0 := ix + _nx * (iy + _ny * iz)
	var i1 := i0 + 1
	var i2 := i0 + _nx
	var i3 := i2 + 1
	var i4 := i0 + _nx * _ny
	var i5 := i4 + 1
	var i6 := i4 + _nx
	var i7 := i6 + 1
	var v00 := float(vals[i0]) * (1.0 - fx) + float(vals[i1]) * fx
	var v01 := float(vals[i2]) * (1.0 - fx) + float(vals[i3]) * fx
	var v10 := float(vals[i4]) * (1.0 - fx) + float(vals[i5]) * fx
	var v11 := float(vals[i6]) * (1.0 - fx) + float(vals[i7]) * fx
	var v0 := v00 * (1.0 - fy) + v01 * fy
	var v1 := v10 * (1.0 - fy) + v11 * fy
	return v0 * (1.0 - fz) + v1 * fz


func baked_open_distance(p: Vector3) -> float:
	if not _baked:
		return open_distance(p)
	var gx := (p.x - grid_min.x) * _inv_grid_step
	if gx < 0.0 or gx >= float(_nx - 1):
		return open_distance(p)
	var gy := (p.y - grid_min.y) * _inv_grid_step
	if gy < 0.0 or gy >= float(_ny - 1):
		return open_distance(p)
	var gz := (p.z - grid_min.z) * _inv_grid_step
	if gz < 0.0 or gz >= float(_nz - 1):
		return open_distance(p)
	var ix := int(gx)
	var iy := int(gy)
	var iz := int(gz)
	var fx := gx - float(ix)
	var fy := gy - float(iy)
	var fz := gz - float(iz)
	var i0 := ix + _nx * (iy + _ny * iz)
	var i2 := i0 + _nx
	var i4 := i0 + _nx * _ny
	var i6 := i4 + _nx
	var v00 := float(_vals[i0]) + (float(_vals[i0 + 1]) - float(_vals[i0])) * fx
	var v01 := float(_vals[i2]) + (float(_vals[i2 + 1]) - float(_vals[i2])) * fx
	var v10 := float(_vals[i4]) + (float(_vals[i4 + 1]) - float(_vals[i4])) * fx
	var v11 := float(_vals[i6]) + (float(_vals[i6 + 1]) - float(_vals[i6])) * fx
	var v0 := v00 + (v01 - v00) * fy
	var v1 := v10 + (v11 - v10) * fy
	var d := v0 + (v1 - v0) * fz
	var bx := minf(p.x - domain_min.x, domain_max.x - p.x)
	var by := p.y - domain_min.y
	if by < bx:
		bx = by
	var bz := minf(p.z - domain_min.z, domain_max.z - p.z)
	if bz < bx:
		bx = bz
	return minf(d, bx)


func baked_solid_open_distance(p: Vector3) -> float:
	if not _baked:
		return open_solid_distance(p)
	var gx := (p.x - grid_min.x) * _inv_grid_step
	if gx < 0.0 or gx >= float(_nx - 1):
		return open_solid_distance(p)
	var gy := (p.y - grid_min.y) * _inv_grid_step
	if gy < 0.0 or gy >= float(_ny - 1):
		return open_solid_distance(p)
	var gz := (p.z - grid_min.z) * _inv_grid_step
	if gz < 0.0 or gz >= float(_nz - 1):
		return open_solid_distance(p)
	var ix := int(gx)
	var iy := int(gy)
	var iz := int(gz)
	var fx := gx - float(ix)
	var fy := gy - float(iy)
	var fz := gz - float(iz)
	var i0 := ix + _nx * (iy + _ny * iz)
	var i2 := i0 + _nx
	var i4 := i0 + _nx * _ny
	var i6 := i4 + _nx
	var v00 := float(_solid_vals[i0]) + (float(_solid_vals[i0 + 1]) - float(_solid_vals[i0])) * fx
	var v01 := float(_solid_vals[i2]) + (float(_solid_vals[i2 + 1]) - float(_solid_vals[i2])) * fx
	var v10 := float(_solid_vals[i4]) + (float(_solid_vals[i4 + 1]) - float(_solid_vals[i4])) * fx
	var v11 := float(_solid_vals[i6]) + (float(_solid_vals[i6 + 1]) - float(_solid_vals[i6])) * fx
	var v0 := v00 + (v01 - v00) * fy
	var v1 := v10 + (v11 - v10) * fy
	return v0 + (v1 - v0) * fz


func build_rock_mesh() -> ArrayMesh:
	# Local mesh SDF grid with non-aligned sample phase (0.37*step) so thin walls/slabs never sit
	# exactly on grid nodes (SDF=0 degeneracy). Includes floor plane at domain_min.y.
	# Does not touch baked topology arrays (_vals / _solid_vals) used by IntervalGrid.
	var step: float = maxf(0.1, grid_step)
	var phase: Vector3 = Vector3(0.37, 0.37, 0.37) * step
	var pad: Vector3 = Vector3(4.5, 4.5, 4.5) * step
	var m_origin: Vector3 = domain_min - pad + phase
	var m_max: Vector3 = Vector3(domain_max.x, maxf(domain_max.y, 14.0), domain_max.z) + pad
	var mnx: int = maxi(2, int(ceil((m_max.x - m_origin.x) / step)) + 1)
	var mny: int = maxi(2, int(ceil((m_max.y - m_origin.y) / step)) + 1)
	var mnz: int = maxi(2, int(ceil((m_max.z - m_origin.z) / step)) + 1)
	var total: int = mnx * mny * mnz
	var vals := PackedFloat64Array()
	vals.resize(total)
	var idx: int = 0
	var inv_s: float = 1.0 / step
	for iz in mnz:
		var pz: float = m_origin.z + float(iz) * step
		for iy in mny:
			var py: float = m_origin.y + float(iy) * step
			for ix in mnx:
				var p := Vector3(m_origin.x + float(ix) * step, py, pz)
				# Floor at domain_min.y included even if no explicit floor primitive; side bounds remain open.
				vals[idx] = minf(distance(p), py - domain_min.y)
				idx += 1

	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()
	var corners := [
		Vector3i(0, 0, 0), Vector3i(1, 0, 0), Vector3i(0, 1, 0), Vector3i(1, 1, 0),
		Vector3i(0, 0, 1), Vector3i(1, 0, 1), Vector3i(0, 1, 1), Vector3i(1, 1, 1)]
	var edges := [
		Vector2i(0, 1), Vector2i(2, 3), Vector2i(4, 5), Vector2i(6, 7),
		Vector2i(0, 2), Vector2i(1, 3), Vector2i(4, 6), Vector2i(5, 7),
		Vector2i(0, 4), Vector2i(1, 5), Vector2i(2, 6), Vector2i(3, 7)]
	var stride_y := mnx
	var stride_z := mnx * mny
	var cell_vertex := PackedInt32Array()
	cell_vertex.resize((mnx - 1) * (mny - 1) * (mnz - 1))
	cell_vertex.fill(-1)
	var cell_stride_y := mnx - 1
	var cell_stride_z := (mnx - 1) * (mny - 1)

	for cz in range(mnz - 1):
		for cy in range(mny - 1):
			for cx in range(mnx - 1):
				var base: int = cx + stride_y * cy + stride_z * cz
				var v0: float = vals[base]
				var inside0: bool = v0 < 0.0
				var vals8 := PackedFloat64Array()
				vals8.resize(8)
				vals8[0] = v0
				for k in range(1, 8):
					vals8[k] = vals[base + corners[k].x + stride_y * corners[k].y + stride_z * corners[k].z]
				var all_same := true
				for k in range(1, 8):
					if (vals8[k] < 0.0) != inside0:
						all_same = false
						break
				if all_same:
					continue
				var sum := Vector3.ZERO
				var count := 0
				for e in edges:
					var a: int = e.x
					var b: int = e.y
					if (vals8[a] < 0.0) == (vals8[b] < 0.0):
						continue
					var va: float = vals8[a]
					var vb: float = vals8[b]
					var t: float = va / (va - vb)
					sum += Vector3(corners[a]).lerp(Vector3(corners[b]), t)
					count += 1
				if count == 0:
					continue
				var pos: Vector3 = m_origin + (Vector3(float(cx), float(cy), float(cz)) + sum / float(count)) * step
				var cx1 := mini(cx + 1, mnx - 1)
				var cy1 := mini(cy + 1, mny - 1)
				var cz1 := mini(cz + 1, mnz - 1)
				var cx0 := maxi(cx - 1, 0)
				var cy0 := maxi(cy - 1, 0)
				var cz0 := maxi(cz - 1, 0)
				var gx: float = (vals[cx1 + stride_y * cy + stride_z * cz] - vals[cx0 + stride_y * cy + stride_z * cz]) * 0.5 * inv_s
				var gy: float = (vals[cx + stride_y * cy1 + stride_z * cz] - vals[cx + stride_y * cy0 + stride_z * cz]) * 0.5 * inv_s
				var gz: float = (vals[cx + stride_y * cy + stride_z * cz1] - vals[cx + stride_y * cy + stride_z * cz0]) * 0.5 * inv_s
				var n := Vector3(gx, gy, gz)
				if n.length_squared() < 1e-10:
					n = Vector3.UP
				else:
					n = n.normalized()
				var shade: float = clampf(0.52 + 0.018 * pos.y + 0.06 * sin(pos.x * 1.7 + pos.z * 1.3), 0.30, 0.84)
				if n.y > 0.7:
					shade = minf(0.88, shade + 0.12) # Brighter tops for clear floor / arch readability.
				var tint := Color(shade * 1.0, shade * 0.92, shade * 0.80, 1.0)
				if n.y < -0.3:
					tint = tint.darkened(0.22)
				cell_vertex[cx + cell_stride_y * cy + cell_stride_z * cz] = vertices.size()
				vertices.append(pos)
				normals.append(n)
				colors.append(tint)

	for cz in range(mnz - 1):
		for cy in range(mny - 1):
			for cx in range(mnx - 1):
				for axis in 3:
					var q0 := Vector3i(cx, cy, cz)
					var q1 := q0 + (Vector3i(1, 0, 0) if axis == 0 else (Vector3i(0, 1, 0) if axis == 1 else Vector3i(0, 0, 1)))
					var v0: float = vals[q0.x + stride_y * q0.y + stride_z * q0.z]
					var v1: float = vals[q1.x + stride_y * q1.y + stride_z * q1.z]
					if (v0 < 0.0) == (v1 < 0.0):
						continue
					var u_axis: int = (axis + 1) % 3
					var v_axis: int = (axis + 2) % 3
					var u_off := Vector3i.ZERO
					var v_off := Vector3i.ZERO
					if u_axis == 0: u_off = Vector3i(1, 0, 0)
					elif u_axis == 1: u_off = Vector3i(0, 1, 0)
					else: u_off = Vector3i(0, 0, 1)
					if v_axis == 0: v_off = Vector3i(1, 0, 0)
					elif v_axis == 1: v_off = Vector3i(0, 1, 0)
					else: v_off = Vector3i(0, 0, 1)
					var i0 := _m_cell_idx(q0, mnx, mny, mnz, cell_stride_y, cell_stride_z)
					var i1 := _m_cell_idx(q0 - u_off, mnx, mny, mnz, cell_stride_y, cell_stride_z)
					var i2 := _m_cell_idx(q0 - u_off - v_off, mnx, mny, mnz, cell_stride_y, cell_stride_z)
					var i3 := _m_cell_idx(q0 - v_off, mnx, mny, mnz, cell_stride_y, cell_stride_z)
					if i0 < 0 or i1 < 0 or i2 < 0 or i3 < 0:
						continue
					var a: int = cell_vertex[i0]
					var b: int = cell_vertex[i1]
					var c: int = cell_vertex[i2]
					var d: int = cell_vertex[i3]
					if a < 0 or b < 0 or c < 0 or d < 0:
						continue
					_append_oriented_quad(indices, vertices, normals, a, b, c, d)

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	if not indices.is_empty():
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


func _m_cell_idx(c: Vector3i, nx: int, ny: int, nz: int, sy: int, sz: int) -> int:
	if c.x < 0 or c.y < 0 or c.z < 0 or c.x >= nx - 1 or c.y >= ny - 1 or c.z >= nz - 1:
		return -1
	return c.x + sy * c.y + sz * c.z


static func _append_oriented_quad(indices: PackedInt32Array, vertices: PackedVector3Array, normals: PackedVector3Array, a: int, b: int, c: int, d: int) -> void:
	var pa: Vector3 = vertices[a]
	var pb: Vector3 = vertices[b]
	var pc: Vector3 = vertices[c]
	var pd: Vector3 = vertices[d]
	var geo: Vector3 = (pb - pa).cross(pc - pa)
	if geo.length_squared() < 1e-14:
		geo = (pc - pb).cross(pd - pb)
	var avg_n: Vector3 = (normals[a] + normals[b] + normals[c] + normals[d]) * 0.25
	if geo.dot(avg_n) >= 0.0:
		indices.append_array(PackedInt32Array([a, b, c, a, c, d]))
	else:
		indices.append_array(PackedInt32Array([a, d, c, a, c, b]))
