extends RefCounted
## Stage 0 interval-hydraulic water solver on an SDF-derived column topology.
##
## Each water tick builds hydrostatic groups (connected components of wet slots joined by wide-open
## submerged interfaces). Every group is ONE hydraulic node with total integer volume V (ml) and one
## common equilibrium surface level computed from hypsometry V(eta). Flow is evaluated ONLY between
## distinct groups (through wide-open wave transport or restricted openings / vertical slab holes),
## applied as pairwise exact integer transfers on group volumes, and then each changed group volume is
## redistributed over its member slots at the exact common level. Thus:
##   - members of an open water body never drift to different levels mid-tick;
##   - 0 <= vol_ml[s] <= grid.s_cap_ml[s] for every slot at all times;
##   - total integer volume is conserved to the millilitre by every internal transfer;
##   - external sources / sinks / pumps / instant fills maintain an exact integer volume ledger.

const ML_PER_M3 := 1000000.0
const KIND_LATERAL := 0
const KIND_VERTICAL := 1

var field = null
var grid = null

var tick_dt := 0.1
var gravity := 9.81
var water_density := 1000.0
var cd := 0.62
var tau_flow_s := 0.08
var sleep_ticks := 10
var min_flow_ml := 5
var merge_level_tol := 0.1
var open_ratio_thresh := 0.55

# Authoritative state.
var vol_ml := PackedInt64Array()
var s_flow := PackedVector3Array()

# Union-find and group scratch (all preallocated once in _init_arrays; no per-tick array resizing).
var uf_parent := PackedInt32Array()
var slot_group := PackedInt32Array() # group index (valid during step) or -1
var slot_involved := PackedByteArray()
var s_group_dv := PackedInt64Array()
var s_press_warm := PackedFloat64Array() # last piezometric head of slot for warm-starting full groups
var s_group_dl := PackedFloat64Array() # group surface level change (m) this step for member slots
var level_sleep_rate := 0.001
var sleep_head_diff_tol := 0.06 # group cannot sleep while connected neighbor head differs by > 6 cm
var g_max_dh_sleep := PackedFloat64Array()
var s_head_unbal := PackedByteArray() # m per tick (< 6 mm/s surface change) below which group is quiescent
var root_gid := PackedInt32Array()
var root_gid_stamp := PackedInt32Array()
var _root_serial := 1

var gm_list := PackedInt32Array()
var g_start := PackedInt32Array()
var g_count := PackedInt32Array()
var g_counts := PackedInt32Array()
var gv_old := PackedInt64Array()
var gv_work := PackedInt64Array()
var g_level := PackedFloat64Array()
var gh_head := PackedFloat64Array() # hydraulic piezometric head per group for flow computation
var g_full := PackedByteArray() # 1 if group volume is at geometric cap
var g_max_vol_ml := PackedInt64Array()
var g_flow_vec := PackedVector3Array()
var g_flow_w := PackedFloat64Array()
var g_area_now := PackedFloat64Array()

# Edge state.
var e_q := PackedFloat64Array()
var e_rem_ml := PackedFloat64Array()
var e_c_lin := PackedFloat64Array() # linear conductance for pipe pressure head relaxation
var last_edge_ml := PackedInt64Array()
var edge_stamp := PackedInt32Array()
var _edge_serial := 1

# Activity and sleep.
var active_flag := PackedByteArray()
var active_list := PackedInt32Array()
var s_idle_ticks := PackedInt32Array()
var s_woken_flag := PackedByteArray()

# External controllers.
var sources: Array = []
var sinks: Array = []
var pumps: Array = []
var pipes: Array = [] # passive pressure-driven PipeLinks (siphons, culverts) driven by level head difference
var flow_zones: Array = []

# Exact integer volume ledger (ml).
var external_poured_ml: int = 0
var external_drained_ml: int = 0
var ledger_base_ml: int = 0

# Statistics.
var tick_count := 0
var last_tick_ms := 0.0
var last_candidate_edges := 0
var last_group_count := 0
var last_pair_count := 0
var total_flow_last_step_m3s := 0.0
var last_rebase_mismatch_ml := 0
var last_internal_leak_ml := 0
var _t_des_cur := PackedInt64Array()
var _pair_c_cur := PackedFloat64Array()
var phase_ms := {}


func setup(field_ref, grid_ref, cfg: Dictionary = {}) -> void:
	field = field_ref
	grid = grid_ref
	tick_dt = float(cfg.get("tick_dt", 0.1))
	gravity = float(cfg.get("gravity", 9.81))
	water_density = float(cfg.get("water_density", 1000.0))
	cd = float(cfg.get("cd", 0.62))
	tau_flow_s = float(cfg.get("tau_flow_s", 0.08))
	sleep_ticks = int(cfg.get("sleep_ticks", 10))
	min_flow_ml = int(cfg.get("min_flow_ml", 5))
	_init_arrays()
	ledger_base_ml = 0
	external_poured_ml = 0
	external_drained_ml = 0
	tick_count = 0


func _init_arrays() -> void:
	var ns: int = int(grid.s_bot.size())
	var ne: int = int(grid.e_a.size())
	vol_ml.resize(ns)
	vol_ml.fill(0)
	s_flow.resize(ns)
	s_flow.fill(Vector3.ZERO)
	uf_parent.resize(ns)
	uf_parent.fill(0)
	slot_group.resize(ns)
	slot_group.fill(-1)
	slot_involved.resize(ns)
	slot_involved.fill(0)
	s_group_dv.resize(ns)
	s_group_dv.fill(0)
	s_group_dl.resize(ns)
	s_group_dl.fill(0.0)
	s_head_unbal.resize(ns)
	s_head_unbal.fill(0)
	s_press_warm.resize(ns)
	s_press_warm.fill(0.0)
	root_gid.resize(ns)
	root_gid.fill(-1)
	root_gid_stamp.resize(ns)
	root_gid_stamp.fill(-1)
	gm_list.resize(ns)
	gm_list.fill(0)
	g_start.resize(ns)
	g_start.fill(0)
	g_count.resize(ns)
	g_count.fill(0)
	g_counts.resize(ns)
	g_counts.fill(0)
	g_max_dh_sleep.resize(ns)
	g_max_dh_sleep.fill(0.0)
	gv_old.resize(ns)
	gv_old.fill(0)
	gv_work.resize(ns)
	gv_work.fill(0)
	g_level.resize(ns)
	g_level.fill(0.0)
	gh_head.resize(ns)
	gh_head.fill(0.0)
	g_full.resize(ns)
	g_full.fill(0)
	g_max_vol_ml.resize(ns)
	g_max_vol_ml.fill(0)
	g_flow_vec.resize(ns)
	g_flow_vec.fill(Vector3.ZERO)
	g_flow_w.resize(ns)
	g_flow_w.fill(0.0)
	g_area_now.resize(ns)
	g_area_now.fill(0.0)
	e_q.resize(ns)
	e_q.resize(ne)
	e_q.fill(0.0)
	e_rem_ml.resize(ne)
	e_rem_ml.fill(0.0)
	e_c_lin.resize(ne)
	for e_c in ne:
		var a_c := float(grid.e_area[e_c])
		var l_c := maxf(0.3, float(grid.e_len_m[e_c]))
		e_c_lin[e_c] = cd * a_c * sqrt(2.0 * gravity) / (l_c * sqrt(maxf(1.0, float(grid.e_k_loss[e_c])))) * 0.5
	last_edge_ml.resize(ne)
	last_edge_ml.fill(0)
	edge_stamp.resize(ne)
	edge_stamp.fill(0)
	active_flag.resize(ns)
	active_flag.fill(0)
	active_list = PackedInt32Array()
	s_idle_ticks.resize(ns)
	s_idle_ticks.fill(0)
	s_woken_flag.resize(ns)
	s_woken_flag.fill(0)


func slot_count() -> int:
	return vol_ml.size()


func edge_count() -> int:
	return int(grid.e_a.size())


# --- Ledger ---

func total_volume_ml() -> int:
	var s: int = 0
	for v in vol_ml:
		s += v
	return s


func expected_total_ml() -> int:
	return ledger_base_ml + external_poured_ml - external_drained_ml


func balance_error_ml() -> int:
	return total_volume_ml() - expected_total_ml()


func ledger_total_m3() -> float:
	return float(total_volume_ml()) * 1e-6


func reset_ledger_baseline() -> void:
	ledger_base_ml = total_volume_ml()
	external_poured_ml = 0
	external_drained_ml = 0


# --- Activity ---

func _wake_slot(s: int) -> void:
	if s < 0 or s >= vol_ml.size():
		return
	if active_flag[s] == 0:
		active_flag[s] = 1
		active_list.append(s)
	s_idle_ticks[s] = 0
	s_woken_flag[s] = 1


func _wake_with_neighbors(s: int) -> void:
	if s < 0 or s >= vol_ml.size():
		return
	_wake_slot(s)
	var st: int = int(grid.adj_start[s])
	var en: int = int(grid.adj_start[s + 1])
	for k in range(st, en):
		var e: int = int(grid.adj_edge[k])
		_wake_slot(int(grid.e_a[e]))
		_wake_slot(int(grid.e_b[e]))


# --- Controllers ---

func add_source(pos: Vector3, rate_m3s: float, target_level: float = -1e9, box_size_xz := 0.0, label := "") -> int:
	var targets := PackedInt32Array()
	if box_size_xz <= 0.0:
		var s: int = int(grid.receiver_slot_at_point(pos))
		if s >= 0:
			targets.append(s)
	else:
		var half := box_size_xz * 0.5
		for s in range(grid.s_bot.size()):
			var p: Vector3 = grid.s_pos[s]
			if absf(p.x - pos.x) <= half and absf(p.z - pos.z) <= half and float(grid.s_bot[s]) <= pos.y + 8.0 and float(grid.s_cap[s]) >= pos.y - 12.0:
				targets.append(s)
		if targets.is_empty():
			var s2: int = int(grid.receiver_slot_at_point(pos))
			if s2 >= 0:
				targets.append(s2)
	targets.sort()
	sources.append({
		"id": sources.size(),
		"pos": pos,
		"label": label,
		"rate_m3s": rate_m3s,
		"enabled": true,
		"target_level": target_level,
		"rem_ml": 0.0,
		"delivered_ml": 0,
		"last_q_m3s": 0.0,
		"targets": targets,
		"spread_half": (box_size_xz * 0.5 if box_size_xz > 0.0 else 0.0),
	})
	return sources.size() - 1


func add_sink(pos: Vector3, rate_m3s: float, target_level: float = -1e9, label := "") -> int:
	sinks.append({
		"id": sinks.size(),
		"pos": pos,
		"label": label,
		"slot": int(grid.receiver_slot_at_point(pos)),
		"rate_m3s": rate_m3s,
		"enabled": true,
		"target_level": target_level,
		"rem_ml": 0.0,
		"removed_ml": 0,
		"last_q_m3s": 0.0,
	})
	return sinks.size() - 1


func add_pump(from_pos: Vector3, to_pos: Vector3, rate_m3s: float, label := "") -> int:
	pumps.append({
		"id": pumps.size(),
		"pos_from": from_pos,
		"pos_to": to_pos,
		"label": label,
		"from_slot": int(grid.receiver_slot_at_point(from_pos)),
		"to_slot": int(grid.receiver_slot_at_point(to_pos)),
		"rate_m3s": rate_m3s,
		"enabled": true,
		"moved_ml": 0,
		"last_q_m3s": 0.0,
		"rem_ml": 0.0,
	})
	return pumps.size() - 1


func add_pipe_link(from_pos: Vector3, to_pos: Vector3, area_m2: float, k_loss := 1.5, label := "", primed := true) -> int:
	pipes.append({
		"id": pipes.size(),
		"pos_from": from_pos,
		"pos_to": to_pos,
		"label": label,
		"from_slot": int(grid.receiver_slot_at_point(from_pos)),
		"to_slot": int(grid.receiver_slot_at_point(to_pos)),
		"area_m2": area_m2,
		"k_loss": k_loss,
		"primed": primed,
		"enabled": true,
		"moved_ml": 0,
		"last_q_m3s": 0.0,
		"rem_ml": 0.0,
	})
	return pipes.size() - 1


func add_flow_zone(box: AABB, velocity: Vector3, advect := true, label := "") -> int:
	var affected_edges := PackedInt32Array()
	for e in range(grid.e_a.size()):
		if int(grid.e_kind[e]) != KIND_LATERAL:
			continue
		var mid: Vector3 = (grid.s_pos[grid.e_a[e]] + grid.s_pos[grid.e_b[e]]) * 0.5
		if box.has_point(mid):
			affected_edges.append(e)
	flow_zones.append({
		"id": flow_zones.size(),
		"label": label,
		"box": box,
		"velocity": velocity,
		"enabled": true,
		"advect": advect,
		"edges": affected_edges,
	})
	return flow_zones.size() - 1


func clear_controllers() -> void:
	sources.clear()
	sinks.clear()
	pumps.clear()
	pipes.clear()
	flow_zones.clear()


# --- Physics helpers ---

func current_level(s: int) -> float:
	if s < 0 or s >= vol_ml.size():
		return 0.0
	return float(grid.level_from_vol_ml(s, int(vol_ml[s])))


static func _integ_lin_sqrt(da: float, db: float, span: float) -> float:
	if span <= 0.0:
		return 0.0
	var slope := (db - da) / span
	if absf(slope) < 1e-9:
		return signf(da) * sqrt(absf(da)) * span
	var s3 := absf(db) * sqrt(absf(db))
	var s0 := absf(da) * sqrt(absf(da))
	return (2.0 / (3.0 * slope)) * (s3 - s0)


func _q_for_levels(e: int, ha: float, hb: float) -> float:
	var loss: float = maxf(float(grid.e_k_loss[e]), 1.0)
	if int(grid.e_kind[e]) == KIND_LATERAL:
		if absf(ha - hb) < 1e-7:
			return 0.0
		var q_sum := 0.0
		var st: int = int(grid.e_slice_start[e])
		var n: int = int(grid.e_slice_count[e])
		var dz: float = float(grid.e_slice_dz[e])
		var slz: PackedFloat64Array = grid.sl_z
		var sla: PackedFloat64Array = grid.sl_area
		var hi_head := maxf(ha, hb)
		for i in range(st, st + n):
			var z0: float = slz[i]
			if hi_head <= z0:
				continue
			var z1 := z0 + dz
			var d0 := maxf(0.0, ha - z0) - maxf(0.0, hb - z0)
			var d1 := maxf(0.0, ha - z1) - maxf(0.0, hb - z1)
			if absf(d0) < 1e-7 and absf(d1) < 1e-7:
				continue
			q_sum += sla[i] * _integ_lin_sqrt(d0, d1, dz)
		return cd * q_sum * sqrt(2.0 * gravity) / sqrt(loss)
	else:
		var zr: float = float(grid.e_z_ref[e])
		var dh2 := maxf(0.0, ha - zr) - maxf(0.0, hb - zr)
		if absf(dh2) < 1e-6:
			return 0.0
		return cd * float(grid.e_area[e]) * signf(dh2) * sqrt(2.0 * gravity * absf(dh2) / loss)


func _open_area_below(e: int, level_y: float) -> float:
	if int(grid.e_kind[e]) != KIND_LATERAL:
		return float(grid.e_area[e]) if level_y > float(grid.e_z_ref[e]) else 0.0
	var st: int = int(grid.e_slice_start[e])
	var n: int = int(grid.e_slice_count[e])
	var dz: float = float(grid.e_slice_dz[e])
	var slz: PackedFloat64Array = grid.sl_z
	var sla: PackedFloat64Array = grid.sl_area
	var a := 0.0
	for i in range(st, st + n):
		var z0: float = slz[i]
		if level_y >= z0 + dz:
			a += sla[i] * dz
		elif level_y > z0:
			a += sla[i] * (level_y - z0)
	return a


func _lvl_fast_local(s: int, vm: int) -> float:
	var sb: PackedFloat64Array = grid.s_bot
	var sc: PackedFloat64Array = grid.s_cap
	var bs: PackedInt32Array = grid.s_band_start
	var bc: PackedInt32Array = grid.s_band_count
	var bh: PackedFloat64Array = grid.s_band_h
	var bcum: PackedFloat64Array = grid.band_cum_m3
	var target := float(vm) * 1e-6
	var st := int(bs[s])
	var lo := 0
	var hi := int(bc[s]) - 1
	while lo < hi:
		var mid := (lo + hi) >> 1
		if float(bcum[st + mid]) < target:
			lo = mid + 1
		else:
			hi = mid
	var pc := float(bcum[st + lo - 1]) if lo > 0 else 0.0
	var bv := float(bcum[st + lo]) - pc
	var fr := clampf((target - pc) / bv, 0.0, 1.0) if bv > 1e-12 else 0.0
	return float(sb[s]) + (float(lo) + fr) * float(bh[s])


func _uf_find(x: int) -> int:
	var r := x
	while int(uf_parent[r]) != r:
		r = int(uf_parent[r])
	return r


func _uf_union(a: int, b: int) -> void:
	var ra := _uf_find(a)
	var rb := _uf_find(b)
	if ra == rb:
		return
	if ra < rb:
		uf_parent[rb] = ra
	else:
		uf_parent[ra] = rb


static func _vol_up_ml_fast(s: int, y: float, s_bot: PackedFloat64Array, s_cap: PackedFloat64Array, s_cap_ml: PackedInt64Array, s_bs: PackedInt32Array, s_bc: PackedInt32Array, s_bh: PackedFloat64Array, b_cum: PackedFloat64Array) -> float:
	var bot := float(s_bot[s])
	if y <= bot:
		return 0.0
	var cap := float(s_cap[s])
	if y >= cap:
		return float(s_cap_ml[s])
	var st := int(s_bs[s])
	var n := int(s_bc[s])
	var bh := float(s_bh[s])
	var idx_f := (y - bot) / bh
	var bi := int(idx_f)
	if bi >= n:
		return float(s_cap_ml[s])
	var prev_cum := 0.0
	if bi > 0:
		prev_cum = float(b_cum[st + bi - 1])
	var frac := clampf(idx_f - float(bi), 0.0, 1.0)
	var band_v := float(b_cum[st + bi]) - prev_cum
	return (prev_cum + band_v * frac) * 1000000.0


static func _lvl_from_vol_fast(s: int, vm: int, s_bot: PackedFloat64Array, s_cap: PackedFloat64Array, s_cap_ml: PackedInt64Array, s_bs: PackedInt32Array, s_bc: PackedInt32Array, s_bh: PackedFloat64Array, b_cum: PackedFloat64Array) -> float:
	var bot := float(s_bot[s])
	if vm <= 0:
		return bot
	var cm := int(s_cap_ml[s])
	if vm >= cm:
		return float(s_cap[s])
	var target := float(vm) * 1e-6
	var st := int(s_bs[s])
	var n := int(s_bc[s])
	var lo := 0
	var hi := n - 1
	while lo < hi:
		var mid := (lo + hi) >> 1
		if float(b_cum[st + mid]) < target:
			lo = mid + 1
		else:
			hi = mid
	var prev_cum := 0.0
	if lo > 0:
		prev_cum = float(b_cum[st + lo - 1])
	var band_v := float(b_cum[st + lo]) - prev_cum
	var frac := 0.0
	if band_v > 1e-12:
		frac = clampf((target - prev_cum) / band_v, 0.0, 1.0)
	return bot + (float(lo) + frac) * float(s_bh[s])


func _group_vol_up_to(g: int, y: float) -> float:
	var s_bot: PackedFloat64Array = grid.s_bot
	var s_cap: PackedFloat64Array = grid.s_cap
	var s_cap_ml: PackedInt64Array = grid.s_cap_ml
	var s_bs: PackedInt32Array = grid.s_band_start
	var s_bc: PackedInt32Array = grid.s_band_count
	var s_bh: PackedFloat64Array = grid.s_band_h
	var b_cum: PackedFloat64Array = grid.band_cum_m3
	var st := int(g_start[g])
	var en := st + int(g_count[g])
	var sum := 0.0
	for idx in range(st, en):
		var s := int(gm_list[idx])
		if y <= float(s_bot[s]):
			continue
		if y >= float(s_cap[s]):
			sum += float(s_cap_ml[s])
			continue
		var b_start := int(s_bs[s])
		var bh := float(s_bh[s])
		var idx_f := (y - float(s_bot[s])) / bh
		var bi := int(idx_f)
		if bi >= int(s_bc[s]):
			sum += float(s_cap_ml[s])
			continue
		var prev_c := float(b_cum[b_start + bi - 1]) if bi > 0 else 0.0
		var bv := float(b_cum[b_start + bi]) - prev_c
		sum += (prev_c + bv * (idx_f - float(bi))) * 1000000.0
	return sum


func _group_area_at_level(g: int, y: float) -> float:
	var s_bot: PackedFloat64Array = grid.s_bot
	var s_cap: PackedFloat64Array = grid.s_cap
	var s_area_avg: PackedFloat64Array = grid.s_area_avg
	var s_bs: PackedInt32Array = grid.s_band_start
	var s_bc: PackedInt32Array = grid.s_band_count
	var s_bh: PackedFloat64Array = grid.s_band_h
	var b_area: PackedFloat64Array = grid.band_area_m2
	var st := int(g_start[g])
	var n := int(g_count[g])
	var sum := 0.0
	for i in range(st, st + n):
		var s := int(gm_list[i])
		var bot := float(s_bot[s])
		if y <= bot:
			sum += maxf(float(s_area_avg[s]) * 0.25, 0.001)
		elif y >= float(s_cap[s]):
			sum += maxf(float(s_area_avg[s]) * 0.5, 0.001)
		else:
			var bh := float(s_bh[s])
			var bi := clampi(int((y - bot) / bh), 0, int(s_bc[s]) - 1)
			sum += maxf(float(b_area[int(s_bs[s]) + bi]), 0.0005)
	return sum


# Solve exact equilibrium level for group volume total_ml via monotonic bisection (22 iterations).
# When write_vols is true, distributes volumes among member slots so their integer sum equals
# total_ml EXACTLY (bulk residual redistribution in a single pass over slots — never truncates ml).
func _solve_and_apply_group_level(g: int, total_ml: int, write_vols: bool) -> float:
	var st: int = int(g_start[g])
	var n: int = int(g_count[g])
	if n == 0:
		return 0.0
	var s_bot: PackedFloat64Array = grid.s_bot
	var s_cap: PackedFloat64Array = grid.s_cap
	var s_cap_ml: PackedInt64Array = grid.s_cap_ml
	var s_bs: PackedInt32Array = grid.s_band_start
	var s_bc: PackedInt32Array = grid.s_band_count
	var s_bh: PackedFloat64Array = grid.s_band_h
	var b_cum: PackedFloat64Array = grid.band_cum_m3

	var lo_l := float(s_bot[int(gm_list[st])])
	var hi_l := float(s_cap[int(gm_list[st])])
	for i in range(st + 1, st + n):
		lo_l = minf(lo_l, float(s_bot[int(gm_list[i])]))
		hi_l = maxf(hi_l, float(s_cap[int(gm_list[i])]))
	var max_cap_f := float(int(g_max_vol_ml[g]))
	var level := lo_l
	if total_ml <= 0:
		level = lo_l
	elif float(total_ml) >= max_cap_f:
		level = hi_l
	else:
		var l := lo_l
		var h := hi_l
		var target := float(total_ml)
		for _it in 22:
			var m := (l + h) * 0.5
			var vs := 0.0
			for idx in range(st, st + n):
				var s := int(gm_list[idx])
				var bot := float(s_bot[s])
				if m <= bot:
					continue
				if m >= float(s_cap[s]):
					vs += float(s_cap_ml[s])
					continue
				var bs := int(s_bs[s])
				var idx_f := (m - bot) / float(s_bh[s])
				var bi := int(idx_f)
				if bi >= int(s_bc[s]):
					vs += float(s_cap_ml[s])
				else:
					var pc := float(b_cum[bs + bi - 1]) if bi > 0 else 0.0
					vs += (pc + (float(b_cum[bs + bi]) - pc) * (idx_f - float(bi))) * 1000000.0
			if vs < target:
				l = m
			else:
				h = m
		level = (l + h) * 0.5

	if write_vols:
		var new_vols := PackedInt64Array()
		new_vols.resize(n)
		var assigned := 0
		for k in n:
			var s3 := int(gm_list[st + k])
			var vv := 0
			if level > float(s_bot[s3]):
				if level >= float(s_cap[s3]):
					vv = int(s_cap_ml[s3])
				else:
					var bs3 := int(s_bs[s3])
					var idxf := (level - float(s_bot[s3])) / float(s_bh[s3])
					var bi3 := int(idxf)
					if bi3 >= int(s_bc[s3]):
						vv = int(s_cap_ml[s3])
					else:
						var pc3 := float(b_cum[bs3 + bi3 - 1]) if bi3 > 0 else 0.0
						vv = int(round((pc3 + (float(b_cum[bs3 + bi3]) - pc3) * (idxf - float(bi3))) * 1000000.0))
			vv = clampi(vv, 0, int(s_cap_ml[s3]))
			new_vols[k] = vv
			assigned += vv
		var resid := total_ml - assigned
		# Bulk redistribution: each step handles a whole chunk (min of need and room/volume),
		# so one pass over n slots suffices whenever 0 <= total_ml <= sum(caps).
		if resid > 0:
			for k in n:
				if resid == 0:
					break
				var s4 := int(gm_list[st + k])
				var room := int(s_cap_ml[s4]) - int(new_vols[k])
				if room > 0:
					var take := mini(room, resid)
					new_vols[k] += take
					resid -= take
		elif resid < 0:
			var need := -resid
			for k in n:
				if need == 0:
					break
				var have := int(new_vols[k])
				if have > 0:
					var take2 := mini(have, need)
					new_vols[k] -= take2
					need -= take2
		for k in n:
			vol_ml[int(gm_list[st + k])] = new_vols[k]
	return level


# --- Main tick ---

func step() -> void:
	var t0 := Time.get_ticks_usec()
	tick_count += 1
	total_flow_last_step_m3s = 0.0

	# Phase A: external sources.
	for src in sources:
		if not src["enabled"]:
			continue
		var targets: PackedInt32Array = src["targets"]
		if targets.is_empty():
			continue
		var rate: float = float(src["rate_m3s"])
		var tl: float = float(src["target_level"])
		if rate <= 0.0:
			src["last_q_m3s"] = 0.0
			continue
		if tl > -1e8:
			var avg_lvl := 0.0
			for t in targets:
				avg_lvl += float(grid.level_from_vol_ml(t, int(vol_ml[t])))
			avg_lvl /= float(targets.size())
			if avg_lvl >= tl - 0.0005:
				src["last_q_m3s"] = 0.0
				continue
		var acc: float = float(src["rem_ml"]) + rate * tick_dt * ML_PER_M3
		var want_ml := int(floor(acc))
		src["rem_ml"] = acc - float(want_ml)
		if want_ml <= 0:
			continue
		if tl > -1e8:
			var allowed_ml := 0
			for t in targets:
				allowed_ml += maxi(0, int(floor(float(grid.volume_ml_up_to_level(t, tl)) - float(vol_ml[t]))))
			want_ml = mini(want_ml, allowed_ml)
		var added := _add_distributed_ml(targets, want_ml)
		src["delivered_ml"] = int(src["delivered_ml"]) + added
		src["last_q_m3s"] = float(added) / (tick_dt * ML_PER_M3)
		external_poured_ml += added
		if added > 0:
			for t in targets:
				_wake_with_neighbors(t)

	# Phase B1: pumps.
	for pump in pumps:
		if not pump["enabled"]:
			pump["last_q_m3s"] = 0.0
			continue
		var fs: int = int(pump["from_slot"])
		var ts: int = int(pump["to_slot"])
		if fs < 0 or ts < 0 or fs >= vol_ml.size() or ts >= vol_ml.size() or fs == ts:
			pump["last_q_m3s"] = 0.0
			continue
		var acc_p: float = float(pump["rem_ml"]) + float(pump["rate_m3s"]) * tick_dt * ML_PER_M3
		var want_p := maxi(0, int(floor(acc_p)))
		pump["rem_ml"] = acc_p - float(want_p)
		var move_ml := mini(want_p, int(vol_ml[fs]))
		move_ml = mini(move_ml, maxi(0, int(grid.s_cap_ml[ts]) - int(vol_ml[ts])))
		if move_ml > 0:
			vol_ml[fs] -= move_ml
			vol_ml[ts] += move_ml
			pump["moved_ml"] = int(pump["moved_ml"]) + move_ml
			_wake_with_neighbors(fs)
			_wake_with_neighbors(ts)
		pump["last_q_m3s"] = float(move_ml) / (tick_dt * ML_PER_M3)

	# Phase B1b: passive pressure PipeLinks (siphons & culverts) — pairwise integer transfer between slots,
	# driven by Bernoulli-Torricelli head difference between connected water bodies.
	for pipe in pipes:
		if not pipe["enabled"] or not pipe["primed"]:
			pipe["last_q_m3s"] = 0.0
			continue
		var pf: int = int(pipe["from_slot"])
		var pt: int = int(pipe["to_slot"])
		if pf < 0 or pt < 0 or pf >= vol_ml.size() or pt >= vol_ml.size() or pf == pt:
			pipe["last_q_m3s"] = 0.0
			continue
		# Piezometric level of each end: surface of receiver slot's water body (use surface_level_in_column at pos).
		var hf := float(grid.level_from_vol_ml(pf, int(vol_ml[pf])))
		var ht2 := float(grid.level_from_vol_ml(pt, int(vol_ml[pt])))
		# For receiver slot find its local water surface in column even if pipe end above local level:
		var sf_col: int = int(grid.slot_in_column_at_y(grid.column_at_point(pipe["pos_from"]), float((pipe["pos_from"] as Vector3).y)))
		var st_col: int = int(grid.slot_in_column_at_y(grid.column_at_point(pipe["pos_to"]), float((pipe["pos_to"] as Vector3).y)))
		if sf_col >= 0:
			pf = sf_col
			hf = float(grid.level_from_vol_ml(pf, int(vol_ml[pf])))
		if st_col >= 0:
			pt = st_col
			ht2 = float(grid.level_from_vol_ml(pt, int(vol_ml[pt])))
		pipe["from_slot"] = pf
		pipe["to_slot"] = pt
		var dh_p := hf - ht2
		var q_dir := signf(dh_p) # +1 means from -> to; negative means reverse flow to -> from.
		var a_p := float(pipe["area_m2"])
		var k_l := maxf(1.0, float(pipe["k_loss"]))
		var q_m3s := cd * a_p * sqrt(2.0 * gravity * absf(dh_p) / k_l) * q_dir
		var acc_mp := float(pipe["rem_ml"]) + q_m3s * tick_dt * ML_PER_M3
		var t_ml := int(floor(acc_mp)) if acc_mp >= 0.0 else -int(floor(-acc_mp))
		pipe["rem_ml"] = acc_mp - float(t_ml)
		var moved_p := 0
		if t_ml > 0:
			moved_p = mini(t_ml, mini(int(vol_ml[pf]), maxi(0, int(grid.s_cap_ml[pt]) - int(vol_ml[pt]))))
		elif t_ml < 0:
			moved_p = -mini(-t_ml, mini(int(vol_ml[pt]), maxi(0, int(grid.s_cap_ml[pf]) - int(vol_ml[pf]))))
		if moved_p != 0:
			vol_ml[pf] -= moved_p
			vol_ml[pt] += moved_p
			pipe["moved_ml"] = int(pipe["moved_ml"]) + absi(moved_p)
			_wake_with_neighbors(pf)
			_wake_with_neighbors(pt)
		pipe["last_q_m3s"] = float(moved_p) * 1e-6 / tick_dt

	# Phase B2: sinks.
	for sink in sinks:
		if not sink["enabled"]:
			sink["last_q_m3s"] = 0.0
			continue
		var ss: int = int(sink["slot"])
		if ss < 0 or ss >= vol_ml.size():
			sink["last_q_m3s"] = 0.0
			continue
		var tl_s: float = float(sink["target_level"])
		if tl_s > -1e8 and float(grid.level_from_vol_ml(ss, int(vol_ml[ss]))) <= tl_s + 0.0005:
			sink["last_q_m3s"] = 0.0
			continue
		var acc_s: float = float(sink["rem_ml"]) + float(sink["rate_m3s"]) * tick_dt * ML_PER_M3
		var want_s := maxi(0, int(floor(acc_s)))
		sink["rem_ml"] = acc_s - float(want_s)
		var take_ml := mini(want_s, int(vol_ml[ss]))
		if tl_s > -1e8:
			var min_keep := int(ceil(float(grid.volume_ml_up_to_level(ss, tl_s))))
			take_ml = mini(take_ml, maxi(0, int(vol_ml[ss]) - min_keep))
		if take_ml > 0:
			vol_ml[ss] -= take_ml
			external_drained_ml += take_ml
			sink["removed_ml"] = int(sink["removed_ml"]) + take_ml
			_wake_with_neighbors(ss)
		sink["last_q_m3s"] = float(take_ml) / (tick_dt * ML_PER_M3)

	var sum_pre_internal := total_volume_ml()
	# Fast sleeping-state early exit: with zero active slots and no active external controllers/advection
	# internal water state cannot change; avoids allocating group/sleep dictionaries on sleeping lakes.
	if active_list.is_empty():
		var ext_busy := false
		for src_e in sources:
			if src_e["enabled"]:
				ext_busy = true
				break
		if not ext_busy:
			for pmp_e in pumps:
				if pmp_e["enabled"]:
					ext_busy = true
					break
		if not ext_busy:
			for ppe_e in pipes:
				if ppe_e["enabled"] and ppe_e["primed"]:
					ext_busy = true
					break
		if not ext_busy:
			for snk_e in sinks:
				if snk_e["enabled"]:
					ext_busy = true
					break
		if not ext_busy:
			for zn_e in flow_zones:
				if zn_e["enabled"] and zn_e["advect"]:
					ext_busy = true
					break
		if not ext_busy:
			last_candidate_edges = 0
			last_group_count = 0
			last_pair_count = 0
			last_tick_ms = float(Time.get_ticks_usec() - t0) * 0.001
			return

	# Phase C: candidate edges and involved slots.
	var g_ea: PackedInt32Array = grid.e_a
	var g_eb: PackedInt32Array = grid.e_b
	var g_ekind: PackedByteArray = grid.e_kind
	var g_sbot: PackedFloat64Array = grid.s_bot
	var g_scap: PackedFloat64Array = grid.s_cap
	var g_scapml: PackedInt64Array = grid.s_cap_ml
	var g_eopen: PackedFloat64Array = grid.e_open_ratio
	var g_ebas: PackedByteArray = grid.e_open_bas
	var g_edir: PackedVector3Array = grid.e_dir
	var g_adj_start: PackedInt32Array = grid.adj_start
	var g_adj_edge: PackedInt32Array = grid.adj_edge

	_edge_serial += 1
	_root_serial += 1
	var candidate_edges := PackedInt32Array()
	var involved_slots := PackedInt32Array()
	var active_snapshot := active_list.duplicate()
	for s in active_snapshot:
		var st: int = int(g_adj_start[s])
		var en: int = int(g_adj_start[s + 1])
		for k in range(st, en):
			var e: int = int(g_adj_edge[k])
			if edge_stamp[e] != _edge_serial:
				edge_stamp[e] = _edge_serial
				candidate_edges.append(e)
	for zone in flow_zones:
		if zone["enabled"] and zone["advect"]:
			var zedges: PackedInt32Array = zone["edges"]
			for e in zedges:
				if edge_stamp[e] != _edge_serial:
					edge_stamp[e] = _edge_serial
					candidate_edges.append(e)
	candidate_edges.sort()
	last_candidate_edges = candidate_edges.size()

	for s in active_snapshot:
		if slot_involved[s] == 0:
			slot_involved[s] = 1
			involved_slots.append(s)
	for e in candidate_edges:
		var a: int = int(g_ea[e])
		var b: int = int(g_eb[e])
		if slot_involved[a] == 0:
			slot_involved[a] = 1
			involved_slots.append(a)
		if slot_involved[b] == 0:
			slot_involved[b] = 1
			involved_slots.append(b)
	involved_slots.sort()

	for s in involved_slots:
		uf_parent[s] = s

	# Merge wet slots joined by wide-open submerged interfaces (inline root find, no method call per edge).
	var slz_l: PackedFloat64Array = grid.sl_z
	var sla_l: PackedFloat64Array = grid.sl_area
	for e in candidate_edges:
		if int(g_ekind[e]) != KIND_LATERAL or int(g_ebas[e]) == 0:
			continue
		var a: int = int(g_ea[e])
		var b: int = int(g_eb[e])
		var va := int(vol_ml[a])
		var vb := int(vol_ml[b])
		if va <= 0 and vb <= 0:
			continue
		# Inline root find with path halving.
		var ra := a
		while int(uf_parent[ra]) != ra:
			uf_parent[ra] = uf_parent[uf_parent[ra]]
			ra = int(uf_parent[ra])
		var rb := b
		while int(uf_parent[rb]) != rb:
			uf_parent[rb] = uf_parent[uf_parent[rb]]
			rb = int(uf_parent[rb])
		if ra == rb:
			continue
		var ha := float(g_sbot[a]) if va <= 0 else (float(g_scap[a]) if va >= int(g_scapml[a]) else _lvl_fast_local(a, va))
		var hb := float(g_sbot[b]) if vb <= 0 else (float(g_scap[b]) if vb >= int(g_scapml[b]) else _lvl_fast_local(b, vb))
		var lo_ov := maxf(float(g_sbot[a]), float(g_sbot[b]))
		var hi_ov := minf(float(g_scap[a]), float(g_scap[b]))
		if hi_ov <= lo_ov + 0.04:
			continue
		var hi_head := maxf(ha, hb)
		if hi_head <= lo_ov + 0.01:
			continue
		if va > 0 and vb > 0 and absf(ha - hb) > merge_level_tol:
			continue
		var st_s: int = int(grid.e_slice_start[e])
		var n_s: int = int(grid.e_slice_count[e])
		var dz_s: float = float(grid.e_slice_dz[e])
		var area_c := 0.0
		for si in range(st_s, st_s + n_s):
			var z0 := float(slz_l[si])
			if hi_head >= z0 + dz_s:
				area_c += float(sla_l[si]) * dz_s
			elif hi_head > z0:
				area_c += float(sla_l[si]) * (hi_head - z0)
		if area_c >= 0.08:
			if ra < rb:
				uf_parent[rb] = ra
			else:
				uf_parent[ra] = rb

	# Single-pass canonical group numbering (involved_slots sorted ascending -> roots met in min-slot order).
	var num_groups := 0
	for gid in 0:
		g_counts[gid] = 0
	for s in involved_slots:
		g_counts[s] = 0 # reuse g_counts? no, group ids count later — zero group slots below by group index after
	# Assign group index directly and count group sizes cleanly:
	num_groups = 0
	for s in involved_slots:
		var gid: int = 0
		if int(vol_ml[s]) > 0:
			var r := s
			while int(uf_parent[r]) != r:
				uf_parent[r] = uf_parent[uf_parent[r]]
				r = int(uf_parent[r])
			if int(root_gid_stamp[r]) != _root_serial:
				root_gid_stamp[r] = _root_serial
				root_gid[r] = num_groups
				g_counts[num_groups] = 0
				num_groups += 1
			gid = int(root_gid[r])
		else:
			gid = num_groups
			g_counts[num_groups] = 0
			num_groups += 1
		slot_group[s] = gid
		g_counts[gid] = int(g_counts[gid]) + 1

	var offset := 0
	for gid in num_groups:
		g_start[gid] = offset
		g_count[gid] = int(g_counts[gid])
		offset += int(g_counts[gid])
	var cursor := g_start.slice(0, num_groups)
	for s in involved_slots:
		var gid2: int = int(slot_group[s])
		gm_list[int(cursor[gid2])] = s
		cursor[gid2] = int(cursor[gid2]) + 1

	last_group_count = num_groups
	if num_groups == 0:
		last_internal_leak_ml = total_volume_ml() - sum_pre_internal
		_clear_active_and_sleep(t0, active_snapshot, involved_slots)
		for s in involved_slots:
			slot_involved[s] = 0
			slot_group[s] = -1
		return

	for gid in num_groups:
		var st: int = int(g_start[gid])
		var n: int = int(g_count[gid])
		var vsum := 0
		var csum: int = 0
		for i in range(st, st + n):
			var s := int(gm_list[i])
			vsum += int(vol_ml[s])
			csum += int(g_scapml[s])
		gv_old[gid] = vsum
		gv_work[gid] = vsum
		g_max_vol_ml[gid] = csum
		g_flow_vec[gid] = Vector3.ZERO
		g_flow_w[gid] = 0.0
		g_level[gid] = _solve_and_apply_group_level(gid, vsum, true)
		g_area_now[gid] = maxf(_group_area_at_level(gid, g_level[gid]), 0.05)
		var full_flag: bool = vsum >= int(g_max_vol_ml[gid]) and int(g_max_vol_ml[gid]) > 0
		g_full[gid] = 1 if full_flag else 0
		var rep_s := int(gm_list[int(g_start[gid])])
		if full_flag and float(s_press_warm[rep_s]) >= float(g_sbot[rep_s]):
			gh_head[gid] = maxf(float(g_level[gid]), float(s_press_warm[rep_s]))
		else:
			gh_head[gid] = float(g_level[gid])

	# Aggregate boundary edges between different groups into canonical CSR pairs (no COW array copies).
	var pair_index_map := {}
	var pair_ga := PackedInt32Array()
	var pair_gb := PackedInt32Array()
	var pair_key_arr := PackedInt64Array()
	for e in candidate_edges:
		var a: int = int(g_ea[e])
		var b: int = int(g_eb[e])
		var sa := int(slot_group[a])
		var sb := int(slot_group[b])
		if sa == sb:
			e_q[e] = 0.0
			continue
		var ga := mini(sa, sb)
		var gb := maxi(sa, sb)
		var key: int = int(ga) * 1000000 + int(gb)
		if not pair_index_map.has(key):
			var idx_new := pair_ga.size()
			pair_index_map[key] = idx_new
			pair_ga.append(ga)
			pair_gb.append(gb)
			pair_key_arr.append(key)
	# Two-pass CSR edge lists per pair (pairs indexed in discovery order pi).
	var n_pairs := pair_ga.size()
	var p_counts := PackedInt32Array()
	p_counts.resize(n_pairs)
	p_counts.fill(0)
	for e in candidate_edges:
		var sa2 := int(slot_group[int(g_ea[e])])
		var sb2 := int(slot_group[int(g_eb[e])])
		if sa2 == sb2:
			continue
		var ga2 := mini(sa2, sb2)
		var gb2 := maxi(sa2, sb2)
		var k2: int = int(ga2) * 1000000 + int(gb2)
		var pi2: int = int(pair_index_map[k2])
		p_counts[pi2] = int(p_counts[pi2]) + 1
	var p_start := PackedInt32Array()
	p_start.resize(n_pairs)
	var p_off := 0
	for pi in n_pairs:
		p_start[pi] = p_off
		p_off += int(p_counts[pi])
	var p_edges := PackedInt32Array()
	p_edges.resize(p_off)
	var p_cursor := p_start.duplicate()
	for e2 in candidate_edges:
		var sa3 := int(slot_group[int(g_ea[e2])])
		var sb3 := int(slot_group[int(g_eb[e2])])
		if sa3 == sb3:
			continue
		var ga3 := mini(sa3, sb3)
		var gb3 := maxi(sa3, sb3)
		var k3: int = int(ga3) * 1000000 + int(gb3)
		var pi3: int = int(pair_index_map[k3])
		p_edges[int(p_cursor[pi3])] = e2
		p_cursor[pi3] = int(p_cursor[pi3]) + 1

	var sorted_keys := pair_key_arr.duplicate()
	sorted_keys.sort()
	var proposed_t := PackedInt64Array()
	proposed_t.resize(n_pairs)
	proposed_t.fill(0)
	var sorted_pi := PackedInt32Array()
	sorted_pi.resize(n_pairs)
	var alpha := 1.0 - exp(-tick_dt / maxf(tau_flow_s, 0.005))
	last_pair_count = n_pairs

	# Compute linear conductances per pair for pressure head relaxation in saturated (full) pipe groups.
	var pair_c := PackedFloat64Array()
	pair_c.resize(n_pairs)
	pair_c.fill(0.0)
	for pi in n_pairs:
		var cs := 0.0
		var st_e: int = int(p_start[pi])
		var n_e: int = int(p_counts[pi])
		for ie in range(st_e, st_e + n_e):
			cs += float(e_c_lin[int(p_edges[ie])])
		pair_c[pi] = maxf(cs, 0.01)

	# Gauss-Seidel pressure head relaxation on full groups (open groups keep their free-surface level pinned).
	var has_full := false
	for gid in num_groups:
		if g_full[gid] != 0:
			has_full = true
			break
	if has_full and n_pairs > 0:
		var node_csum := PackedFloat64Array()
		node_csum.resize(num_groups)
		var node_wh := PackedFloat64Array()
		node_wh.resize(num_groups)
		for _sw2 in 25:
			for gid in num_groups:
				node_csum[gid] = 0.0
				node_wh[gid] = 0.0
			for pi in n_pairs:
				var ga2: int = int(pair_ga[pi])
				var gb2: int = int(pair_gb[pi])
				var cp: float = float(pair_c[pi])
				if g_full[gb2] != 0:
					node_csum[gb2] += cp
					node_wh[gb2] += cp * float(gh_head[ga2])
				if g_full[ga2] != 0:
					node_csum[ga2] += cp
					node_wh[ga2] += cp * float(gh_head[gb2])
			# SOR over-relaxation on full pipe nodes.
			for gid in num_groups:
				if g_full[gid] != 0 and float(node_csum[gid]) > 1e-9:
					var h_target := float(node_wh[gid]) / float(node_csum[gid])
					gh_head[gid] = float(gh_head[gid]) + 1.4 * (h_target - float(gh_head[gid]))

	# Sequential Gauss-Seidel pairwise flux relaxation on working group volumes & levels.
	# Pairs processed in canonical sorted order (sorted_keys ascending). Each pair reads CURRENT working
	# levels of its two groups, computes flux (dissipative head/Torricelli/linear pipe conductance), limits
	# to source volume, destination room and non-overshoot of pair equilibrium, applies immediately on
	# gv_work and updates working levels. Strictly dissipative for any neighbour degree -> no limit cycles.
	var work_lvl := PackedFloat64Array()
	work_lvl.resize(num_groups)
	for gid in num_groups:
		work_lvl[gid] = float(g_level[gid])
		gv_work[gid] = int(gv_old[gid])
	# Working heads start from group free-surface levels (full groups use SOR pipe head snapshot, updated on transfer too).
	var work_head := PackedFloat64Array()
	work_head.resize(num_groups)
	for gid in num_groups:
		work_head[gid] = float(gh_head[gid])

	# Remainder array in sorted pair position order (persist via small Dictionary of sorted pair keys for exact fractional ml carry).
	var t_int := PackedInt64Array()
	t_int.resize(n_pairs)
	t_int.fill(0)
	var rem_map := {}
	for key_r in sorted_keys:
		rem_map[int(key_r)] = 0.0

	var moved_sum := 0.0
	for si in n_pairs:
		var key_s: int = int(sorted_keys[si])
		rem_map[key_s] = float(rem_map[key_s])
		var pi: int = int(pair_index_map[key_s])
		sorted_pi[si] = pi
		var ga: int = int(pair_ga[pi])
		var gb: int = int(pair_gb[pi])
		var pe_st: int = int(p_start[pi])
		var pe_n: int = int(p_counts[pi])
		var ha_w := float(work_head[ga])
		var hb_w := float(work_head[gb])
		var pipe_pair := (g_full[ga] != 0 or g_full[gb] != 0)
		var has_vert := false
		var has_zone := false
		var q_pair := 0.0

		if pipe_pair:
			# Linear pipe network flux consistent with pressure heads (throughput-capable on full groups).
			q_pair = float(pair_c[pi]) * (ha_w - hb_w)
		else:
			for ie in range(pe_st, pe_st + pe_n):
				var e: int = int(p_edges[ie])
				var id_a: int = int(g_ea[e])
				var id_b: int = int(g_eb[e])
				var gid_a: int = int(slot_group[id_a])
				var gid_b: int = int(slot_group[id_b])
				if int(g_ekind[e]) == KIND_VERTICAL:
					has_vert = true
				var h_ea := float(work_head[gid_a])
				var h_eb := float(work_head[gid_b])
				var is_open_basin: bool = int(g_ekind[e]) == KIND_LATERAL and int(g_ebas[e]) == 1
				var q_ab := 0.0
				if is_open_basin:
					var dh_ab := h_ea - h_eb
					if absf(dh_ab) > 1e-6:
						var a_open_hi := _open_area_below(e, maxf(h_ea, h_eb))
						if a_open_hi > 0.001:
							q_ab = signf(dh_ab) * sqrt(gravity * absf(dh_ab)) * a_open_hi * 0.7
				else:
					q_ab = _q_for_levels(e, h_ea, h_eb)
				for zone in flow_zones:
					if zone["enabled"] and zone["advect"] and int(g_ekind[e]) == KIND_LATERAL and _zone_has_edge(zone, e):
						var zvel: Vector3 = zone["velocity"]
						var u_along := zvel.dot(g_edir[e])
						var a_wet := _open_area_below(e, minf(h_ea, h_eb))
						q_ab += u_along * a_wet * 0.5
						has_zone = true
				# Orient into pair direction (ga -> gb):
				q_pair += q_ab if gid_a == ga else -q_ab

		# Convert flow rate to ml with fractional remainder per sorted pair key.
		var acc_m := float(rem_map[key_s]) + q_pair * tick_dt * ML_PER_M3
		var t_des := int(floor(acc_m)) if acc_m >= 0.0 else -int(floor(-acc_m))
		rem_map[key_s] = acc_m - float(t_des)

		# Limits for non-pipe (free surface / sill / vertical) pairs: source available, dest room, non-overshoot.
		var t_apply := 0
		if pipe_pair:
			# Pipe group interior may pass flow through full volumes; coordinate-descent + exact sum pass below fixes bounds.
			t_apply = t_des
		else:
			if t_des > 0:
				t_apply = mini(t_des, mini(int(gv_work[ga]), maxi(0, int(g_max_vol_ml[gb]) - int(gv_work[gb]))))
			elif t_des < 0:
				t_apply = -mini(-t_des, mini(int(gv_work[gb]), maxi(0, int(g_max_vol_ml[ga]) - int(gv_work[ga]))))
			# Non-overshoot on working levels for pure lateral non-advection pairs.
			if not has_vert and not has_zone and t_apply != 0:
				var dhw := float(work_lvl[ga]) - float(work_lvl[gb])
				if dhw * (1.0 if t_apply > 0 else -1.0) < 0.0:
					t_apply = 0
				else:
					var a_ga := maxf(float(g_area_now[ga]), 0.05)
					var a_gb := maxf(float(g_area_now[gb]), 0.05)
					var m_eq := int(absf(dhw) * (a_ga * a_gb) / (a_ga + a_gb) * 1000000.0 * 0.85)
					if absi(t_apply) > m_eq:
						t_apply = m_eq if t_apply > 0 else -m_eq

		if t_apply != 0:
			t_int[si] = t_apply
			gv_work[ga] -= t_apply
			gv_work[gb] += t_apply
			var dv_m3 := float(t_apply) * 1e-6
			# Update working levels and working heads of non-full groups immediately.
			if g_full[ga] == 0:
				work_lvl[ga] = float(work_lvl[ga]) - dv_m3 / maxf(float(g_area_now[ga]), 0.05)
				work_head[ga] = float(work_lvl[ga])
			if g_full[gb] == 0:
				work_lvl[gb] = float(work_lvl[gb]) + dv_m3 / maxf(float(g_area_now[gb]), 0.05)
				work_head[gb] = float(work_lvl[gb])
			moved_sum += absf(float(t_apply))
			# Record boundary flow visual vector on groups.
			var vdir := Vector3.ZERO
			if pe_n > 0:
				var e_first: int = int(p_edges[pe_st])
				vdir = (g_edir[e_first] as Vector3)
				if int(slot_group[int(g_ea[e_first])]) != ga:
					vdir = -vdir
			var fdir := vdir * (signf(float(t_apply)) * clampf(absf(float(t_apply)) * 1e-6 / tick_dt, 0.0, 8.0))
			g_flow_vec[ga] += fdir
			g_flow_w[ga] += 1.0
			g_flow_vec[gb] += fdir
			g_flow_w[gb] += 1.0

	# Integer coordinate-descent box bounds only for pairs involving full pipes where throughput was unconstrained
	# (operates on pair transfer list rebuilt from gv_work delta only for pairs that can absorb tiny corrections):
	# Simplest exact pairwise application of net gv_work changes through a canonical pair sweep preserving bounds:
	# Since pairwise conservation already holds on gv_work, apply non-overshooting net group transfer fix using
	# _apply_group_box_exact_sum() helper on pair basis t_pair = t_apply recorded per pair.
	# Final integer bound polish on pipe pairs (only pairs whose endpoints violate bounds are touched):
	for _pol in 40:
		var any_v := false
		for si in n_pairs:
			var pi_p: int = int(sorted_pi[si])
			var ga_p: int = int(pair_ga[pi_p])
			var gb_p: int = int(pair_gb[pi_p])
			var va_p: int = int(gv_work[ga_p])
			var vb_p: int = int(gv_work[gb_p])
			var ua_p: int = int(g_max_vol_ml[ga_p])
			var ub_p: int = int(g_max_vol_ml[gb_p])
			if va_p >= 0 and va_p <= ua_p and vb_p >= 0 and vb_p <= ub_p:
				continue
			var d_best := _best_pair_delta(va_p, vb_p, ua_p, ub_p)
			if d_best != 0:
				t_int[si] = int(t_int[si]) + d_best
				gv_work[ga_p] -= d_best
				gv_work[gb_p] += d_best
				any_v = true
		if not any_v:
			break

	# Hard sum-preserving box invariant (guarantees exact ml conservation unconditionally):
	var sum_gv_old_all := 0
	var sum_gv_clamped := 0
	for gid in num_groups:
		sum_gv_old_all += int(gv_old[gid])
		var vc := clampi(int(gv_work[gid]), 0, int(g_max_vol_ml[gid]))
		gv_work[gid] = vc
		sum_gv_clamped += vc
	var diff_sum := sum_gv_old_all - sum_gv_clamped
	if diff_sum > 0:
		for gid in num_groups:
			if diff_sum == 0:
				break
			var room_g := int(g_max_vol_ml[gid]) - int(gv_work[gid])
			if room_g > 0:
				var add_g := mini(room_g, diff_sum)
				gv_work[gid] += add_g
				diff_sum -= add_g
	elif diff_sum < 0:
		var take_s := -diff_sum
		for gid in num_groups:
			if take_s == 0:
				break
			var have_g := int(gv_work[gid])
			if have_g > 0:
				var rem_g := mini(have_g, take_s)
				gv_work[gid] -= rem_g
				take_s -= rem_g

	total_flow_last_step_m3s = moved_sum * 1e-6 / tick_dt

	# Re-level changed groups from new total volume and write member volumes.
	for gid in num_groups:
		var v_now: int = int(gv_work[gid])
		var dv: int = absi(v_now - int(gv_old[gid]))
		var old_lvl: float = float(g_level[gid])
		if dv != 0:
			g_level[gid] = _solve_and_apply_group_level(gid, v_now, true)
			g_area_now[gid] = maxf(_group_area_at_level(gid, g_level[gid]), 0.05)
		var d_level := absf(float(g_level[gid]) - old_lvl)
		var fv := Vector3.ZERO
		if int(g_flow_w[gid]) > 0.0:
			fv = g_flow_vec[gid] / float(g_flow_w[gid])
		var st: int = int(g_start[gid])
		var n: int = int(g_count[gid])
		for i in range(st, st + n):
			var s := int(gm_list[i])
			s_group_dv[s] = dv
			s_group_dl[s] = d_level
			s_press_warm[s] = float(g_level[gid]) if g_full[gid] == 0 else maxf(float(gh_head[gid]), float(g_level[gid]))
			var wet_s: bool = int(vol_ml[s]) > 0
			var zone_v := _zone_velocity_at(grid.s_pos[s], wet_s)
			s_flow[s] = (fv + zone_v) if wet_s else Vector3.ZERO

	last_internal_leak_ml = total_volume_ml() - sum_pre_internal
	_clear_active_and_sleep(t0, active_snapshot, involved_slots)
	for s in involved_slots:
		slot_involved[s] = 0
		slot_group[s] = -1


static func _v_loss_m2(v: int, u: int) -> float:
	var vm := float(v) * 1e-6
	var um := float(u) * 1e-6
	if vm < 0.0:
		return vm * vm
	if vm > um:
		var ex := vm - um
		return ex * ex
	return 0.0


static func _best_pair_delta(va: int, vb: int, ua: int, ub: int) -> int:
	# Along va' = va - d and vb' = vb + d, kink points are at va' in {0, ua} and vb' in {0, ub}.
	var c0 := va
	var c1 := va - ua
	var c2 := -vb
	var c3 := ub - vb
	var best_d := 0
	var best_l := _v_loss_m2(va, ua) + _v_loss_m2(vb, ub)
	for d_c in [c0, c1, c2, c3]:
		var l := _v_loss_m2(va - d_c, ua) + _v_loss_m2(vb + d_c, ub)
		if l < best_l - 1e-15:
			best_l = l
			best_d = d_c
	return best_d


func _group_center(g: int) -> Vector3:
	var st: int = int(g_start[g])
	var n: int = int(g_count[g])
	var sum := Vector3.ZERO
	for i in range(st, st + n):
		sum += grid.s_pos[int(gm_list[i])]
	return sum / float(maxi(1, n))


func _clear_active_and_sleep(_t0: int, active_snapshot: PackedInt32Array, involved_slots: PackedInt32Array) -> void:
	# Candidate set for activity update = active_snapshot union involved_slots (deduplicated via active_flag).
	# Build deterministic sorted union of active_snapshot and involved slots marked in cand via slot_involved flag.
	var check_set := {}
	for s in active_snapshot:
		check_set[s] = true
	for s in involved_slots:
		check_set[s] = true
	for s in active_snapshot:
		active_flag[s] = 1
	for s in involved_slots:
		active_flag[s] = 1
	# Also keep any slots woken externally that are not in involved_slots (already appended to active_list via _wake_slot).
	for s in active_list:
		check_set[s] = true
	var keys_arr := check_set.keys()
	keys_arr.sort()
	# Reset active flags cleanly.
	for s in active_list:
		active_flag[s] = 0
	for k in keys_arr:
		active_flag[int(k)] = 0
	var next_active := PackedInt32Array()
	for k in keys_arr:
		var s := int(k)
		if float(s_group_dl[s]) >= level_sleep_rate or s_woken_flag[s] != 0:
			s_idle_ticks[s] = 0
		else:
			s_idle_ticks[s] += 1
		s_woken_flag[s] = 0
		if int(s_idle_ticks[s]) < sleep_ticks or _slot_in_active_flow_zone(s):
			active_flag[s] = 1
			next_active.append(s)
		else:
			s_flow[s] = Vector3.ZERO
	active_list = next_active
	last_tick_ms = float(Time.get_ticks_usec() - _t0) * 0.001


func _zone_has_edge(zone: Dictionary, e: int) -> bool:
	var arr: PackedInt32Array = zone["edges"]
	for x in arr:
		if int(x) == e:
			return true
	return false


func _slot_in_active_flow_zone(s: int) -> bool:
	if int(vol_ml[s]) <= 0:
		return false
	var p: Vector3 = grid.s_pos[s]
	for zone in flow_zones:
		if zone["enabled"] and (zone["box"] as AABB).has_point(p):
			return true
	return false


func _zone_velocity_at(p: Vector3, in_water: bool) -> Vector3:
	if not in_water:
		return Vector3.ZERO
	var sum := Vector3.ZERO
	for zone in flow_zones:
		if zone["enabled"] and (zone["box"] as AABB).has_point(p):
			sum += zone["velocity"] as Vector3
	return sum


func count_wet_slots() -> int:
	var wet := 0
	for v in vol_ml:
		if int(v) > 0:
			wet += 1
	return wet


func count_sleeping_wet() -> int:
	return maxi(0, count_wet_slots() - active_list.size())


func _add_distributed_ml(targets: PackedInt32Array, amount_ml: int) -> int:
	if targets.is_empty() or amount_ml <= 0:
		return 0
	var n := targets.size()
	var base := amount_ml / n
	var rem := amount_ml % n
	var added := 0
	for i in n:
		var t: int = int(targets[i])
		var share := base + (1 if i < rem else 0)
		share = mini(share, maxi(0, int(grid.s_cap_ml[t]) - int(vol_ml[t])))
		vol_ml[t] += share
		added += share
	return added


# --- Instant volume/level operations via hypsometry ---

func _slots_in_box(box: AABB) -> PackedInt32Array:
	var out := PackedInt32Array()
	for s in range(grid.s_bot.size()):
		var p: Vector3 = grid.s_pos[s]
		if p.x >= box.position.x and p.x <= box.end.x and p.z >= box.position.z and p.z <= box.end.z:
			if float(grid.s_cap[s]) > box.position.y and float(grid.s_bot[s]) < box.end.y:
				out.append(s)
	out.sort()
	return out


func _distribute_volume_over_slots(slots: PackedInt32Array, target_total_ml: int, fixed_level := -1e9) -> Dictionary:
	if slots.is_empty():
		return {"level": 0.0, "actual_ml": 0, "delta_ml": 0, "unplaced_ml": maxi(0, target_total_ml)}
	var before := 0
	for s in slots:
		before += int(vol_ml[s])

	var n := slots.size()
	var new_vols := PackedInt64Array()
	new_vols.resize(n)
	new_vols.fill(0)

	var lo_level := float(grid.s_bot[slots[0]])
	var hi_level := float(grid.s_cap[slots[0]])
	for s in slots:
		lo_level = minf(lo_level, float(grid.s_bot[s]))
		hi_level = maxf(hi_level, float(grid.s_cap[s]))

	var level := lo_level
	if fixed_level > -1e8:
		level = fixed_level
		for i in n:
			new_vols[i] = clampi(int(round(float(grid.volume_ml_up_to_level(slots[i], level)))), 0, int(grid.s_cap_ml[slots[i]]))
	else:
		var max_cap_sum := 0.0
		for s in slots:
			max_cap_sum += float(grid.s_cap_ml[s])
		if float(target_total_ml) >= max_cap_sum:
			level = hi_level
			for i in n:
				new_vols[i] = int(grid.s_cap_ml[slots[i]])
		else:
			var l := lo_level
			var h := hi_level
			for _it in 24:
				var m := (l + h) * 0.5
				var vsum := 0.0
				for s in slots:
					vsum += float(grid.volume_ml_up_to_level(s, m))
				if vsum < float(target_total_ml):
					l = m
				else:
					h = m
			level = (l + h) * 0.5
			var sum_assigned := 0
			for i in n:
				var vv := clampi(int(round(float(grid.volume_ml_up_to_level(slots[i], level)))), 0, int(grid.s_cap_ml[slots[i]]))
				new_vols[i] = vv
				sum_assigned += vv
			var resid := target_total_ml - sum_assigned
			var guard := 0
			while resid != 0 and guard < n * 256 + 64:
				guard += 1
				var changed := false
				for i in n:
					if resid == 0:
						break
					if resid > 0 and new_vols[i] < int(grid.s_cap_ml[slots[i]]):
						new_vols[i] += 1
						resid -= 1
						changed = true
					elif resid < 0 and new_vols[i] > 0:
						new_vols[i] -= 1
						resid += 1
						changed = true
				if not changed:
					break

	var after := 0
	for i in n:
		var t := slots[i]
		after += int(new_vols[i])
		vol_ml[t] = new_vols[i]
		_wake_with_neighbors(t)

	var delta := after - before
	if delta > 0:
		external_poured_ml += delta
	elif delta < 0:
		external_drained_ml += -delta
	var unplaced := maxi(0, target_total_ml - after)
	return {"level": level, "actual_ml": after, "delta_ml": delta, "unplaced_ml": unplaced}


func pour_volume_in_box(box: AABB, volume_m3: float) -> Dictionary:
	var slots := _slots_in_box(box)
	var cur := 0
	for s in slots:
		cur += int(vol_ml[s])
	var want := cur + int(round(volume_m3 * ML_PER_M3))
	return _distribute_volume_over_slots(slots, want)


func set_level_in_box(box: AABB, level_y: float) -> Dictionary:
	var slots := _slots_in_box(box)
	var target_vol := 0.0
	for s in slots:
		target_vol += float(grid.volume_ml_up_to_level(s, level_y))
	return _distribute_volume_over_slots(slots, int(round(target_vol)), level_y)


func drain_volume_in_box(box: AABB, volume_m3: float) -> Dictionary:
	var slots := _slots_in_box(box)
	var cur := 0
	for s in slots:
		cur += int(vol_ml[s])
	var want := maxi(0, cur - int(round(volume_m3 * ML_PER_M3)))
	return _distribute_volume_over_slots(slots, want)


# --- Geometry change with exact volume preservation ---

func rebuild_geometry(new_field, new_grid) -> void:
	var old_grid = grid
	var old_vol := vol_ml.duplicate()
	var sum_old: int = 0
	for v in old_vol:
		sum_old += v

	field = new_field
	grid = new_grid
	_init_arrays()

	for old_s in range(old_grid.s_bot.size()):
		var ov := int(old_vol[old_s])
		if ov <= 0:
			continue
		var oc: int = int(old_grid.s_col[old_s])
		var onx: int = int(old_grid.nx)
		var ocx := float(old_grid.origin_x) + (float(oc % onx) + 0.5) * float(old_grid.dx)
		var ocz := float(old_grid.origin_z) + (float(oc / onx) + 0.5) * float(old_grid.dx)
		var o_bot := float(old_grid.s_bot[old_s])
		var o_level := float(old_grid.level_from_vol_ml(old_s, ov))
		var o_top := maxf(o_bot + 0.05, minf(o_level, float(old_grid.s_cap[old_s])))

		var cand_all := PackedInt32Array()
		var w_all := PackedFloat64Array()
		for radius in [1, 2, 4]:
			cand_all = PackedInt32Array()
			w_all = PackedFloat64Array()
			var icx := int(floor((ocx - float(new_grid.origin_x)) / float(new_grid.dx)))
			var icz := int(floor((ocz - float(new_grid.origin_z)) / float(new_grid.dx)))
			for dz_i in range(-radius, radius + 1):
				for dx_i in range(-radius, radius + 1):
					var cx_i := icx + dx_i
					var cz_i := icz + dz_i
					if cx_i < 0 or cx_i >= int(new_grid.nx) or cz_i < 0 or cz_i >= int(new_grid.nz):
						continue
					var nci := cz_i * int(new_grid.nx) + cx_i
					var first := int(new_grid.col_first[nci])
					var cnt := int(new_grid.col_count[nci])
					for k in range(first, first + cnt):
						if int(new_grid.s_cap_ml[k]) <= 0:
							continue
						var nb := float(new_grid.s_bot[k])
						var nc := float(new_grid.s_cap[k])
						var ov_lo := maxf(o_bot, nb)
						var ov_hi := minf(o_top, nc)
						var v_overlap := maxf(0.0, ov_hi - ov_lo) * float(new_grid.s_area_avg[k])
						var dist_xz := absf(float(dx_i)) + absf(float(dz_i))
						var base_w := v_overlap * 10.0
						if nb < o_level + 0.5 and base_w < 0.05:
							base_w = 0.2 * float(new_grid.s_area_avg[k]) / (1.0 + float(dist_xz))
						if base_w > 1e-6:
							cand_all.append(k)
							w_all.append(base_w)
			if not cand_all.is_empty():
				var room := 0.0
				for k in cand_all:
					room += float(int(new_grid.s_cap_ml[k]) - int(vol_ml[k]))
				if room >= float(ov) or radius == 4:
					break

		if cand_all.is_empty():
			var best := -1
			var best_d := 1e18
			for k in range(new_grid.s_bot.size()):
				if int(new_grid.s_cap_ml[k]) <= int(vol_ml[k]):
					continue
				var dd: float = (grid.s_pos[k] as Vector3).distance_squared_to(Vector3(ocx, o_level, ocz))
				if dd < best_d:
					best_d = dd
					best = k
			if best >= 0:
				cand_all.append(best)
				w_all.append(1.0)

		var wsum := 0.0
		for w in w_all:
			wsum += w
		var vc := cand_all.size()
		if vc == 0 or wsum <= 0.0:
			continue
		var parts := PackedInt64Array()
		var rems := PackedFloat64Array()
		parts.resize(vc)
		rems.resize(vc)
		var psum := 0
		for i in vc:
			var exact_v := float(ov) * (float(w_all[i]) / wsum)
			var fl := int(floor(exact_v))
			parts[i] = fl
			rems[i] = exact_v - float(fl)
			psum += fl
		var left := ov - psum
		var bonus_given := PackedByteArray()
		bonus_given.resize(vc)
		bonus_given.fill(0)
		for _b in left:
			var bk := -1
			var bf := -1.0
			var bid := 1 << 30
			for i in vc:
				if bonus_given[i] == 0:
					if float(rems[i]) > bf or (float(rems[i]) == bf and int(cand_all[i]) < bid):
						bf = float(rems[i])
						bk = i
						bid = int(cand_all[i])
			if bk >= 0:
				parts[bk] += 1
				bonus_given[bk] = 1
		var overflow := 0
		for i in vc:
			var k := int(cand_all[i])
			var room := maxi(0, int(new_grid.s_cap_ml[k]) - int(vol_ml[k]))
			var place := mini(int(parts[i]), room)
			vol_ml[k] += place
			overflow += int(parts[i]) - place
		if overflow > 0:
			# Put remaining overflow into slots with remaining geometric room deterministically.
			var guard_c := 0
			while overflow > 0 and guard_c < vc * 16:
				guard_c += 1
				var moved_o := 0
				for i in vc:
					if overflow == 0:
						break
					var k2 := int(cand_all[i])
					var room2 := maxi(0, int(new_grid.s_cap_ml[k2]) - int(vol_ml[k2]))
					if room2 > 0:
						var take := mini(room2, overflow)
						vol_ml[k2] += take
						overflow -= take
						moved_o += take
				if moved_o == 0:
					break

	for s in range(vol_ml.size()):
		if int(vol_ml[s]) > 0:
			_wake_with_neighbors(s)
	_rebind_controllers()

	var sum_new: int = 0
	for v in vol_ml:
		sum_new += v
	last_rebase_mismatch_ml = sum_new - sum_old


func _rebind_controllers() -> void:
	for src in sources:
		var pos: Vector3 = src["pos"]
		var half_extent := float(src.get("spread_half", 0.0))
		var new_targets := PackedInt32Array()
		if half_extent > 0.0:
			for s in range(grid.s_bot.size()):
				var p: Vector3 = grid.s_pos[s]
				if absf(p.x - pos.x) <= half_extent and absf(p.z - pos.z) <= half_extent:
					new_targets.append(s)
		if new_targets.is_empty():
			var s1: int = int(grid.receiver_slot_at_point(pos))
			if s1 >= 0:
				new_targets.append(s1)
		new_targets.sort()
		src["targets"] = new_targets
	for sink in sinks:
		sink["slot"] = int(grid.receiver_slot_at_point(sink["pos"]))
	for pump in pumps:
		pump["from_slot"] = int(grid.receiver_slot_at_point(pump["pos_from"]))
		pump["to_slot"] = int(grid.receiver_slot_at_point(pump["pos_to"]))
	for pipe in pipes:
		pipe["from_slot"] = int(grid.receiver_slot_at_point(pipe["pos_from"]))
		pipe["to_slot"] = int(grid.receiver_slot_at_point(pipe["pos_to"]))


# --- Queries ---

func sample_water(p: Vector3) -> Dictionary:
	var out := {"in_water": false, "surface_y": 0.0, "depth_m": 0.0, "flow_velocity": Vector3.ZERO, "density_kg_m3": water_density, "slot": -1}
	var s: int = int(grid.slot_in_column_at_y(grid.column_at_point(p), p.y))
	if s < 0:
		return out
	if float(field.open_distance(p)) <= 0.0:
		return out
	var surf := float(grid.level_from_vol_ml(s, int(vol_ml[s])))
	out["slot"] = s
	out["surface_y"] = surf
	if p.y <= surf:
		out["in_water"] = true
		out["depth_m"] = surf - p.y
		out["flow_velocity"] = s_flow[s]
	return out


func sample_flow(p: Vector3) -> Vector3:
	var sw := sample_water(p)
	return sw["flow_velocity"] as Vector3


func surface_level_in_column(p: Vector3) -> float:
	var s: int = int(grid.slot_in_column_at_y(grid.column_at_point(p), p.y))
	if s < 0:
		return -1000.0
	return float(grid.level_from_vol_ml(s, int(vol_ml[s])))


func pontoon_submersion(p: Vector3, radius_m: float) -> Dictionary:
	var s: int = int(grid.slot_in_column_at_y(grid.column_at_point(p), p.y))
	if s < 0:
		return {"fraction": 0.0, "in_water": false, "surface_y": -1e9, "slot": -1}
	if float(field.open_distance(p)) <= 0.0:
		return {"fraction": 0.0, "in_water": false, "surface_y": -1e9, "slot": s}
	var surf := float(grid.level_from_vol_ml(s, int(vol_ml[s])))
	var depth := surf - p.y
	var h := clampf(depth + radius_m, 0.0, 2.0 * radius_m)
	var frac := (h * h * (3.0 * radius_m - h)) / (4.0 * radius_m * radius_m * radius_m)
	return {"fraction": frac, "in_water": depth > -radius_m, "surface_y": surf, "slot": s}
