extends RefCounted
## Large-lake hydraulic model: ONE macro basin reservoir + sparse transient active patches.
##
## Physics:
## - Open lake has one connected free surface. Macro reservoir stores total lake water volume
##   (integer ml, macro_vol_ml); uniform surface elevation comes from precomputed bathymetric
##   hypsometry V(eta) over the whole basin (8192-bin histogram -> binary search in ~13 steps).
## - Uniform level rise/fall from river inflow, rain, evaporation, outflow gates, or splashes in deep
##   open water changes ONLY macro_vol_ml in O(1). Shoreline position moves automatically on GPU
##   because shader computes local depth = (macro_level + dev_tex) - floor_tex and discards depth < eps.
## - Non-uniform local disturbances (shore splash, local wave pileup, obstacle displacement near beach)
##   activate ONLY cells inside a local circular patch. Activated cells pull their equilibrium volume
##   from macro reservoir, exchange exact integer ml with macro and active neighbours, and once relaxed
##   (|h_local - macro_level| < 4 mm for 6 ticks) return their remaining integer ml back to macro and
##   retire from active_list. Inactive cells always have vol_patch[i] == 0 (zero double counting!).
##
## Conservation: every internal transfer is integer ml pairwise (sum macro_vol_ml + active_sum_vol_ml
## unchanged), every external pour/drain/inflow changes both volume and ledger by the same integer ml.
## Therefore balance_error_ml() == 0 identically at every tick without tolerance.

const HIST_BINS := 8192
const ML_PER_M3 := 1000000.0

var origin_x: float = 0.0
var origin_z: float = 0.0
var cell_m: float = 1.0
var nx: int = 0
var nz: int = 0
var area_m2: float = 1.0
var water_area0_m2: float = 0.0
var retire_level_tol_m: float = 0.004

var floor_y := PackedFloat32Array() # bathymetry floor elevation (m)
var shore_indices := PackedInt32Array() # candidate spawn cells (0.1..3 m initial depth) for shore demos/tests

# Macro reservoir and sparse active cell storage:
var macro_vol_ml: int = 0
var active_vol_sum_ml: int = 0
var vol_patch := PackedInt64Array() # non-zero ONLY for currently active cells
var idle_ticks := PackedInt32Array()
var active_flag := PackedByteArray()
var active_list := PackedInt32Array()

# Hypsometry over WHOLE lake basin:
var hist_floor_min: float = 0.0
var hist_floor_max: float = 1.0
var hist_bin_w: float = 0.001
var cum_vol_ml := PackedFloat64Array() # size HIST_BINS + 1
var cum_area_m2 := PackedFloat64Array() # size HIST_BINS + 1 (cumulative basin area below bin top)
var initial_level0_m: float = 0.0
var initial_macro_vol_ml: int = 0
var level_calib_offset_m: float = 0.0 # exact calibration so initial macro_level == initial level to 0.0 mm

# External macro inflow/outflow rate (river inflow positive, drain negative):
var macro_inflow_m3s: float = 0.0
var _inflow_rem_ml: float = 0.0

# Parameters:
var tick_dt: float = 0.1
var shore_local_ceiling_m: float = 10.0
var patch_max_cells: int = 4096
var relax_to_macro_rate: float = 0.6 # linear coupling rate (1/s) to macro level
var lateral_relax_rate: float = 0.35 # local wave spreading rate to neighbouring active cells

# Stats & ledger:
var build_ms: float = 0.0
var tick_count: int = 0
var last_tick_ms: float = 0.0
var mean_tick_ms: float = 0.0
var mean_tick_count: int = 0
var max_active_seen: int = 0

var ledger_initial_ml: int = 0
var ledger_external_in_ml: int = 0
var ledger_external_out_ml: int = 0

# GPU visual coupling:
var ripples: Array = [] # Vector4(x, z, birth_s, amp_m), ring buffer max_ripples
var max_ripples: int = 16
var sim_time_s: float = 0.0
var dev_values := PackedFloat32Array() # local deviation from macro level (0 for inactive cells)
var dev_dirty_any: bool = false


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
	idle_ticks.resize(count)
	idle_ticks.fill(0)
	active_flag.resize(count)
	active_flag.fill(0)
	dev_values.resize(count)
	dev_values.fill(0.0)
	shore_indices.clear()

	var fmin: float = 1e9
	var fmax: float = -1e9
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
	# Whole-basin area histogram (macro reservoir is the whole connected lake):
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

	# Exact initial integer ml total water volume in basin at level0_m (sum of per-column volumes):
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
	build_ms = float(Time.get_ticks_usec() - t0) * 0.001


var last_level_for_patches: float = 0.0


func _exact_basin_volume_ml(level_m: float) -> int:
	var sum_ml: int = 0
	for i in nx * nz:
		var d: float = level_m - floor_y[i]
		if d > 0.0:
			sum_ml += int(floor(d * area_m2 * ML_PER_M3 + 0.5))
	return sum_ml


func macro_level_m() -> float:
	if cum_vol_ml.size() != HIST_BINS + 1:
		return 0.0
	var target: float = clampf(float(macro_vol_ml), 0.0, cum_vol_ml[HIST_BINS])
	if target <= 0.0:
		return hist_floor_min + level_calib_offset_m
	var lo: int = 0
	var hi: int = HIST_BINS
	while lo < hi:
		var mid: int = (lo + hi) >> 1
		if cum_vol_ml[mid] < target:
			lo = mid + 1
		else:
			hi = mid
	var idx: int = maxi(1, lo)
	var v0: float = cum_vol_ml[idx - 1]
	var v1: float = cum_vol_ml[idx]
	var t: float = clampf((target - v0) / maxf(v1 - v0, 1e-6), 0.0, 1.0)
	return hist_floor_min + (float(idx - 1) + t) * hist_bin_w + level_calib_offset_m


func patch_level_m(ci: int) -> float:
	return floor_y[ci] + (float(vol_patch[ci]) * 1e-6) / area_m2


## Exact basin water surface area at current macro level (O(log 8192) table lookup, square meters).
func water_area_m2() -> float:
	if cum_area_m2.size() != HIST_BINS + 1:
		return 0.0
	var y_raw: float = clampf(macro_level_m() - level_calib_offset_m, hist_floor_min, hist_floor_max)
	var pos: float = (y_raw - hist_floor_min) / maxf(hist_bin_w, 1e-6)
	var b0: int = clampi(int(pos), 0, HIST_BINS - 1)
	var t: float = clampf(pos - float(b0), 0.0, 1.0)
	return lerpf(cum_area_m2[b0], cum_area_m2[b0 + 1], t)


## Public exact integer-ml macro volume addition/removal (external source or sink).
func change_macro_volume_m3(volume_m3: float) -> int:
	return _change_macro_ml(int(round(volume_m3 * ML_PER_M3)))


## Fast reset to initial lake level without rebuilding bathymetry or static floor texture.
func reset_lake() -> void:
	for i in active_list.size():
		var ci: int = int(active_list[i])
		active_flag[ci] = 0
		vol_patch[ci] = 0
	for i in dev_values.size():
		dev_values[i] = 0.0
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


## Open-water splash in deep lake (or rain drop): O(1) volume to macro reservoir, zero local cells woken.
func add_open_water_splash(x: float, z: float, volume_m3: float, ripple_amp_m: float = 0.2) -> int:
	var dv_ml: int = int(round(volume_m3 * ML_PER_M3))
	var m: int = _change_macro_ml(dv_ml)
	add_ripple(x, z, ripple_amp_m, volume_m3)
	return m


## Activate local patch cells inside radius around (x, z), pulling their current equilibrium water from macro.
## Returns number of newly activated local cells.
func activate_local_patch(x: float, z: float, radius_m: float) -> int:
	var r_cells: int = maxi(1, int(ceil(radius_m / cell_m)))
	var ic: int = int(floor((x - origin_x) / cell_m))
	var kc: int = int(floor((z - origin_z) / cell_m))
	var h_m: float = macro_level_m()
	var newly: Array[int] = []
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
				continue
			# Only cells at or near waterline are relevant to local water disturbance:
			if floor_y[ci] > h_m + 1.0:
				continue
			newly.append(ci)
			if newly.size() >= patch_max_cells:
				break
		if newly.size() >= patch_max_cells:
			break

	newly.sort()
	var added_cnt: int = 0
	for ci in newly:
		# Pull exact equilibrium volume at current macro level from macro reservoir into this local cell:
		var v_base_ml: int = maxi(0, int(floor(maxf(0.0, h_m - floor_y[ci]) * area_m2 * ML_PER_M3 + 0.5)))
		var pull_ml: int = mini(v_base_ml, maxi(0, macro_vol_ml))
		macro_vol_ml -= pull_ml
		vol_patch[ci] = pull_ml
		active_vol_sum_ml += pull_ml
		active_flag[ci] = 1
		idle_ticks[ci] = 0
		# Start with dev = 0 (level equals macro within discretization).
		dev_values[ci] = 0.0
		active_list.append(ci)
		added_cnt += 1
	return added_cnt


## Local pour (positive volume) or drain (negative) applied directly into local patch cells:
## Negative pour unplaceable above zero pushes pull from macro into patch first so drained water comes from real volume.
func pour_local_patch(x: float, z: float, radius_m: float, volume_m3: float) -> int:
	var target_ml: int = int(round(volume_m3 * ML_PER_M3))
	if target_ml == 0:
		return 0
	var n_new: int = activate_local_patch(x, z, radius_m)
	# Collect currently active cells in the patch circle to receive distributed pour:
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
	if targets.is_empty():
		# No local shore cells (e.g. pure open water or high dry land outside water): apply via macro O(1).
		moved_ml = _change_macro_ml(target_ml)
	elif target_ml > 0:
		var n: int = targets.size()
		var base: int = target_ml / n
		var rem: int = target_ml - base * n
		for k in n:
			var ci: int = int(targets[k])
			var add_ml: int = base + (1 if k < rem else 0)
			# Volume added directly into local cell from external source:
			vol_patch[ci] += add_ml
			active_vol_sum_ml += add_ml
			moved_ml += add_ml
			ledger_external_in_ml += add_ml
		# Spill any excess over local ceiling into macro reservoir exactly:
		for k in n:
			var ci: int = int(targets[k])
			var cap: int = max_patch_vol(ci)
			if int(vol_patch[ci]) > cap:
				var over: int = int(vol_patch[ci]) - cap
				vol_patch[ci] -= over
				active_vol_sum_ml -= over
				macro_vol_ml += over # internal transfer back to macro (ledger already counted external in once)
	else:
		# Negative volume: remove external water from patch first, then from macro for any deficit:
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
			var from_macro: int = _change_macro_ml(-need_out) # returns negative applied
			moved_ml += from_macro
		n_new = n_new # silence unused style hint

	if volume_m3 > 0.0:
		add_ripple(x, z, clampf(absf(volume_m3) * 0.03, 0.04, 0.4), volume_m3)
	return moved_ml


func step() -> void:
	var t0: int = Time.get_ticks_usec()
	tick_count += 1
	sim_time_s += tick_dt

	# 1) External river/rain/drain inflow integrated into macro reservoir in integer ml with exact remainder carry:
	if absf(macro_inflow_m3s) > 1e-9:
		_inflow_rem_ml += macro_inflow_m3s * tick_dt * ML_PER_M3
		var in_ml: int = int(floor(_inflow_rem_ml)) if _inflow_rem_ml >= 0.0 else -int(floor(-_inflow_rem_ml))
		_inflow_rem_ml -= float(in_ml)
		if in_ml != 0:
			_change_macro_ml(in_ml)

	# 2) Active local patches only. Calm lake with zero active cells exits here in microseconds.
	if active_list.is_empty():
		last_tick_ms = float(Time.get_ticks_usec() - t0) * 0.001
		mean_tick_count += 1
		mean_tick_ms += (last_tick_ms - mean_tick_ms) / float(mean_tick_count)
		return

	active_list.sort()
	var h_macro: float = macro_level_m()
	var next_active := PackedInt32Array()
	var n_old: int = active_list.size()

	# (a) Local pairwise lateral relaxation between active neighbours (right and down neighbours only -> each pair once).
	for k in n_old:
		var ci: int = int(active_list[k])
		if active_flag[ci] == 0:
			continue
		# Neighbours +x and +z inside grid:
		var nbrs := [ci + 1, ci + nx]
		if (ci % nx) == nx - 1:
			nbrs[0] = -1
		if (ci / nx) == nz - 1:
			nbrs[1] = -1
		for nb_v in nbrs:
			var cj: int = int(nb_v)
			if cj < 0 or cj >= vol_patch.size() or active_flag[cj] == 0 or cj < ci:
				continue
			var dh_ij: float = patch_level_m(ci) - patch_level_m(cj)
			if absf(dh_ij) < 0.0005:
				continue
			# Pairwise non-overshooting volume exchange (50% of local pair equalization volume per tick):
			var m_eq: int = int(absf(dh_ij) * area_m2 * ML_PER_M3 * 0.5)
			var flux_ml: int = mini(m_eq, maxi(1000, int(absf(dh_ij) * area_m2 * ML_PER_M3 * lateral_relax_rate * tick_dt)))
			if dh_ij > 0.0:
				flux_ml = mini(flux_ml, int(vol_patch[ci]))
				vol_patch[ci] -= flux_ml
				vol_patch[cj] += flux_ml
			else:
				flux_ml = mini(flux_ml, int(vol_patch[cj]))
				vol_patch[cj] -= flux_ml
				vol_patch[ci] += flux_ml

	# (b) Exchange with macro reservoir and test retirement of relaxed cells.
	for k in n_old:
		var ci: int = int(active_list[k])
		if active_flag[ci] == 0:
			continue
		h_macro = macro_level_m() # track macro level as exchanges accumulate
		var h_l: float = patch_level_m(ci)
		var dh: float = h_macro - h_l # positive -> flow macro into patch cell
		var m_eq_cell: int = int(absf(dh) * area_m2 * ML_PER_M3 * 0.6)
		var want_ml: int = mini(m_eq_cell, maxi(0, int(absf(dh) * area_m2 * ML_PER_M3 * relax_to_macro_rate * tick_dt)))
		var t_ml: int = 0
		if dh > 0.0:
			t_ml = mini(want_ml, maxi(0, macro_vol_ml))
			macro_vol_ml -= t_ml
			vol_patch[ci] += t_ml
			active_vol_sum_ml += t_ml
		elif dh < 0.0:
			t_ml = -mini(want_ml, int(vol_patch[ci]))
			vol_patch[ci] += t_ml
			active_vol_sum_ml += t_ml
			macro_vol_ml -= t_ml # t_ml negative -> macro receives -t_ml > 0

		var h_after: float = patch_level_m(ci)
		# A cell holding zero local water (vol_patch == 0) stores no local mass and is in equilibrium
		# for both wet and dry beach positions (inactive cells render at macro_level / dry by floor > level).
		if int(vol_patch[ci]) == 0 or absf(macro_level_m() - h_after) < retire_level_tol_m:
			idle_ticks[ci] += 1
		else:
			idle_ticks[ci] = 0

		var dev: float = h_after - macro_level_m()
		if absf(dev) < 0.0005:
			dev = 0.0
		if dev_values[ci] != dev:
			dev_values[ci] = dev
			dev_dirty_any = true

		if idle_ticks[ci] >= 6:
			# Retire cell: return remaining local volume to macro reservoir so inactive cell volume == 0.
			var rem_v: int = int(vol_patch[ci])
			vol_patch[ci] = 0
			active_vol_sum_ml -= rem_v
			macro_vol_ml += rem_v
			active_flag[ci] = 0
			if dev_values[ci] != 0.0:
				dev_values[ci] = 0.0
				dev_dirty_any = true
		else:
			next_active.append(ci)

	active_list = next_active
	if active_list.size() > max_active_seen:
		max_active_seen = active_list.size()
	last_tick_ms = float(Time.get_ticks_usec() - t0) * 0.001
	mean_tick_count += 1
	mean_tick_ms += (last_tick_ms - mean_tick_ms) / float(mean_tick_count)


func stats_summary() -> Dictionary:
	return {
		"nx": nx,
		"nz": nz,
		"bathymetry_cells": nx * nz,
		"shore_spawn_candidates": shore_indices.size(),
		"shore_spawn_fraction": snappedf(float(shore_indices.size()) / maxf(1.0, float(nx * nz)), 0.0001),
		"water_surface_area_m2": water_area0_m2,
		"active_local_cells_now": active_list.size(),
		"max_active_local_cells_seen": max_active_seen,
		"macro_level_m": snappedf(macro_level_m(), 0.0001),
		"macro_volume_ml": macro_vol_ml,
		"active_patch_volume_ml": active_vol_sum_ml,
		"total_volume_ml": total_volume_ml(),
		"total_volume_m3": snappedf(float(total_volume_ml()) * 1e-6, 0.01),
		"balance_error_ml": balance_error_ml(),
		"build_ms": snappedf(build_ms, 0.01),
	}
