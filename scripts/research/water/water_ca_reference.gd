extends RefCounted
## Reference 3D voxel cellular automaton (Variant 1) for Stage 0 comparisons.
## Stores water volume in cubic voxels on a fixed lattice (no column intervals),
## transfers down and laterally in a two-phase symmetric update (order independent).
## Uses pressure-style stable-state relaxation including bounded upward propagation.

var cell := 1.0
var nx := 0
var ny := 0
var nz := 0
var origin := Vector3.ZERO

var open_mask := PackedByteArray()
var vol_m3 := PackedFloat64Array()
var cap_m3 := 1.0
var active_idx: Array[int] = []
var active_flag := PackedByteArray()
var tick_count := 0
var last_tick_ms := 0.0
var mean_tick_ms := 0.0
var last_active_cells := 0

func setup(field, min_pos: Vector3, size_m: Vector3, cell_size_m: float) -> void:
	cell = cell_size_m
	cap_m3 = cell * cell * cell
	origin = min_pos
	nx = maxi(1, int(round(size_m.x / cell)))
	ny = maxi(1, int(round(size_m.y / cell)))
	nz = maxi(1, int(round(size_m.z / cell)))
	var n := nx * ny * nz
	open_mask.resize(n)
	open_mask.fill(0)
	vol_m3.resize(n)
	vol_m3.fill(0.0)
	active_flag.resize(n)
	active_flag.fill(0)
	active_idx.clear()
	for iz in nz:
		for iy in ny:
			for ix in nx:
				var idx := _idx(ix, iy, iz)
				var p := origin + Vector3((float(ix) + 0.5) * cell, (float(iy) + 0.5) * cell, (float(iz) + 0.5) * cell)
				if field.open_distance(p) > 0.05:
					open_mask[idx] = 1
	# Nothing initially active until water is poured.
	tick_count = 0
	mean_tick_ms = 0.0

func _idx(ix: int, iy: int, iz: int) -> int:
	return ix + nx * (iy + ny * iz)

func cell_index_at(p: Vector3) -> int:
	var ix := int(floor((p.x - origin.x) / cell))
	var iy := int(floor((p.y - origin.y) / cell))
	var iz := int(floor((p.z - origin.z) / cell))
	if ix < 0 or ix >= nx or iy < 0 or iy >= ny or iz < 0 or iz >= nz:
		return -1
	return _idx(ix, iy, iz)

func pour_at(p: Vector3, volume_m3: float) -> void:
	var idx := cell_index_at(p)
	if idx < 0 or open_mask[idx] == 0:
		return
	vol_m3[idx] += volume_m3
	_wake(idx)
	# Wake vertical neighbours so multi-cell shafts start flowing.
	for d in 2:
		var n := _neighbour(idx, 0, -1, 0) if d == 0 else -1
		if n >= 0:
			_wake(n)

func fill_box_m3(box: AABB, volume_m3: float) -> void:
	# Fill uniformly over open voxels intersecting box, preserving exact requested volume (float64).
	var ids: Array[int] = []
	for iz in nz:
		for iy in ny:
			for ix in nx:
				var idx := _idx(ix, iy, iz)
				if open_mask[idx] == 0:
					continue
				var p := origin + Vector3((float(ix) + 0.5) * cell, (float(iy) + 0.5) * cell, (float(iz) + 0.5) * cell)
				if box.has_point(p):
					ids.append(idx)
	if ids.is_empty():
		return
	var each := volume_m3 / float(ids.size())
	for idx in ids:
		vol_m3[idx] = each
		_wake(idx)

func add_volume_in_box(box: AABB, volume_m3: float) -> void:
	var ids: Array[int] = []
	for iz in nz:
		for iy in ny:
			for ix in nx:
				var idx := _idx(ix, iy, iz)
				if open_mask[idx] == 0:
					continue
				var p := origin + Vector3((float(ix) + 0.5) * cell, (float(iy) + 0.5) * cell, (float(iz) + 0.5) * cell)
				if box.has_point(p):
					ids.append(idx)
	if ids.is_empty():
		return
	var each := volume_m3 / float(ids.size())
	for idx in ids:
		vol_m3[idx] += each
		_wake(idx)

func _wake(i: int) -> void:
	if active_flag[i] == 0:
		active_flag[i] = 1
		active_idx.append(i)

func _neighbour(idx: int, dx: int, dy: int, dz: int) -> int:
	var iz := idx / (nx * ny) # integer division
	var rem := idx % (nx * ny)
	var iy := rem / nx
	var ix := rem % nx
	ix += dx
	iy += dy
	iz += dz
	if ix < 0 or ix >= nx or iy < 0 or iy >= ny or iz < 0 or iz >= nz:
		return -1
	return _idx(ix, iy, iz)

# Analytical bottom-stable volume (Peterson/Haubrich cellular fluid stabilization).
func _stable_bottom(v_self: float, v_below: float) -> float:
	var total := v_self + v_below
	if total <= cap_m3:
		return total * 0.5
	return (total + cap_m3) * 0.5

func step(passes := 4) -> void:
	var t0 := Time.get_ticks_usec()
	var n := nx * ny * nz
	var work := vol_m3.duplicate()
	# Active wet-cell list only (no full-domain voxel scan per tick; new wet neighbours join incrementally).
	var wet_list := PackedInt32Array()
	active_flag.fill(0)
	for ai in active_idx:
		var idx_a := int(ai)
		if idx_a >= 0 and idx_a < n and open_mask[idx_a] != 0 and work[idx_a] > 1e-7 and active_flag[idx_a] == 0:
			active_flag[idx_a] = 1
			wet_list.append(idx_a)
	var offs4 := [1, -1, nx, -nx]
	var plane_stride := nx * ny
	for _pass in passes:
		var lim := wet_list.size()
		for a_i in lim:
			var a: int = int(wet_list[a_i])
			var va: float = work[a]
			if va <= 1e-7:
				continue
			# 1) Downward flow.
			if a % plane_stride >= nx:
				var b_down := a - nx
				if open_mask[b_down] != 0:
					var stable_v := _stable_bottom(va, work[b_down])
					var flow_down := maxf(0.0, va - stable_v)
					if flow_down > va * 0.5:
						flow_down = va * 0.5
					flow_down = minf(flow_down, maxf(0.0, cap_m3 - work[b_down]) + va)
					flow_down = minf(flow_down, va)
					if flow_down > 0.0:
						var f := minf(flow_down, va * 0.5)
						work[a] -= f
						if work[b_down] <= 1e-7 and active_flag[b_down] == 0 and f > 1e-7:
							active_flag[b_down] = 1
							wet_list.append(b_down)
						work[b_down] += f
						va = work[a]
			# 2) Lateral equalization (4 neighbours).
			var col_x := a % nx
			for d_i in 4:
				if d_i == 0 and col_x == nx - 1:
					continue
				if d_i == 1 and col_x == 0:
					continue
				if d_i == 2 and a >= n - nx:
					continue
				if d_i == 3 and a < nx:
					continue
				var b: int = a + int(offs4[d_i])
				if open_mask[b] == 0:
					continue
				var diff := (work[a] - work[b]) * 0.125
				if absf(diff) < 1e-9:
					continue
				var f_lat := clampf(diff, -work[b] * 0.25, work[a] * 0.25)
				work[a] -= f_lat
				if f_lat > 1e-7 and work[b] <= 1e-7 and active_flag[b] == 0:
					active_flag[b] = 1
					wet_list.append(b)
				work[b] += f_lat

	# Pressure surplus lift to cell above (communicating rise).
	for a2 in wet_list:
		if work[a2] <= 0.0:
			continue
		var up := a2 + nx
		if up >= n or open_mask[up] == 0:
			continue
		var pressure_excess := maxf(0.0, work[a2] - cap_m3 * 0.92)
		if pressure_excess > 0.0 and work[up] < cap_m3:
			var f_up := minf(pressure_excess * 0.25, maxf(0.0, cap_m3 - work[up]))
			work[a2] -= f_up
			if f_up > 1e-7 and work[up] > 1e-7 and active_flag[up] == 0:
				active_flag[up] = 1
				wet_list.append(up)
			work[up] += f_up

	vol_m3 = work
	var next_active: Array[int] = []
	active_flag.fill(0)
	for a3 in wet_list:
		if work[a3] > 1e-7 and active_flag[a3] == 0:
			active_flag[a3] = 1
			next_active.append(a3)
	active_idx = next_active
	last_active_cells = active_idx.size()
	last_tick_ms = float(Time.get_ticks_usec() - t0) * 0.001
	mean_tick_ms = mean_tick_ms * 0.9 + last_tick_ms * 0.1


func total_volume_m3() -> float:
	var s := 0.0
	for v in vol_m3:
		s += v
	return s

# Water height above bottom open cell in a column at local point x,z (1D column sum of fill fractions).
func column_fill_depth_m(x: float, z: float) -> float:
	var ix := int(floor((x - origin.x) / cell))
	var iz := int(floor((z - origin.z) / cell))
	if ix < 0 or ix >= nx or iz < 0 or iz >= nz:
		return 0.0
	var sum_frac := 0.0
	for iy in ny:
		var idx := _idx(ix, iy, iz)
		if open_mask[idx] != 0:
			sum_frac += clampf(vol_m3[idx] / cap_m3, 0.0, 2.0)
	return sum_frac * cell
