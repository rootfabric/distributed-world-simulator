extends RefCounted
## Column/interval topology derived from a rock SDF field.
## Each column is sliced along local Y into free-air intervals (separated by rock slabs
## thicker than merge_gap). Each interval is a slot with band volume/area tables.
## Lateral edges connect slots in 4-neighbour columns through open boundary slices.
## Vertical edges connect stacked intervals in the same column through through-slab holes.

const KIND_LATERAL := 0
const KIND_VERTICAL := 1

var nx := 0
var nz := 0
var dx := 1.0
var origin_x := 0.0
var origin_z := 0.0
var y_min := 0.0
var y_max := 10.0

var col_first := PackedInt32Array()
var col_count := PackedInt32Array()

# Slot geometry and band tables.
var s_col := PackedInt32Array()
var s_bot := PackedFloat64Array()
var s_cap := PackedFloat64Array()
var s_band_start := PackedInt32Array()
var s_band_count := PackedInt32Array()
var s_band_h := PackedFloat64Array()
var s_cap_ml := PackedInt64Array()
var s_area_avg := PackedFloat64Array()
var s_pos := PackedVector3Array()

var band_cum_m3 := PackedFloat64Array()
var band_area_m2 := PackedFloat64Array()

# Edge topology.
var e_a := PackedInt32Array()
var e_b := PackedInt32Array()
var e_kind := PackedByteArray()
var e_area := PackedFloat64Array()
var e_z_ref := PackedFloat64Array()
var e_dir := PackedVector3Array()
var e_len_m := PackedFloat64Array()
var e_k_loss := PackedFloat64Array() # local friction / minor loss coefficient (dimensionless)
var e_open_ratio := PackedFloat64Array() # fraction of overlap area that is open (1.0 = wide open face)
var e_open_bas := PackedByteArray() # 1 = wide-open interior basin face at floor level (no sill), 0 = sill/restricted/opening

var e_slice_start := PackedInt32Array()
var e_slice_count := PackedInt32Array()
var e_slice_dz := PackedFloat64Array() # vertical height of each slice (metres)
var sl_z := PackedFloat64Array() # bottom elevation of slice (metres)
var sl_area := PackedFloat64Array() # open WIDTH of slice (metres); slice area = sl_area * dz

# Slot -> incident edges CSR adjacency.
var adj_start := PackedInt32Array()
var adj_edge := PackedInt32Array()

var build_ms := 0.0
var scan_ms := 0.0
var lateral_ms := 0.0
var vertical_ms := 0.0
var adj_ms := 0.0
var probe_evals := 0
var _b_raw := PackedFloat32Array()
var _b_solid := PackedFloat32Array()
var _b_nx := 0
var _b_ny := 0
var _b_nz := 0
var _b_ox := 0.0
var _b_oy := 0.0
var _b_oz := 0.0
var _b_inv := 1.0
var _b_dmin := Vector3.ZERO
var _b_dmax := Vector3.ZERO
var col_near_rock := PackedByteArray()

func build(field, cfg: Dictionary) -> void:
	var t0 := Time.get_ticks_usec()
	var t_scan := t0
	probe_evals = 0
	_b_raw = field._vals
	_b_solid = field._solid_vals
	_b_nx = int(field._nx)
	_b_ny = int(field._ny)
	_b_nz = int(field._nz)
	_b_ox = float(field.grid_min.x)
	_b_oy = float(field.grid_min.y)
	_b_oz = float(field.grid_min.z)
	_b_inv = 1.0 / float(field.grid_step)
	_b_dmin = field.domain_min
	_b_dmax = field.domain_max
	dx = float(cfg.get("dx", 1.0))
	origin_x = float(cfg.get("origin_x", field.domain_min.x))
	origin_z = float(cfg.get("origin_z", field.domain_min.z))
	nx = int(cfg.get("nx", maxi(1, int(floor((field.domain_max.x - origin_x) / dx)))))
	nz = int(cfg.get("nz", maxi(1, int(floor((field.domain_max.z - origin_z) / dx)))))
	y_min = float(cfg.get("y_min", field.domain_min.y))
	y_max = float(cfg.get("y_max", field.domain_max.y))
	var probe_step := float(cfg.get("probe_step", 0.2))
	var k_area := int(cfg.get("k_area", 4))
	var min_height := float(cfg.get("min_height", 0.18))
	var merge_gap := float(cfg.get("merge_gap", 0.06))
	var min_hole_area := float(cfg.get("min_hole_area", 0.01))
	var max_band_h := float(cfg.get("max_band_h", 0.15))
	var min_bands := int(cfg.get("min_bands", 16))
	var max_bands := int(cfg.get("max_bands", 96))

	# Precompute which columns have rock primitives overlapping their XZ footprint (interior open columns need no band probes).
	col_near_rock.resize(nx * nz)
	col_near_rock.fill(0)
	if field.base_solid:
		col_near_rock.fill(1)
	else:
		for pi in field._centers.size():
			if int(field._enabled[pi]) == 0 or int(field._subtract[pi]) != 0:
				continue
			var bmn: Vector3 = field._bmin[pi]
			var bmx: Vector3 = field._bmax[pi]
			# Skip rock below domain floor or far above y_max if completely outside vertical range.
			if bmx.y < y_min - 0.01 or bmn.y > y_max:
				# Still check later for bands? Vertical spans handled by scan; use overlap if within [y_min, y_max+2].
				if bmx.y < y_min - 0.01 or bmn.y > y_max + 4.0:
					continue
			var ix0 := maxi(0, int(floor((bmn.x - origin_x) / dx)) - 1)
			var ix1 := mini(nx - 1, int(floor((bmx.x - origin_x) / dx)) + 1)
			var iz0 := maxi(0, int(floor((bmn.z - origin_z) / dx)) - 1)
			var iz1 := mini(nz - 1, int(floor((bmx.z - origin_z) / dx)) + 1)
			for zz in range(iz0, iz1 + 1):
				for xx in range(ix0, ix1 + 1):
					col_near_rock[zz * nx + xx] = 1

	col_first.resize(nx * nz)
	col_count.resize(nx * nz)

	# Precompute sub-probe offsets inside one column.
	var sub_off := PackedFloat64Array()
	sub_off.resize(k_area)
	for i in k_area:
		sub_off[i] = (float(i) + 0.5) / float(k_area) * dx

	for iz in nz:
		for ix in nx:
			var ci := iz * nx + ix
			col_first[ci] = s_bot.size()
			col_count[ci] = 0
			var cx := origin_x + (float(ix) + 0.5) * dx
			var cz := origin_z + (float(iz) + 0.5) * dx
			# Vertical scan for free-air runs using cached SDF grid (exact analytic refinement at boundaries).
			var runs := []
			var in_run := false
			var run_start := 0.0
			var prev_y := y_min
			# Column fixed trilinear XZ weights (computed once per column, not per sample!).
			var cgx := (cx - _b_ox) * _b_inv
			var cgz := (cz - _b_oz) * _b_inv
			var cix := clampi(int(cgx), 0, _b_nx - 2)
			var ciz := clampi(int(cgz), 0, _b_nz - 2)
			var cfx := clampf(cgx - float(cix), 0.0, 1.0)
			var cfz := clampf(cgz - float(ciz), 0.0, 1.0)
			# Precompute horizontal bilinear weights at this XZ for each of the two Y-stacks of grid nodes.
			var cb0 := cix + _b_nx * _b_ny * ciz
			var cbz1 := _b_nx * _b_ny
			# Bilinear interpolation along XZ of 4 columns per vertical grid plane: precompute 4 base indices & weights.
			var bx00 := cb0
			var bx10 := cb0 + 1
			var bx01 := cb0 + cbz1
			var bx11 := cb0 + cbz1 + 1
			var w00 := (1.0 - cfx) * (1.0 - cfz)
			var w10 := cfx * (1.0 - cfz)
			var w01 := (1.0 - cfx) * cfz
			var w11 := cfx * cfz
			var row_step := _b_nx
			var cg_y0 := (y_min - _b_oy) * _b_inv
			var cyi := clampi(int(cg_y0), 0, _b_ny - 2)
			var p0_off := cyi * row_step
			var s_00 := _b_solid[bx00 + p0_off]
			var s_10 := _b_solid[bx10 + p0_off]
			var s_01 := _b_solid[bx01 + p0_off]
			var s_11 := _b_solid[bx11 + p0_off]
			var v0 := (s_00 + (s_10 - s_00) * cfx) * (1.0 - cfz) + (s_01 + (s_11 - s_01) * cfx) * cfz
			var prev_d := v0 + ((_b_solid[bx00 + p0_off + row_step] + (_b_solid[bx10 + p0_off + row_step] - _b_solid[bx00 + p0_off + row_step]) * cfx) * (1.0 - cfz) + (_b_solid[bx01 + p0_off + row_step] + (_b_solid[bx11 + p0_off + row_step] - _b_solid[bx01 + p0_off + row_step]) * cfx) * cfz - v0) * clampf(cg_y0 - float(cyi), 0.0, 1.0)
			var prev_open: bool = prev_d > 0.0
			if prev_open:
				in_run = true
				run_start = y_min
			var steps := maxi(1, int(ceil((y_max - y_min) / probe_step)))
			var inv_layer_h := 0.0
			var cur_layer_f := cg_y0
			for s in range(1, steps + 1):
				var y := minf(y_max, y_min + float(s) * (y_max - y_min) / float(steps))
				var gyf := (y - _b_oy) * _b_inv
				var lyi := int(gyf)
				if lyi < 0:
					lyi = 0
				elif lyi >= _b_ny - 1:
					lyi = _b_ny - 2
				var off_l := lyi * row_step
				var fy_l := clampf(gyf - float(lyi), 0.0, 1.0)
				var a00 := _b_solid[bx00 + off_l]
				var a10 := _b_solid[bx10 + off_l]
				var a01 := _b_solid[bx01 + off_l]
				var a11 := _b_solid[bx11 + off_l]
				var b00 := _b_solid[bx00 + off_l + row_step]
				var b10 := _b_solid[bx10 + off_l + row_step]
				var b01 := _b_solid[bx01 + off_l + row_step]
				var b11 := _b_solid[bx11 + off_l + row_step]
				var yd := ((a00 + (a10 - a00) * cfx) * (1.0 - cfz) + (a01 + (a11 - a01) * cfx) * cfz) * (1.0 - fy_l) + ((b00 + (b10 - b00) * cfx) * (1.0 - cfz) + (b01 + (b11 - b01) * cfx) * cfz) * fy_l
				var is_open: bool = yd > 0.0
				probe_evals += 1
				if not in_run and is_open:
					# Refine crossing between prev_y and y using structural SDF.
					var lo := prev_y
					var hi := y
					for _b in 8:
						var mid := (lo + hi) * 0.5
						if field.open_solid_distance(Vector3(cx, mid, cz)) > 0.0:
							hi = mid
						else:
							lo = mid
					run_start = hi
					in_run = true
				elif in_run and not is_open:
					var lo2 := prev_y
					var hi2 := y
					for _b in 8:
						var mid2 := (lo2 + hi2) * 0.5
						if field.open_solid_distance(Vector3(cx, mid2, cz)) > 0.0:
							lo2 = mid2
						else:
							hi2 = mid2
					runs.append([run_start, lo2])
					in_run = false
				prev_y = y
				prev_open = is_open
			if in_run:
				runs.append([run_start, y_max])

			# Merge micro-gaps (< merge_gap) so discretization slivers do not become rock walls.
			var merged := []
			for r in runs:
				var h: float = r[1] - r[0]
				if h < min_height:
					continue
				if not merged.is_empty() and float(r[0]) - float(merged[merged.size() - 1][1]) < merge_gap:
					merged[merged.size() - 1][1] = r[1]
				else:
					merged.append([r[0], r[1]])

			var first_slot := s_bot.size()
			col_first[ci] = first_slot
			for r in merged:
				_add_slot_for_column(ci, float(r[0]), float(r[1]), k_area, max_band_h, field, min_bands, max_bands)
			col_count[ci] = s_bot.size() - first_slot

	scan_ms = float(Time.get_ticks_usec() - t_scan) * 0.001
	var t_lat := Time.get_ticks_usec()
	_build_lateral_edges(field, k_area)
	lateral_ms = float(Time.get_ticks_usec() - t_lat) * 0.001
	var t_ver := Time.get_ticks_usec()
	_build_vertical_edges(field, k_area, min_hole_area)
	vertical_ms = float(Time.get_ticks_usec() - t_ver) * 0.001
	var t_adj := Time.get_ticks_usec()
	_build_adjacency()
	adj_ms = float(Time.get_ticks_usec() - t_adj) * 0.001
	build_ms = float(Time.get_ticks_usec() - t0) * 0.001

func _add_slot_for_column(ci: int, bot: float, cap: float, k_area: int, max_band_h: float, field, min_bands := 16, max_bands := 96) -> void:
	var slot_id := s_bot.size()
	s_col.append(ci)
	s_bot.append(bot)
	s_cap.append(cap)
	s_pos.append(Vector3(origin_x + (float(ci % nx) + 0.5) * dx, (bot + cap) * 0.5, origin_z + (float(ci / nx) + 0.5) * dx)) # ci / nx is integer column row
	var height := cap - bot
	var n_bands := clampi(int(ceil(height / max_band_h)), min_bands, max_bands)
	var band_h := height / float(n_bands)
	s_band_h.append(band_h)
	s_band_start.append(band_cum_m3.size())
	s_band_count.append(n_bands)

	var sub_off := PackedFloat64Array()
	sub_off.resize(k_area)
	for i in k_area:
		sub_off[i] = (float(i) + 0.5) / float(k_area) * dx
	var cx0 := origin_x + float(ci % nx) * dx
	var cz0 := origin_z + float(ci / nx) * dx
	var inv_cells := 1.0 / float(k_area * k_area)
	var full_area := dx * dx
	var clear_col := col_near_rock[ci] == 0
	var cum := 0.0
	var area_sum := 0.0
	if clear_col:
		for b2 in n_bands:
			band_area_m2.append(full_area)
			cum += full_area * band_h
			band_cum_m3.append(cum)
		s_cap_ml.append(int(round(cum * 1000000.0)))
		s_area_avg.append(full_area)
		return
	for b in n_bands:
		var y_mid := bot + (float(b) + 0.5) * band_h
		var open_cnt := 0
		for oz in k_area:
			var pz := cz0 + sub_off[oz]
			for ox in k_area:
				# Use trilinear cached grid for smooth speed; exact near rock boundaries.
				var px := cx0 + sub_off[ox]
				var d_band_gx := (px - _b_ox) * _b_inv
				var d_band_gy := (y_mid - _b_oy) * _b_inv
				var d_band_gz := (pz - _b_oz) * _b_inv
				var d_band_ix := int(d_band_gx)
				if d_band_ix < 0:
					d_band_ix = 0
				else:
					if d_band_ix >= _b_nx - 1:
						d_band_ix = _b_nx - 2
				var d_band_iy := int(d_band_gy)
				if d_band_iy < 0:
					d_band_iy = 0
				else:
					if d_band_iy >= _b_ny - 1:
						d_band_iy = _b_ny - 2
				var d_band_iz := int(d_band_gz)
				if d_band_iz < 0:
					d_band_iz = 0
				else:
					if d_band_iz >= _b_nz - 1:
						d_band_iz = _b_nz - 2
				var d_band_fx := clampf(d_band_gx - float(d_band_ix), 0.0, 1.0)
				var d_band_fy := clampf(d_band_gy - float(d_band_iy), 0.0, 1.0)
				var d_band_fz := clampf(d_band_gz - float(d_band_iz), 0.0, 1.0)
				var d_band_i0 := d_band_ix + _b_nx * (d_band_iy + _b_ny * d_band_iz)
				var d_band_i2 := d_band_i0 + _b_nx
				var d_band_i4 := d_band_i0 + _b_nx * _b_ny
				var d_band_i6 := d_band_i4 + _b_nx
				var d_band_a0 := float(_b_raw[d_band_i0])
				var d_band_v0 := d_band_a0 + (float(_b_raw[d_band_i0 + 1]) - d_band_a0) * d_band_fx
				var d_band_a2 := float(_b_raw[d_band_i2])
				var d_band_v1 := d_band_a2 + (float(_b_raw[d_band_i2 + 1]) - d_band_a2) * d_band_fx
				var d_band_a4 := float(_b_raw[d_band_i4])
				var d_band_u0 := d_band_a4 + (float(_b_raw[d_band_i4 + 1]) - d_band_a4) * d_band_fx
				var d_band_a6 := float(_b_raw[d_band_i6])
				var d_band_u1 := d_band_a6 + (float(_b_raw[d_band_i6 + 1]) - d_band_a6) * d_band_fx
				var d_band_z0 := d_band_v0 + (d_band_v1 - d_band_v0) * d_band_fy
				var d_band_z1 := d_band_u0 + (d_band_u1 - d_band_u0) * d_band_fy
				var d_band := d_band_z0 + (d_band_z1 - d_band_z0) * d_band_fz
				var bd := minf(minf(px - _b_dmin.x, _b_dmax.x - px), minf(minf(pz - _b_dmin.z, _b_dmax.z - pz), y_mid - _b_dmin.y))
				if bd < d_band:
					d_band = bd
				if d_band > 0.0:
					open_cnt += 1
		var area := float(open_cnt) * inv_cells * dx * dx
		area_sum += area
		cum += area * band_h
		band_area_m2.append(area)
		band_cum_m3.append(cum)
	s_cap_ml.append(int(round(cum * 1000000.0)))
	s_area_avg.append(area_sum / float(n_bands))

func _tri_packed_local(vals: PackedFloat32Array, px: float, py: float, pz: float) -> float:
	var gx := (px - _b_ox) * _b_inv
	var gy := (py - _b_oy) * _b_inv
	var gz := (pz - _b_oz) * _b_inv
	if gx < 0.0 or gy < 0.0 or gz < 0.0 or gx >= float(_b_nx - 1) or gy >= float(_b_ny - 1) or gz >= float(_b_nz - 1):
		return -999.0
	var ix := int(gx)
	var iy := int(gy)
	var iz := int(gz)
	var fx := gx - float(ix)
	var fy := gy - float(iy)
	var fz := gz - float(iz)
	var i0 := ix + _b_nx * (iy + _b_ny * iz)
	var i2 := i0 + _b_nx
	var i4 := i0 + _b_nx * _b_ny
	var i6 := i4 + _b_nx
	var a0 := vals[i0]
	var a2 := vals[i2]
	var a4 := vals[i4]
	var a6 := vals[i6]
	var v0 := a0 + (vals[i0 + 1] - a0) * fx
	var v1 := a2 + (vals[i2 + 1] - a2) * fx
	var w0 := v0 + ((a4 + (vals[i4 + 1] - a4) * fx) - v0) * fy
	var w1 := v1 + ((a6 + (vals[i6 + 1] - a6) * fx) - v1) * fy
	return w0 + (w1 - w0) * fz


func _build_lateral_edges(field, k_area: int) -> void:
	var l_width := clampi(k_area, 3, 4)
	var sub_u := PackedFloat64Array()
	sub_u.resize(l_width)
	for i in l_width:
		sub_u[i] = (float(i) + 0.5) / float(l_width) * dx

	for iz in nz:
		for ix in nx:
			var ci := iz * nx + ix
			for dir_mode in 2: # 0 -> +X neighbour, 1 -> +Z neighbour
				var nix := ix + (1 if dir_mode == 0 else 0)
				var niz := iz + (1 if dir_mode == 1 else 0)
				if nix >= nx or niz >= nz:
					continue
				var cn := niz * nx + nix
				var ca := col_first[ci]
				var cb := col_first[cn]
				var na := col_count[ci]
				var nb := col_count[cn]
				# Boundary face coordinates between columns.
				var face_x := origin_x + float(nix) * dx if dir_mode == 0 else origin_x + (float(ix) + 0.5) * dx
				var face_z := origin_z + (float(iz) + 0.5) * dx if dir_mode == 0 else origin_z + float(niz) * dx
				var dir_vec := Vector3(1, 0, 0) if dir_mode == 0 else Vector3(0, 0, 1)

				for ia in range(ca, ca + na):
					var bot_a := s_bot[ia]
					var cap_a := s_cap[ia]
					for ib in range(cb, cb + nb):
						var lo := maxf(bot_a, s_bot[ib])
						var hi := minf(cap_a, s_cap[ib])
						var span := hi - lo
						if span < 0.05:
							continue
						var m_z := clampi(int(ceil(span / 0.5)), 4, 10)
						var dz := span / float(m_z)
						var first_slice := sl_z.size()
						var total_area := 0.0
						var eps_in := dx * 0.2
						for mz in m_z:
							var z0 := lo + float(mz) * dz
							var zc := z0 + dz * 0.5
							var open_w := 0
							for u in l_width:
								var uu := sub_u[u] - dx * 0.5
								# Two probes slightly inside each neighbour column (avoids exact SDF=0 touching-CSG face plane!).
								var pax := (face_x - eps_in) if dir_mode == 0 else (face_x + uu)
								var paz := (face_z + uu) if dir_mode == 0 else (face_z - eps_in)
								var pbx := (face_x + eps_in) if dir_mode == 0 else (face_x + uu)
								var pbz := (face_z + uu) if dir_mode == 0 else (face_z + eps_in)
								var da: float = _tri_packed_local(_b_raw, pax, zc, paz)
								if da < -900.0:
									da = field.open_distance(Vector3(pax, zc, paz))
								var bd_a := minf(minf(pax - _b_dmin.x, _b_dmax.x - pax), minf(minf(paz - _b_dmin.z, _b_dmax.z - paz), zc - _b_dmin.y))
								if bd_a < da:
									da = bd_a
								var db: float = _tri_packed_local(_b_raw, pbx, zc, pbz)
								if db < -900.0:
									db = field.open_distance(Vector3(pbx, zc, pbz))
								var bd_b := minf(minf(pbx - _b_dmin.x, _b_dmax.x - pbx), minf(minf(pbz - _b_dmin.z, _b_dmax.z - pbz), zc - _b_dmin.y))
								if bd_b < db:
									db = bd_b
								if da > 0.0 and db > 0.0:
									open_w += 1
							var width_m := dx * float(open_w) / float(l_width)
							if width_m > 1e-4:
								sl_z.append(z0)
								sl_area.append(width_m)
								total_area += width_m * dz
						var n_slices := sl_z.size() - first_slice
						if n_slices <= 0 or total_area < 1e-4:
							continue
						e_a.append(ia)
						e_b.append(ib)
						e_kind.append(KIND_LATERAL)
						e_area.append(total_area)
						e_z_ref.append(lo)
						e_dir.append(dir_vec)
						e_len_m.append(dx)
						var d_h := 2.0 * sqrt(total_area / PI)
						e_k_loss.append(1.0 + 0.04 * dx / maxf(d_h, 0.05))
						e_open_ratio.append(clampf(total_area / maxf(0.01, span * dx), 0.0, 1.0))
						var open_frac := total_area / maxf(0.01, span * dx)
						var near_floor := lo <= minf(bot_a, s_bot[ib]) + 0.15
						e_open_bas.append(1 if (open_frac >= 0.65 and near_floor) else 0)
						e_slice_start.append(first_slice)
						e_slice_count.append(n_slices)
						e_slice_dz.append(dz)

func _build_vertical_edges(field, k_area: int, min_hole_area: float) -> void:
	var k := maxi(3, k_area)
	var sub := PackedFloat64Array()
	sub.resize(k)
	for i in k:
		sub[i] = (float(i) + 0.5) / float(k) * dx

	for ci in nx * nz:
		var first := col_first[ci]
		var count := col_count[ci]
		for s in range(first, first + count - 1):
			var upper := s + 1
			var cap_lo := s_cap[s]
			var bot_hi := s_bot[upper]
			var gap := bot_hi - cap_lo
			if gap <= 0.001:
				continue
			var cx0 := origin_x + float(ci % nx) * dx
			var cz0 := origin_z + float(ci / nx) * dx
			var clear := 0
			for oz in k:
				var pz := cz0 + sub[oz]
				for ox in k:
					var px := cx0 + sub[ox]
					var ok := true
					for t in [0.15, 0.5, 0.85]:
						var yy := cap_lo + gap * float(t)
						var d: float = field.open_distance(Vector3(px, yy, pz))
						if d <= 0.0:
							ok = false
							break
					if ok:
						clear += 1
			var hole_area := float(clear) / float(k * k) * dx * dx
			if hole_area < min_hole_area:
				continue
			e_a.append(s)
			e_b.append(upper)
			e_kind.append(KIND_VERTICAL)
			e_area.append(hole_area)
			e_z_ref.append(cap_lo) # Bottom elevation of hole in slab.
			e_dir.append(Vector3.UP)
			e_len_m.append(gap)
			var d_h := 2.0 * sqrt(hole_area / PI)
			e_k_loss.append(1.5 + 0.06 * gap / maxf(d_h, 0.05))
			e_open_ratio.append(0.0) # Vertical holes are always conduit openings, not open-basin faces.
			e_open_bas.append(0)
			e_slice_start.append(0)
			e_slice_count.append(0)
			e_slice_dz.append(0.0)

func _build_adjacency() -> void:
	var n_slots := s_bot.size()
	adj_start.resize(n_slots + 1)
	adj_start.fill(0)
	for e in e_a.size():
		adj_start[e_a[e]] += 1
		adj_start[e_b[e]] += 1
	var sum := 0
	for i in range(n_slots + 1):
		if i < n_slots:
			var deg := adj_start[i]
			adj_start[i] = sum
			sum += deg
		else:
			adj_start[i] = sum
	adj_edge.resize(sum)
	var cursor := adj_start.duplicate()
	for e in e_a.size():
		var a := e_a[e]
		var b := e_b[e]
		adj_edge[cursor[a]] = e
		cursor[a] += 1
		adj_edge[cursor[b]] = e
		cursor[b] += 1
	# Sort incident edge lists per slot ascending for deterministic iteration.
	for s in n_slots:
		var st := adj_start[s]
		var en := adj_start[s + 1]
		if en - st > 1:
			var slice := adj_edge.slice(st, en)
			slice.sort()
			for k in slice.size():
				adj_edge[st + k] = int(slice[k])

func column_at_point(p: Vector3) -> int:
	var ix := int(floor((p.x - origin_x) / dx))
	var iz := int(floor((p.z - origin_z) / dx))
	if ix < 0 or ix >= nx or iz < 0 or iz >= nz:
		return -1
	return iz * nx + ix

func column_center(ci: int) -> Vector3:
	return Vector3(origin_x + (float(ci % nx) + 0.5) * dx, 0.0, origin_z + (float(ci / nx) + 0.5) * dx)

# Find slot in column containing height y (or -1 if y is in solid slab / outside intervals).
func slot_in_column_at_y(ci: int, y: float) -> int:
	if ci < 0:
		return -1
	var first := col_first[ci]
	var count := col_count[ci]
	for i in range(first, first + count):
		if y >= s_bot[i] and y <= s_cap[i]:
			return i
	return -1

# Find best slot to receive water placed at point p (if p is above all intervals in column, use topmost interval;
# if below all, use bottommost; if inside a free interval, that one).
func receiver_slot_at_point(p: Vector3) -> int:
	var ci := column_at_point(p)
	if ci < 0:
		return -1
	var first := col_first[ci]
	var count := col_count[ci]
	if count == 0:
		return -1
	for i in range(first, first + count):
		if p.y >= s_bot[i] and p.y <= s_cap[i]:
			return i
	# Nearest interval by height.
	var best := first
	var best_dist := 1e18
	for i in range(first, first + count):
		var mid := (s_bot[i] + s_cap[i]) * 0.5
		var d := absf(mid - p.y)
		if d < best_dist:
			best_dist = d
			best = i
	return best

# --- Slot volume/level math (band tables) ---

func level_from_vol_ml(slot: int, vol_ml: int) -> float:
	var bot := s_bot[slot]
	var cap := s_cap[slot]
	var cap_ml := s_cap_ml[slot]
	if vol_ml <= 0 or cap_ml <= 0:
		return bot
	if vol_ml >= cap_ml:
		return cap
	var target_m3 := float(vol_ml) * 1e-6
	var st := s_band_start[slot]
	var n := s_band_count[slot]
	var bh := s_band_h[slot]
	# Binary search in cumulative band volumes (strictly increasing after filtering, non-decreasing here).
	var lo := 0
	var hi := n - 1
	while lo < hi:
		var mid := (lo + hi) >> 1
		if band_cum_m3[st + mid] < target_m3:
			lo = mid + 1
		else:
			hi = mid
	# lo is first band whose cumulative volume >= target.
	var prev_cum := 0.0
	if lo > 0:
		prev_cum = band_cum_m3[st + lo - 1]
	var frac := 0.0
	var band_vol := band_cum_m3[st + lo] - prev_cum
	if band_vol > 1e-12:
		frac = clampf((target_m3 - prev_cum) / band_vol, 0.0, 1.0)
	return bot + (float(lo) + frac) * bh

# Geometric volume in ml held below level_y in slot (float64 ml, exact for tables).
func volume_ml_up_to_level(slot: int, level_y: float) -> float:
	var bot := s_bot[slot]
	if level_y <= bot:
		return 0.0
	if level_y >= s_cap[slot]:
		return float(s_cap_ml[slot])
	var st := s_band_start[slot]
	var n := s_band_count[slot]
	var bh := s_band_h[slot]
	var idx_f := (level_y - bot) / bh
	var bi := int(floor(idx_f))
	if bi >= n:
		return float(s_cap_ml[slot])
	var prev_cum := 0.0
	if bi > 0:
		prev_cum = band_cum_m3[st + bi - 1]
	var frac := clampf(idx_f - float(bi), 0.0, 1.0)
	var band_v := band_cum_m3[st + bi] - prev_cum
	return (prev_cum + band_v * frac) * 1000000.0

# Effective dV/dh area at level (horizontal open area m²).
func area_at_level_m2(slot: int, level_y: float) -> float:
	var bot := s_bot[slot]
	if level_y <= bot:
		return maxf(s_area_avg[slot] * 0.25, 0.001)
	if level_y >= s_cap[slot]:
		return maxf(s_area_avg[slot] * 0.5, 0.001)
	var st := s_band_start[slot]
	var n := s_band_count[slot]
	var bh := s_band_h[slot]
	var bi := clampi(int(floor((level_y - bot) / bh)), 0, n - 1)
	return maxf(band_area_m2[st + bi], 0.0005)

func slot_volume_m3(slot: int, vol_ml: int) -> float:
	return float(vol_ml) * 1e-6
