extends RefCounted
## Large-lake hydraulic model: ONE macro basin reservoir + sparse bounded transient active patches.
##
## Performance rules enforced in hot loop (learned from live lag profile on 6,135 active cells):
## - macro_level_m() binary search is called AT MOST ONCE per tick in active batch, never per cell.
## - Hot loops read local typed PackedArray caches (floor_y, vol_patch), never allocate neighbor arrays.
## - Strict global budget of active local cells (max_active_local_total) and per-patch activation budget
##   (patch_max_new_cells). Beyond budget the poured water goes straight to macro O(1) with GPU ripple.
## - Fast non-overshooting relaxation + maximum cell age cap (max_cell_age_ticks): every cell is
##   guaranteed to return its remaining integer ml to macro reservoir and retire within bounded time.
##
## Conservation: every internal transfer is integer ml pairwise (sum macro_vol_ml + active_vol_sum_ml
## unchanged); external sources/sinks change both physical volume and ledger by identical integer ml.
## Therefore balance_error_ml() == 0 identically at every tick.

const HIST_BINS := 8192
const ML_PER_M3 := 1000000.0

var origin_x: float = 0.0
var origin_z: float = 0.0
var cell_m: float = 1.0
var nx: int = 0
var nz: int = 0
var area_m2: float = 1.0
var water_area0_m2: float = 0.0

var floor_y := PackedFloat32Array()
var shore_indices := PackedInt32Array()

var macro_vol_ml: int = 0
var active_vol_sum_ml: int = 0
var vol_patch := PackedInt64Array()
var age_ticks := PackedInt32Array()
var idle_ticks := PackedInt32Array()
var active_flag := PackedByteArray()
var active_list := PackedInt32Array()

var hist_floor_min: float = 0.0
var hist_floor_max: float = 1.0
var hist_bin_w: float = 0.001
var cum_vol_ml := PackedFloat64Array()
var cum_area_m2 := PackedFloat64Array()
var level_calib_offset_m: float = 0.0
var initial_level0_m: float = 0.0
var initial_macro_vol_ml: int = 0

var macro_inflow_m3s: float = 0.0
var _inflow_rem_ml: float = 0.0

# Tunable physics & budget parameters:
var tick_dt: float = 0.1
var shore_local_ceiling_m: float = 10.0
var patch_max_cells: int = 320 # max newly activated cells per single local patch pour/click
var max_active_local_total: int = 1200 # hard global ceiling of active local cells across whole lake
var max_cell_age_ticks: int = 70 # hard lifetime limit: cell retires to macro after <= 7 s simulated
var retire_level_tol_m: float = 0.005 # level diff tolerance 5 mm for natural sleep
var relax_to_macro_frac_per_tick: float = 0.32 # fraction of equilibrating volume exchanged per tick (max)
var lateral_exchange_frac_per_tick: float = 0.30 # local neighbor spreading gain per tick

# Stats & ledger:
var build_ms: float = 0.0
var tick_count: int = 0
var last_tick_ms: float = 0.0
var mean_tick_ms: float = 0.0
var mean_tick_count: int = 0
var max_active_seen: int = 0
var forced_age_retirements: int = 0
var budget_overflow_to_macro_ml: int = 0

var ledger_initial_ml: int = 0
var ledger_external_in_ml: int = 0
var ledger_external_out_ml: int = 0

var ripples: Array = []
var max_ripples: int = 16
var sim_time_s: float = 0.0
var dev_values := PackedFloat32Array()
var dev_dirty_any: bool = false
var last_level_for_patches: float = 0.0


func build_from_floor_array(floors: PackedFloat32Array, grid_nx: int, grid_nz: int, cell_size_m: float, org_x: float, org_z: float, level0_m: float, shore_depth_ref_m: float = 3.0) -> void:
	var t0: int = Time.get_ticks_usec()
	nx = grid_nx
	nz = grid_nz
	cell_m = cell_size_m
	area_m2 = cell_size_m * cell_size_m
	origin_x = org_x
	origin_z = org_z
	floor_y = floors

	var count: int = nx * nz
	vol_patch.resize(count)
	vol_patch.fill(0)
	age_ticks.resize(count)
	age_ticks.fill(0)
	idle_ticks.resize(count)
	idle_ticks.fill(0)
	active_flag.resize(count)
	active_flag.fill(0)
	dev_values.resize(count)
	dev_values.fill(0.0)
	shore_indices.clear()

	var fmin: float = 1e9
	var fmax: float = -1e9
	water_area0_m2 = 0.0
	for i in count:
		var fy: float = floor_y[i]
		if fy < fmin:
			fmin = fy
		if fy > fmax:
			fmax = fy
		var d0: float = level0_m - fy
		if d0 > 0.0:
			water_area0_m2 += area_m2
		if d0 > 0.05 and d0 <= shore_depth_ref_m:
			shore_indices.append(i)

	hist_floor_min = fmin
	hist_floor_max = maxf(fmax, fmin + 1.0)
	hist_bin_w = (hist_floor_max - hist_floor_min) / float(HIST_BINS)

	var bin_areas := PackedFloat64Array()
	bin_areas.resize(HIST_BINS)
	bin_areas.fill(0.0)
	for i in count:
		var b_idx: int = clampi(int((floor_y[i] - fmin) / hist_bin_w), 0, HIST_BINS - 1)
		bin_areas[b_idx] += area_m2

	cum_vol_ml.resize(HIST_BINS + 1)
	cum_area_m2.resize(HIST_BINS + 1)
	cum_vol_ml[0] = 0.0
	cum_area_m2[0] = 0.0
	var v_cur: float = 0.0
	var a_before: float = 0.0
	for b in HIST_BINS:
		var ab: float = bin_areas[b]
		v_cur += (a_before * hist_bin_w + ab * hist_bin_w * 0.5) * ML_PER_M3
		a_before += ab
		cum_vol_ml[b + 1] = v_cur
		cum_area_m2[b + 1] = a_before

	initial_level0_m = level0_m
	macro_vol_ml = _exact_basin_volume_ml(level0_m)
	initial_macro_vol_ml = macro_vol_ml
	active_vol_sum_ml = 0
	active_list.clear()
	level_calib_offset_m = 0.0
	level_calib_offset_m = level0_m - macro_level_m()
	last_level_for_patches = level0_m
	ledger_initial_ml = total_volume_ml()
	ledger_external_in_ml = 0
	ledger_external_out_ml = 0
	forced_age_retirements = 0
	budget_overflow_to_macro_ml = 0
	build_ms = float(Time.get_ticks_usec() - t0) * 0.001


func _exact_basin_volume_ml(level_m: float) -> int:
	var sum_ml: int = 0
	var fl: PackedFloat32Array = floor_y
	var a: float = area_m2 * ML_PER_M3
	for i in nx * nz:
		var d: float = level_m - float(fl[i])
		if d > 0.0:
			sum_ml += int(floor(d * a + 0.5))
	return sum_ml


func macro_level_m() -> float:
	if cum_vol_ml.size() != HIST_BINS + 1:
		return 0.0
	var target: float = clampf(float(macro_vol_ml), 0.0, cum_vol_ml[HIST_BINS])
	if target <= 0.0:
		return hist_floor_min + level_calib_offset_m
	var lo: int = 0
	var hi: int = HIST_BINS
	var cv: PackedFloat64Array = cum_vol_ml
	while lo < hi:
		var mid: int = (lo + hi) >> 1
		if cv[mid] < target:
			lo = mid + 1
		else:
			hi = mid
	var idx: int = maxi(1, lo)
	var v0: float = cv[idx - 1]
	var v1: float = cv[idx]
	var t: float = clampf((target - v0) / maxf(v1 - v0, 1e-6), 0.0, 1.0)
	return hist_floor_min + (float(idx - 1) + t) * hist_bin_w + level_calib_offset_m


func water_area_m2() -> float:
	if cum_area_m2.size() != HIST_BINS + 1:
		return 0.0
	var y_raw: float = clampf(macro_level_m() - level_calib_offset_m, hist_floor_min, hist_floor_max)
	var pos: float = (y_raw - hist_floor_min) / maxf(hist_bin_w, 1e-6)
	var b0: int = clampi(int(pos), 0, HIST_BINS - 1)
	var t: float = clampf(pos - float(b0), 0.0, 1.0)
	return lerpf(cum_area_m2[b0], cum_area_m2[b0 + 1], t)


func change_macro_volume_m3(volume_m3: float) -> int:
	return _change_macro_ml(int(round(volume_m3 * ML_PER_M3)))


func patch_level_m(ci: int) -> float:
	return floor_y[ci] + (float(vol_patch[ci]) * 1e-6) / area_m2


func total_volume_ml() -> int:
	return macro_vol_ml + active_vol_sum_ml


func balance_error_ml() -> int:
	return total_volume_ml() - (ledger_initial_ml + ledger_external_in_ml - ledger_external_out_ml)


func reset_ledger_baseline() -> void:
	ledger_initial_ml = total_volume_ml()
	ledger_external_in_ml = 0
	ledger_external_out_ml = 0


func count_active_shore() -> int:
	return active_list.size()


func max_patch_vol(ci: int) -> int:
	return int(shore_local_ceiling_m * area_m2 * ML_PER_M3)


func _change_macro_ml(delta_ml: int) -> int:
	var applied: int = delta_ml
	if applied < 0:
		applied = -mini(-applied, maxi(0, macro_vol_ml))
	macro_vol_ml += applied
	if applied > 0:
		ledger_external_in_ml += applied
	else:
		ledger_external_out_ml += -applied
	return applied


func set_macro_inflow_rate(q_m3s: float) -> void:
	macro_inflow_m3s = q_m3s


func add_ripple(x: float, z: float, amp_m: float, volume_m3: float = 1.0) -> void:
	var amp: float = clampf(amp_m * pow(maxf(volume_m3, 0.05), 0.2), 0.015, 0.6)
	ripples.append(Vector4(x, z, sim_time_s, amp))
	if ripples.size() > max_ripples:
		ripples.pop_front()


func add_open_water_splash(x: float, z: float, volume_m3: float, ripple_amp_m: float = 0.2) -> int:
	var dv_ml: int = int(round(volume_m3 * ML_PER_M3))
	var m: int = _change_macro_ml(dv_ml)
	add_ripple(x, z, ripple_amp_m, volume_m3)
	return m


## Activate bounded local patch cells inside radius around (x, z), pulling equilibrium volume from macro.
## Respects BOTH per-patch budget (patch_max_cells) and global active budget (max_active_local_total).
func activate_local_patch(x: float, z: float, radius_m: float) -> int:
	var room_total: int = maxi(0, max_active_local_total - active_list.size())
	if room_total <= 0:
		return 0
	var budget: int = mini(patch_max_cells, room_total)

	var r_cells: int = maxi(1, int(ceil(radius_m / cell_m)))
	var ic: int = int(floor((x - origin_x) / cell_m))
	var kc: int = int(floor((z - origin_z) / cell_m))
	var h_m: float = macro_level_m()
	# Collect only genuinely near-water shore cells (not deep interior columns which belong to macro O(1)):
	var cand := []
	for dz in range(-r_cells, r_cells + 1):
		var iz: int = kc + dz
		if iz < 0 or iz >= nz:
			continue
		for dx_i in range(-r_cells, r_cells + 1):
			var ix: int = ic + dx_i
			if ix < 0 or ix >= nx:
				continue
			var d2: float = float(dx_i * dx_i + dz * dz) * cell_m * cell_m
			if d2 > radius_m * radius_m:
				continue
			var ci: int = ix + nx * iz
			if active_flag[ci] != 0:
				continue
			# Only shallow water or narrow dry beach margin up to 0.6 m above level (avoid dry hillside sweeping):
			if floor_y[ci] > h_m + 0.6 or floor_y[ci] < h_m - 5.0:
				continue
			# Weight for closest-to-impact prioritization if budget caps selection:
			cand.append(ci)
			if cand.size() >= budget * 3:
				break
		if cand.size() >= budget * 3:
			break

	if cand.size() > budget:
		# Prefer cells nearest to click center (sort candidate indices by squared grid distance from click):
		var scored: Array = []
		for c in cand:
			var ci: int = int(c)
			var cx: float = origin_x + (float(ci % nx) + 0.5) * cell_m - x
			var cz: float = origin_z + (float(ci / nx) + 0.5) * cell_m - z
			scored.append([cx * cx + cz * cz, ci])
		scored.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) < float(b[0]))
		cand.clear()
		for k in mini(budget, scored.size()):
			cand.append(int(scored[k][1]))
	cand.sort()

	var vp: PackedInt64Array = vol_patch
	var fl: PackedFloat32Array = floor_y
	var vf: PackedByteArray = active_flag
	var added_cnt: int = 0
	for ci_v in cand:
		var ci: int = int(ci_v)
		var v_base_ml: int = maxi(0, int(floor(maxf(0.0, h_m - float(fl[ci])) * area_m2 * ML_PER_M3 + 0.5)))
		var pull_ml: int = mini(v_base_ml, maxi(0, macro_vol_ml))
		macro_vol_ml -= pull_ml
		vp[ci] = pull_ml
		active_vol_sum_ml += pull_ml
		vf[ci] = 1
		age_ticks[ci] = 0
		idle_ticks[ci] = 0
		dev_values[ci] = 0.0
		active_list.append(ci)
		added_cnt += 1
	return added_cnt


func pour_local_patch(x: float, z: float, radius_m: float, volume_m3: float) -> int:
	var target_ml: int = int(round(volume_m3 * ML_PER_M3))
	if target_ml == 0:
		return 0
	activate_local_patch(x, z, radius_m)

	var r_cells: int = maxi(1, int(ceil(radius_m / cell_m)))
	var ic: int = int(floor((x - origin_x) / cell_m))
	var kc: int = int(floor((z - origin_z) / cell_m))
	var targets := PackedInt32Array()
	for dz in range(-r_cells, r_cells + 1):
		var iz: int = kc + dz
		if iz < 0 or iz >= nz:
			continue
		for dx_i in range(-r_cells, r_cells + 1):
			var ix: int = ic + dx_i
			if ix < 0 or ix >= nx:
				continue
			if float(dx_i * dx_i + dz * dz) * cell_m * cell_m > radius_m * radius_m:
				continue
			var ci: int = ix + nx * iz
			if active_flag[ci] != 0:
				targets.append(ci)
	targets.sort()

	var moved_ml: int = 0
	if target_ml > 0 and targets.is_empty():
		# Budget full or no near-water local cells: entire volume goes directly to macro reservoir O(1).
		moved_ml = _change_macro_ml(target_ml)
		budget_overflow_to_macro_ml += moved_ml
	elif target_ml > 0:
		var n: int = targets.size()
		var base: int = target_ml / n
		var rem: int = target_ml - base * n
		for k in n:
			var ci: int = int(targets[k])
			var add_ml: int = base + (1 if k < rem else 0)
			vol_patch[ci] += add_ml
			active_vol_sum_ml += add_ml
			moved_ml += add_ml
			ledger_external_in_ml += add_ml
		# Cap spill into macro reservoir (already counted in ledger external in, so only internal shift):
		for k in n:
			var ci: int = int(targets[k])
			var cap: int = max_patch_vol(ci)
			if int(vol_patch[ci]) > cap:
				var over: int = int(vol_patch[ci]) - cap
				vol_patch[ci] -= over
				active_vol_sum_ml -= over
				macro_vol_ml += over
	elif target_ml < 0:
		var need_out: int = -target_ml
		var n: int = targets.size()
		for k in n:
			if need_out == 0:
				break
			var ci: int = int(targets[k])
			var want_t: int = need_out / maxi(1, n - k)
			var take_ml: int = mini(int(vol_patch[ci]), want_t)
			vol_patch[ci] -= take_ml
			active_vol_sum_ml -= take_ml
			moved_ml -= take_ml
			ledger_external_out_ml += take_ml
			need_out -= take_ml
		if need_out > 0:
			moved_ml += _change_macro_ml(-need_out)

	if volume_m3 > 0.0:
		add_ripple(x, z, clampf(absf(volume_m3) * 0.03, 0.04, 0.4), volume_m3)
	return moved_ml


func step() -> void:
	var t0: int = Time.get_ticks_usec()
	tick_count += 1
	sim_time_s += tick_dt

	# 1) External river/rain/drain flow into macro in integer ml with exact remainder carry:
	if absf(macro_inflow_m3s) > 1e-9:
		_inflow_rem_ml += macro_inflow_m3s * tick_dt * ML_PER_M3
		var in_ml: int = int(floor(_inflow_rem_ml)) if _inflow_rem_ml >= 0.0 else -int(floor(-_inflow_rem_ml))
		_inflow_rem_ml -= float(in_ml)
		if in_ml != 0:
			_change_macro_ml(in_ml)

	# 2) Active local patches fast path:
	var n_old: int = active_list.size()
	if n_old == 0:
		last_tick_ms = float(Time.get_ticks_usec() - t0) * 0.001
		mean_tick_count += 1
		mean_tick_ms += (last_tick_ms - mean_tick_ms) / float(mean_tick_count)
		return

	# Hot loop optimization: local typed caches, single macro head snapshot per tick, zero array allocations.
	active_list.sort()
	var vp: PackedInt64Array = vol_patch
	var fl: PackedFloat32Array = floor_y
	var vf: PackedByteArray = active_flag
	var dv: PackedFloat32Array = dev_values
	var ag: PackedInt32Array = age_ticks
	var idl: PackedInt32Array = idle_ticks
	var a_ml: float = area_m2 * ML_PER_M3 # ml per meter of water in one cell

	var h_macro: float = macro_level_m() # ONE binary search per tick total

	# (a) Local lateral spreading between active right/down neighbours without allocating arrays:
	var lat_gain: float = lateral_exchange_frac_per_tick
	var max_x: int = nx - 1
	var max_ci: int = nx * nz - 1
	for k in n_old:
		var ci: int = int(active_list[k])
		if vf[ci] == 0:
			continue
		# Neighbour +x:
		if (ci % nx) < max_x:
			var cj: int = ci + 1
			if vf[cj] != 0 and cj > ci:
				var dh1: float = float(fl[ci]) + float(vp[ci]) / a_ml - (float(fl[cj]) + float(vp[cj]) / a_ml)
				if absf(dh1) > 0.0005:
					var mv1: int = int(absf(dh1) * a_ml * minf(lat_gain, 0.5))
					if dh1 > 0.0:
						mv1 = mini(mv1, int(vp[ci]))
						vp[ci] -= mv1
						vp[cj] += mv1
					else:
						var take1: int = mini(mv1, int(vp[cj]))
						vp[cj] -= take1
						vp[ci] += take1
		# Neighbour +z (row stride nx):
		if (ci / nx) < (nz - 1):
			var ck: int = ci + nx
			if ck <= max_ci and vf[ck] != 0 and ck > ci:
				var dh2: float = float(fl[ci]) + float(vp[ci]) / a_ml - (float(fl[ck]) + float(vp[ck]) / a_ml)
				if absf(dh2) > 0.0005:
					var mv2: int = int(absf(dh2) * a_ml * minf(lat_gain, 0.5))
					if dh2 > 0.0:
						mv2 = mini(mv2, int(vp[ci]))
						vp[ci] -= mv2
						vp[ck] += mv2
					else:
						mv2 = mini(mv2, int(vp[ck]))
						vp[ck] -= mv2
						vp[ci] += mv2

	# (b) Exchange with macro reservoir, bounded lifetime & exact return-to-macro on retirement:
	var next_active := PackedInt32Array()
	next_active.resize(n_old)
	var write_idx: int = 0
	var ret_frac: float = relax_to_macro_frac_per_tick

	for k in n_old:
		var ci: int = int(active_list[k])
		if vf[ci] == 0:
			continue
		var h_l: float = float(fl[ci]) + float(vp[ci]) / a_ml
		var dh: float = h_macro - h_l
		var adh: float = absf(dh)
		if adh > 0.0005:
			var move_ml: int = int(adh * a_ml * ret_frac)
			if dh > 0.0:
				move_ml = mini(move_ml, maxi(0, macro_vol_ml))
				macro_vol_ml -= move_ml
				vp[ci] += move_ml
				active_vol_sum_ml += move_ml
			elif move_ml > 0:
				move_ml = mini(move_ml, int(vp[ci]))
				vp[ci] -= move_ml
				active_vol_sum_ml -= move_ml
				macro_vol_ml += move_ml

		var v_now: int = int(vp[ci])
		var h_after: float = float(fl[ci]) + float(v_now) / a_ml
		var age: int = int(ag[ci]) + 1
		ag[ci] = age

		# Update deviation vs current macro head (one extra binary search avoided by same snapshot h_macro):
		var dev: float = h_after - h_macro
		if absf(dev) < 0.0005:
			dev = 0.0
		if dv[ci] != dev:
			dv[ci] = dev
			dev_dirty_any = true

		if v_now == 0 or adh < retire_level_tol_m:
			idl[ci] += 1
		else:
			idl[ci] = 0

		var must_retire: bool = (int(idl[ci]) >= 5) or (age >= max_cell_age_ticks)
		if must_retire:
			if age >= max_cell_age_ticks:
				forced_age_retirements += 1
			# Return all remaining local ml back to macro reservoir (exact sum preserved):
			macro_vol_ml += v_now
			active_vol_sum_ml -= v_now
			vp[ci] = 0
			vf[ci] = 0
			if dv[ci] != 0.0:
				dv[ci] = 0.0
				dev_dirty_any = true
		else:
			next_active[write_idx] = ci
			write_idx += 1

	next_active.resize(write_idx)
	active_list = next_active
	if active_list.size() > max_active_seen:
		max_active_seen = active_list.size()

	last_tick_ms = float(Time.get_ticks_usec() - t0) * 0.001
	mean_tick_count += 1
	mean_tick_ms += (last_tick_ms - mean_tick_ms) / float(mean_tick_count)


func reset_lake() -> void:
	for i in active_list.size():
		var ci: int = int(active_list[i])
		active_flag[ci] = 0
		vol_patch[ci] = 0
		dev_values[ci] = 0.0
	dev_dirty_any = true
	active_list.clear()
	active_vol_sum_ml = 0
	macro_vol_ml = initial_macro_vol_ml
	level_calib_offset_m = 0.0
	level_calib_offset_m = initial_level0_m - macro_level_m()
	ledger_initial_ml = total_volume_ml()
	ledger_external_in_ml = 0
	ledger_external_out_ml = 0
	_inflow_rem_ml = 0.0
	macro_inflow_m3s = 0.0
	ripples.clear()
	mean_tick_ms = 0.0
	mean_tick_count = 0
	last_tick_ms = 0.0
	max_active_seen = 0


func stats_summary() -> Dictionary:
	return {
		"nx": nx,
		"nz": nz,
		"bathymetry_cells": nx * nz,
		"water_surface_area_m2": water_area0_m2,
		"shore_spawn_candidates": shore_indices.size(),
		"shore_spawn_fraction": snappedf(float(shore_indices.size()) / maxf(1.0, float(nx * nz)), 0.0001),
		"active_local_cells_now": active_list.size(),
		"max_active_local_cells_seen": max_active_seen,
		"macro_level_m": snappedf(macro_level_m(), 0.0001),
		"total_volume_ml": total_volume_ml(),
		"total_volume_m3": snappedf(float(total_volume_ml()) * 1e-6, 0.01),
		"balance_error_ml": balance_error_ml(),
		"build_ms": snappedf(build_ms, 0.01),
	}
