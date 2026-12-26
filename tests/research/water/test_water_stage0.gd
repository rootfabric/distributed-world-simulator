extends SceneTree
## Stage 0 acceptance and benchmark tests for the water interval-hydraulics core.
## Usage:
##   godot.console.exe --headless --path <worktree> --script res://tests/research/water/test_water_stage0.gd -- --report=<path.json>
## Exit code is determined ONLY by predicate verdicts (never by optional report writing).

const SdfField = preload("res://scripts/research/water/water_sdf_field.gd")
const IntervalGrid = preload("res://scripts/research/water/water_interval_grid.gd")
const Hydraulics = preload("res://scripts/research/water/water_hydraulics.gd")
const CAReference = preload("res://scripts/research/water/water_ca_reference.gd")
const Floaters = preload("res://scripts/research/water/water_floaters.gd")
const Scenarios = preload("res://scripts/research/water/water_stage0_scenarios.gd")

var results: Array = []
var failed_count: int = 0
var started_unix: float = 0.0


func _initialize() -> void:
	# Watchdog only guards against hangs; it never masks PASS into FAIL.
	create_timer(480.0).timeout.connect(func() -> void:
		printerr("WATER_STAGE0_TESTS: WATCHDOG_TIMEOUT")
		quit(2)
	)
	call_deferred("_run_all")


func _make_sim(field, grid_cfg: Dictionary, sim_cfg: Dictionary = {}, mesh_step: float = 0.5):
	field.bake_grid(mesh_step)
	var g = IntervalGrid.new()
	g.build(field, grid_cfg)
	var s = Hydraulics.new()
	s.setup(field, g, sim_cfg)
	return s


# Water surface elevation of the wettest slot in the column at (x, z) (ignores rock boulders at probe height).
func _water_level(sim, x: float, z: float) -> float:
	var ci: int = int(sim.grid.column_at_point(Vector3(x, 0.0, z)))
	if ci < 0:
		return -1000.0
	var st: int = int(sim.grid.col_first[ci])
	var n: int = int(sim.grid.col_count[ci])
	var best: int = -1
	var best_v: int = 0
	for i in range(st, st + n):
		var v: int = int(sim.vol_ml[i])
		if v > best_v:
			best_v = v
			best = i
	if best < 0:
		var fallback: int = int(sim.grid.slot_in_column_at_y(ci, 0.2))
		if fallback >= 0:
			return float(sim.grid.level_from_vol_ml(fallback, int(sim.vol_ml[fallback])))
		return -1000.0
	return float(sim.grid.level_from_vol_ml(best, int(sim.vol_ml[best])))


func _region_volume_ml(sim, x_min: float, x_max: float) -> int:
	var sum_v: int = 0
	for s in sim.slot_count():
		var px: float = float(sim.grid.s_pos[s].x)
		if px >= x_min and px <= x_max:
			sum_v += int(sim.vol_ml[s])
	return sum_v


func _min_vol_ml(sim) -> int:
	var m: int = 1 << 60
	for v in sim.vol_ml:
		if int(v) < m:
			m = int(v)
	return m


func _max_over_cap_ml(sim) -> int:
	var worst: int = 0
	for s in sim.slot_count():
		var over: int = int(sim.vol_ml[s]) - int(sim.grid.s_cap_ml[s])
		if over > worst:
			worst = over
	return worst


func _record(test_id: String, ok: bool, detail: String, metrics: Dictionary) -> void:
	results.append({"id": test_id, "pass": ok, "detail": detail, "metrics": metrics})
	if ok:
		print("PASS ", test_id, " | ", detail)
	else:
		failed_count += 1
		printerr("FAILED ", test_id, " | ", detail)
		print("FAILED ", test_id, " | ", detail)


func _run_all() -> void:
	started_unix = Time.get_unix_time_from_system()
	print("=== WATER STAGE 0 ACCEPTANCE TESTS (branch codex/water-r1) ===")

	_test_partial_fill()
	_test_u_tube()
	_test_siphon_and_flooded_pipe()
	_test_multilevel_cave()
	_test_dam_gate_and_weir()
	_test_displacement()
	_test_no_seepage()
	_test_flow_zone_and_pump()
	_test_mass_conservation_randomized()
	_test_order_independence()
	_test_ca_comparison()
	_test_large_scale()
	_test_no_product_paths()

	var all_pass: bool = failed_count == 0
	var report_path: String = _parse_report_arg()
	var payload: Dictionary = {
		"suite": "water_stage0_acceptance",
		"branch": "codex/water-r1",
		"godot_version": Engine.get_version_info().get("string", ""),
		"timestamp_unix": started_unix,
		"duration_sec": snappedf(Time.get_unix_time_from_system() - started_unix, 0.01),
		"total_predicates": results.size(),
		"passed": results.size() - failed_count,
		"failed": failed_count,
		"all_pass": all_pass,
		"results": results,
	}
	if not report_path.is_empty():
		_write_json_report(report_path, payload)
	if all_pass:
		print("WATER_STAGE0_TESTS: PASS (%d/%d)" % [results.size(), results.size()])
		quit(0)
	else:
		print("WATER_STAGE0_TESTS: FAIL (%d failed of %d)" % [failed_count, results.size()])
		quit(1)


func _parse_report_arg() -> String:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	for a in args:
		if a.begins_with("--report="):
			return a.substr(9)
	return ""


# Separate function with no quit() and no shared pass/fail flags: optional evidence sink never controls verdict.
func _write_json_report(path: String, data: Dictionary) -> void:
	var dir_path: String = path.get_base_dir()
	DirAccess.make_dir_recursive_absolute(dir_path)
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		push_error("Cannot write report JSON to: " + path)
		return
	f.store_string(JSON.stringify(data, "\t", true))
	f.close()
	print("Report JSON written: ", path)


# --- 1. PARTIAL_FILL_VOLUME_AND_LEVEL ---

func _test_partial_fill() -> void:
	var ctx: Dictionary = Scenarios.create_scenario(0)
	var sim = ctx["sim"]
	var wb: AABB = ctx["meta"]["west_box"]
	var checks_ok: bool = true
	var notes := PackedStringArray()

	# East initially dry.
	var east_v0: int = _region_volume_ml(sim, 1.01, 12.0)
	if east_v0 != 0:
		checks_ok = false
		notes.append("East not dry initially")

	# Exact fractional volume pour 37.42 m³.
	var r1: Dictionary = sim.pour_volume_in_box(wb, 37.42)
	var exact_v_ok: bool = (int(r1["delta_ml"]) == 37420000) and (int(r1["unplaced_ml"]) == 0)
	if not exact_v_ok:
		checks_ok = false
		notes.append("pour 37.42 delta_ml=" + str(r1["delta_ml"]) + " unplaced=" + str(r1["unplaced_ml"]))

	# Exact level set to 2.7543 m; level error <= 1 mm at every interior point, flat mirror.
	sim.set_level_in_box(wb, 2.7543)
	for _i in 40:
		sim.step()
	var mn_l: float = 1e9
	var mx_l: float = -1e9
	for xp in [-9.0, -6.5, -3.0]:
		for zp in [-5.0, 0.0, 5.0]:
			var lv: float = _water_level(sim, xp, zp)
			mn_l = minf(mn_l, lv)
			mx_l = maxf(mx_l, lv)
	var max_level_err_m: float = maxf(absf(mn_l - 2.7543), absf(mx_l - 2.7543))
	var spread_m: float = mx_l - mn_l
	if max_level_err_m > 0.001 or spread_m > 0.005:
		checks_ok = false
		notes.append("level err=" + str(max_level_err_m) + " spread=" + str(spread_m))

	# Gradual source with auto-stop at 3.30 m (below 4 m threshold; East must stay dry).
	sim.add_source(Vector3(-6.0, 9.0, 0.0), 4.0, 3.3, 4.0, "Источник автостоп 3.3 м")
	for _i in 500:
		sim.step()
	var stop_level: float = _water_level(sim, -3.0, 0.0)
	var east_v1: int = _region_volume_ml(sim, 1.01, 12.0)
	if absf(stop_level - 3.3) > 0.01 or east_v1 != 0:
		checks_ok = false
		notes.append("autostop level=" + str(stop_level) + " east_v=" + str(east_v1))
	if sim.balance_error_ml() != 0:
		checks_ok = false
		notes.append("balance err ml=" + str(sim.balance_error_ml()))

	var detail: String = "37.42 м³ налито точно (%d мл), уровень 2.7543 м ± %.4f мм (разброс %.4f мм), автостоп %.4f м, восток сухой (%d мл), баланс %d мл" % [
		int(r1["delta_ml"]), max_level_err_m * 1000.0, spread_m * 1000.0, stop_level, east_v1, sim.balance_error_ml()]
	if not notes.is_empty():
		detail += " | ISSUES: " + "; ".join(notes)
	_record("PARTIAL_FILL_VOLUME_AND_LEVEL", checks_ok, detail, {
		"pour_37_42_delta_ml": int(r1["delta_ml"]),
		"level_target_m": 2.7543,
		"max_level_error_mm": snappedf(max_level_err_m * 1000.0, 0.0001),
		"mirror_spread_mm": snappedf(spread_m * 1000.0, 0.0001),
		"source_autostop_target_m": 3.3,
		"source_autostop_actual_m": snappedf(stop_level, 0.0001),
		"east_residual_ml": east_v1,
		"balance_error_ml": sim.balance_error_ml(),
	})


# --- 2. COMMUNICATING_VESSELS_U_TUBE (unequal cross-section shafts) ---

func _test_u_tube() -> void:
	var f = SdfField.new()
	f.base_solid = false
	f.domain_min = Vector3(-16, 0, -6)
	f.domain_max = Vector3(16, 14, 6)
	f.add_box(Vector3(0, -1, 0), Vector3(34, 2, 14), false, "Дно")
	f.add_box(Vector3(-15, 7, 0), Vector3(2, 14, 12), false, "Стена левая")
	f.add_box(Vector3(13, 7, 0), Vector3(6, 14, 12), false, "Стена правая")
	# Left shaft open X [-14, -6] (8 m wide), right shaft open X [6, 10] (4 m wide, 2x smaller cross-section!).
	f.add_box(Vector3(0, 7, 0), Vector3(12, 8, 12), false, "Свод между колодцами")
	var sim = _make_sim(f, {"dx": 1.0, "origin_x": -16.0, "origin_z": -6.0, "nx": 32, "nz": 12, "y_min": 0.0, "y_max": 14.0})
	sim.set_level_in_box(AABB(Vector3(-14, 0, -6), Vector3(8, 14, 12)), 6.0)
	sim.reset_ledger_baseline()
	var v0: int = int(sim.total_volume_ml())

	var t_eq: int = -1
	for t in 600:
		sim.step()
		var lL: float = _water_level(sim, -10.0, 0.0)
		var lR: float = _water_level(sim, 8.0, 0.0)
		if absf(lL - lR) < 0.005 and t_eq < 0:
			t_eq = t + 1
	var l_fin: float = _water_level(sim, -10.0, 0.0)
	var r_fin: float = _water_level(sim, 8.0, 0.0)
	var diff_m: float = absf(l_fin - r_fin)
	var vol_diff_ml: int = int(sim.total_volume_ml()) - v0
	var ok: bool = (t_eq > 0) and (diff_m < 0.005) and (vol_diff_ml == 0) and (l_fin > 1.0) and (r_fin > 1.0) and (sim.balance_error_ml() == 0)
	var detail: String = "Колодцы разного сечения (8 м и 4 м): выравнивание за %d тиков (%.1f с при 10 Гц), L=%.4f м, R=%.4f м, |Δ|=%.5f м, объём %s мл, ошибка баланса %d мл" % [
		t_eq, float(t_eq) * 0.1, l_fin, r_fin, diff_m, str(vol_diff_ml), sim.balance_error_ml()]
	_record("COMMUNICATING_VESSELS_U_TUBE", ok, detail, {
		"ticks_to_eq": t_eq,
		"sim_seconds_to_eq": snappedf(float(t_eq) * 0.1, 0.1),
		"left_level_m": snappedf(l_fin, 0.00001),
		"right_level_m": snappedf(r_fin, 0.00001),
		"level_diff_m": snappedf(diff_m, 0.000001),
		"volume_change_ml": vol_diff_ml,
		"balance_error_ml": sim.balance_error_ml(),
	})


# --- 3. SIPHON_AND_FLOODED_PIPE ---

func _test_siphon_and_flooded_pipe() -> void:
	# Two closed reservoirs separated by solid rock ridge (no topology opening through ridge).
	var f = SdfField.new()
	f.base_solid = true
	f.domain_min = Vector3(-16, 0, -6)
	f.domain_max = Vector3(16, 14, 6)
	f.add_box(Vector3(-11, 7, 0), Vector3(6, 14, 8), true, "Бассейн A")
	f.add_box(Vector3(11, 7, 0), Vector3(6, 14, 8), true, "Бассейн B")
	var sim = _make_sim(f, {"dx": 1.0, "origin_x": -16.0, "origin_z": -6.0, "nx": 32, "nz": 12, "y_min": 0.0, "y_max": 14.0})
	sim.set_level_in_box(AABB(Vector3(-14, 0, -4), Vector3(6, 14, 8)), 10.0)
	sim.set_level_in_box(AABB(Vector3(8, 0, -4), Vector3(6, 14, 8)), 1.0)
	sim.reset_ledger_baseline()

	# Siphon over ridge via pressure PipeLink (unprimed first -> must transfer 0 ml).
	var pid: int = int(sim.add_pipe_link(Vector3(-12.0, 1.0, 0.0), Vector3(12.0, 1.0, 0.0), 1.5, 1.5, "Сифон через высокую перемычку", false))
	for _i in 60:
		sim.step()
	var moved_unprimed: int = int(sim.pipes[pid]["moved_ml"])
	sim.pipes[pid]["primed"] = true
	var ticks_eq: int = -1
	for t in 1200:
		sim.step()
		var la: float = _water_level(sim, -11.0, 0.0)
		var lb: float = _water_level(sim, 11.0, 0.0)
		if absf(la - lb) < 0.01 and ticks_eq < 0 and t > 20:
			ticks_eq = t + 1
	var la_f: float = _water_level(sim, -11.0, 0.0)
	var lb_f: float = _water_level(sim, 11.0, 0.0)
	var moved_primed_ml: int = int(sim.pipes[pid]["moved_ml"])

	# Second case: horizontal flooded pressure pipe PipeLink under water below pipe ceiling.
	var pid2: int = int(sim.add_pipe_link(Vector3(-12.0, 2.0, 1.0), Vector3(12.0, 2.0, 1.0), 0.8, 1.2, "Напорная затопленная труба", true))
	# Create extra head difference by pouring into A before second pipe:
	sim.pour_volume_in_box(AABB(Vector3(-14, 0, -4), Vector3(6, 14, 8)), 50.0)
	sim.reset_ledger_baseline()
	for _i in 800:
		sim.step()
	var la2: float = _water_level(sim, -11.0, 0.0)
	var lb2: float = _water_level(sim, 11.0, 0.0)
	var diff2: float = absf(la2 - lb2)
	var moved2_ml: int = int(sim.pipes[pid2]["moved_ml"])

	var diff_siph: float = absf(la_f - lb_f)
	var ok: bool = (moved_unprimed == 0) and (diff_siph < 0.01) and (moved_primed_ml > 50000000) and (diff2 < 0.01) and (moved2_ml > 10000000) and (sim.balance_error_ml() == 0) and (_min_vol_ml(sim) >= 0)
	var detail: String = "Сифон PipeLink над перемычкой 10 м: незаправлен %d мл, после заправки перекачано %.2f м³ и выровнял уровни A=%.4f, B=%.4f (|Δ|=%.5f м, тик %d); затопленная труба |Δ|=%.5f м; баланс %d мл" % [
		moved_unprimed, float(moved_primed_ml) * 1e-6, la_f, lb_f, diff_siph, ticks_eq, diff2, sim.balance_error_ml()]
	_record("SIPHON_AND_FLOODED_PIPE", ok, detail, {
		"unprimed_moved_ml": moved_unprimed,
		"siphon_primed_moved_ml": moved_primed_ml,
		"siphon_ticks_to_0_01m": ticks_eq,
		"siphon_level_a_m": snappedf(la_f, 0.0001),
		"siphon_level_b_m": snappedf(lb_f, 0.0001),
		"siphon_level_diff_m": snappedf(diff_siph, 0.000001),
		"flooded_pipe_level_diff_m": snappedf(diff2, 0.000001),
		"balance_error_ml": sim.balance_error_ml(),
	})


# --- 4. MULTI_LEVEL_CAVE_PARTIAL_AND_ISOLATION ---

func _test_multilevel_cave() -> void:
	var ctx: Dictionary = Scenarios.create_scenario(2)
	var sim = ctx["sim"]
	var ok: bool = true
	# Closed drain: lower at 40% of 5 m ceiling (2.0 m ± 2 mm), upper pool at 9.0 m, dry air dry.
	var lower0: float = float(sim.surface_level_in_column(Vector3(-4.0, 1.0, 1.8)))
	var upper0: float = float(sim.surface_level_in_column(Vector3(-8.0, 8.2, -2.0)))
	for _i in 150:
		sim.step()
	var lower1: float = float(sim.surface_level_in_column(Vector3(-4.0, 1.0, 1.8)))
	var upper1: float = float(sim.surface_level_in_column(Vector3(-8.0, 8.2, -2.0)))
	var dryp: Vector3 = ctx["meta"]["dry_air_point_lower_cave"]
	var sw_dry: Dictionary = sim.sample_water(dryp)
	var ps_dry: Dictionary = sim.pontoon_submersion(dryp, 0.35)
	var dry_subm: float = float(ps_dry["fraction"])
	if absf(lower1 - 2.0) > 0.002 or absf(upper1 - 9.0) > 0.005 or bool(sw_dry["in_water"]) or dry_subm > 0.0:
		ok = false
	if absf(lower1 - lower0) > 0.0005 or absf(upper1 - upper0) > 0.0005:
		ok = false # No seepage between tiers while drain closed.

	# Open drain in slab -> water flows from upper lake to lower cave, volume conserved.
	Scenarios.apply_action(ctx, "drain_plug_toggle")
	var rebase_m: int = int(sim.last_rebase_mismatch_ml)
	for _i in 450:
		sim.step()
	var lower2: float = float(sim.surface_level_in_column(Vector3(-4.0, 1.0, 1.8)))
	var upper2: float = float(sim.surface_level_in_column(Vector3(-8.0, 8.2, -2.0)))
	if not (upper2 < upper1 - 0.5) or not (lower2 > lower1 + 0.1):
		ok = false
	if sim.balance_error_ml() != 0 or rebase_m != 0:
		ok = false

	# Dry side adit interval directly under an upper lake (explicit rock slab with adit tunnel inside):
	var fa = SdfField.new()
	fa.base_solid = true
	fa.domain_min = Vector3(-10, 0, -6)
	fa.domain_max = Vector3(10, 15, 6)
	fa.add_box(Vector3(-8, 8, 0), Vector3(3, 16, 12), true, "Шахта A")
	fa.add_box(Vector3(0, 4, 0), Vector3(20, 8, 12), true, "Нижний зал полости") # lower cavity y [0, 8]? carve clean lower room:
	# Rebuild cleaner: solid base rock, carve lower cave y[0,5], slab y[5,8] with adit y[6,7], upper pool y[8,14] on slab with side rims.
	var fb = SdfField.new()
	fb.base_solid = true
	fb.domain_min = Vector3(-10, 0, -6)
	fb.domain_max = Vector3(10, 15, 6)
	fb.add_box(Vector3(-8, 2.5, 0), Vector3(5, 5, 8), true, "Нижний колодец A") # x [-10.5, -5.5], y [0,5]
	fb.add_box(Vector3(0, 2.5, 0), Vector3(12, 5, 8), true, "Нижний зал") # x [-6,6], y [0,5]
	fb.add_box(Vector3(0, 6.5, 0), Vector3(12, 1.0, 3.0), true, "Сухой боковой ход (адит 6..7 м)") # carved in slab y[6,7] -> separate structural interval!
	fb.add_box(Vector3(0, 10.5, 0), Vector3(12, 5, 8), true, "Верхняя чаша над плитой") # y [8,13] open upper pool above slab
	fb.add_box(Vector3(-6.5, 10.0, 0), Vector3(1, 4, 10), false, "Борт верхней чаши W") # rim at x=-6.5 from y=8..12? Slab under it is solid except upper cavity.
	fb.add_box(Vector3(6.5, 10.0, 0), Vector3(1, 4, 10), false, "Борт верхней чаши E")
	var sb = _make_sim(fb, {"dx": 1.0, "origin_x": -10.0, "origin_z": -6.0, "nx": 20, "nz": 12, "y_min": 0.0, "y_max": 14.5}, {}, 0.5)
	sb.set_level_in_box(AABB(Vector3(-6.0, 0.0, -4.0), Vector3(12.0, 4.8, 8.0)), 2.0) # lower pool to 2.0 m
	sb.set_level_in_box(AABB(Vector3(-6.0, 8.0, -4.0), Vector3(12.0, 5.5, 8.0)), 10.0) # upper pool to 10.0 m
	for _i in 60:
		sb.step()
	var adit_pt := Vector3(0.5, 6.5, 0.0) # inside dry adit interval (6..7 m), directly under upper pool water at 10 m!
	var adit_sw: Dictionary = sb.sample_water(adit_pt)
	var adit_ps: Dictionary = sb.pontoon_submersion(adit_pt, 0.3)
	var adit_surf: float = float(adit_sw["surface_y"])
	var adit_in_w: bool = bool(adit_sw["in_water"])
	var adit_subm: float = float(adit_ps["fraction"])
	var adit_ci: int = int(sb.grid.column_at_point(adit_pt))
	var adit_s: int = int(sb.grid.slot_in_column_at_y(adit_ci, 6.5))
	var adit_vol_ml: int = int(sb.vol_ml[adit_s]) if adit_s >= 0 else -1
	if adit_in_w or adit_subm != 0.0 or adit_s < 0 or absf(adit_surf - 10.0) < 1.0:
		ok = false

	var detail: String = "Нижний зал 40%%: %.3f м (свод 5 м), верхнее озеро %.3f м; сухой воздух нижнего зала in_water=%s, subm=%.3f; сухой адит 6..7 м ПОД верхним водоёмом 10 м: in_water=%s, surf_интервала=%.3f м (НЕ 10 м!), subm=%.3f; дренаж: верх %.3f→%.3f м, низ %.3f→%.3f м, баланс %d мл" % [
		lower1, upper1, str(sw_dry["in_water"]), dry_subm, str(adit_in_w), adit_surf, adit_subm, upper1, upper2, lower1, lower2, sim.balance_error_ml()]
	_record("MULTI_LEVEL_CAVE_PARTIAL_AND_ISOLATION", ok, detail, {
		"lower_level_m": snappedf(lower1, 0.0001),
		"lower_fill_fraction_of_5m": snappedf(lower1 / 5.0, 0.0001),
		"upper_level_m": snappedf(upper1, 0.0001),
		"dry_cave_air_in_water": sw_dry["in_water"],
		"dry_cave_pontoon_subm": dry_subm,
		"dry_adit_slot": adit_s,
		"dry_adit_vol_ml": adit_vol_ml,
		"dry_adit_in_water": adit_in_w,
		"dry_adit_surface_y_m": snappedf(adit_surf, 0.0001),
		"dry_adit_pontoon_subm": adit_subm,
		"drain_upper_after_m": snappedf(upper2, 0.0001),
		"drain_lower_after_m": snappedf(lower2, 0.0001),
		"rebase_mismatch_ml": rebase_m,
		"balance_error_ml": sim.balance_error_ml(),
	})


# --- 5. DAM_GATE_AREA_AND_WEIR_OVERFLOW ---

func _test_dam_gate_and_weir() -> void:
	# 1) Closed gate: zero flow and zero seepage over 300 ticks.
	var c0: Dictionary = Scenarios.create_scenario(3)
	Scenarios.apply_action(c0, "gate_0")
	for _i in 300:
		c0["sim"].step()
	var east_closed_ml: int = _region_volume_ml(c0["sim"], 1.01, 16.0)

	# 2) Area/opening scaling at equal initial head (30 ticks from fresh identical initial state).
	var q: Dictionary = {}
	for act in ["gate_25", "gate_50", "gate_100"]:
		var ctx: Dictionary = Scenarios.create_scenario(3)
		Scenarios.apply_action(ctx, act)
		var sim = ctx["sim"]
		for _i in 30:
			sim.step()
		q[act] = _region_volume_ml(sim, 1.01, 16.0)
	var q25_m3: float = float(int(q["gate_25"])) * 1e-6
	var q50_m3: float = float(int(q["gate_50"])) * 1e-6
	var q100_m3: float = float(int(q["gate_100"])) * 1e-6
	var ratio_50_25: float = q50_m3 / maxf(q25_m3, 1e-6)

	# 3) Weir overflow above dam crest (9 m): raise upper level to 9.6 m.
	var cw: Dictionary = Scenarios.create_scenario(3)
	Scenarios.apply_action(cw, "pour_above_crest")
	for _i in 400:
		cw["sim"].step()
	var east_weir_m3: float = float(_region_volume_ml(cw["sim"], 1.01, 16.0)) * 1e-6
	var weir_dn_level: float = _water_level(cw["sim"], 10.0, -4.0)

	var ok: bool = (east_closed_ml == 0) and (q25_m3 > 1.0) and (ratio_50_25 > 1.4) and (q100_m3 > q25_m3) and (east_weir_m3 > 20.0) and (weir_dn_level > 0.1) and (cw["sim"].balance_error_ml() == 0)
	var detail: String = "Шлюз закрыт: восток %d мл за 300 тиков; за 30 тиков в нижний бассейн перешло: 25%%→%.2f м³, 50%%→%.2f м³ (отношение %.2f×), 100%%→%.2f м³; перелив через гребень 9 м: нижний уровень %.3f м (+%.2f м³), баланс %d мл" % [
		east_closed_ml, q25_m3, q50_m3, ratio_50_25, q100_m3, weir_dn_level, east_weir_m3, cw["sim"].balance_error_ml()]
	_record("DAM_GATE_AREA_AND_WEIR_OVERFLOW", ok, detail, {
		"closed_east_ml_300_ticks": east_closed_ml,
		"inflow_25pct_m3_30t": snappedf(q25_m3, 0.01),
		"inflow_50pct_m3_30t": snappedf(q50_m3, 0.01),
		"inflow_100pct_m3_30t": snappedf(q100_m3, 0.01),
		"ratio_50_over_25": snappedf(ratio_50_25, 0.01),
		"weir_overflow_east_m3": snappedf(east_weir_m3, 0.01),
		"weir_lower_level_m": snappedf(weir_dn_level, 0.0001),
		"balance_error_ml": cw["sim"].balance_error_ml(),
	})


# --- 6. DISPLACEMENT_PRESERVES_MASS ---

func _test_displacement() -> void:
	var ctx: Dictionary = Scenarios.create_scenario(0)
	var sim = ctx["sim"]
	sim.set_level_in_box(ctx["meta"]["west_box"], 3.0)
	sim.reset_ledger_baseline()
	var tot_before: int = int(sim.total_volume_ml())
	var lvl_before: float = _water_level(sim, -2.0, -5.5)
	# Add large solid rock block displacing water inside West pool.
	ctx["field"].add_box(Vector3(-7.0, 1.5, 0.0), Vector3(6.0, 3.0, 8.0), false, "Тестовая глыба вытеснения")
	Scenarios.rebuild_context_geometry(ctx, true)
	var tot_after_rebuild: int = int(sim.total_volume_ml())
	var rebase_m: int = int(sim.last_rebase_mismatch_ml)
	for _i in 150:
		sim.step()
	var lvl_after: float = _water_level(sim, -2.0, -5.5)
	var inside_rock: bool = bool(sim.sample_water(Vector3(-7.0, 1.0, 0.0))["in_water"])
	var mass_diff: int = tot_after_rebuild - tot_before
	var ok: bool = (mass_diff == 0) and (rebase_m == 0) and (lvl_after > lvl_before + 0.1) and (not inside_rock) and (sim.balance_error_ml() == 0) and (_min_vol_ml(sim) >= 0)
	var detail: String = "Глыба 6×3×8 м добавлена в бассейн: объём до/после перестройки %d мл (Δ=%d мл, rebase_mismatch=%d мл), зеркало %.3f → %.3f м (поднялся!), внутри камня вода=%s, баланс %d мл" % [
		tot_before, mass_diff, rebase_m, lvl_before, lvl_after, str(inside_rock), sim.balance_error_ml()]
	_record("DISPLACEMENT_PRESERVES_MASS", ok, detail, {
		"volume_before_ml": tot_before,
		"volume_after_rebuild_ml": tot_after_rebuild,
		"mass_diff_ml": mass_diff,
		"rebase_mismatch_ml": rebase_m,
		"level_before_m": snappedf(lvl_before, 0.0001),
		"level_after_m": snappedf(lvl_after, 0.0001),
		"water_inside_rock": inside_rock,
		"balance_error_ml": sim.balance_error_ml(),
	})


# --- 7. NO_SEEPAGE_THROUGH_SOLID_SDF ---

func _test_no_seepage() -> void:
	var f = SdfField.new()
	f.base_solid = true
	f.domain_min = Vector3(-12, 0, -5)
	f.domain_max = Vector3(12, 14, 5)
	f.add_box(Vector3(-7.5, 7, 0), Vector3(5, 14, 8), true, "Резервуар A")
	f.add_box(Vector3(7.5, 7, 0), Vector3(5, 14, 8), true, "Резервуар B")
	# Solid rock wall X [-5, 5] (10 m thick) with no opening between them.
	var sim = _make_sim(f, {"dx": 1.0, "origin_x": -12.0, "origin_z": -5.0, "nx": 24, "nz": 10, "y_min": 0.0, "y_max": 14.0})
	sim.set_level_in_box(AABB(Vector3(-10, 0, -4), Vector3(5, 14, 8)), 10.0)
	sim.reset_ledger_baseline()
	for _i in 1000:
		sim.step()
	var right_ml: int = _region_volume_ml(sim, 5.0, 12.0)
	var left_lvl: float = _water_level(sim, -7.5, 0.0)
	var ok: bool = (right_ml == 0) and absf(left_lvl - 10.0) < 0.01 and (sim.balance_error_ml() == 0)
	_record("NO_SEEPAGE_THROUGH_SOLID_SDF", ok, "1000 тиков за сплошной SDF-стеной: в сухом резервуаре B %d мл (ноль!), уровень A=%.4f м, баланс %d мл" % [right_ml, left_lvl, sim.balance_error_ml()], {
		"right_volume_ml_after_1000": right_ml,
		"left_level_m": snappedf(left_lvl, 0.0001),
		"balance_error_ml": sim.balance_error_ml(),
	})


# --- 8. FLOW_ZONE_AND_PUMP_TRANSPORT ---

func _test_flow_zone_and_pump() -> void:
	# A. Pump between two isolated tanks (no topology link).
	var fp = SdfField.new()
	fp.base_solid = true
	fp.domain_min = Vector3(-10, 0, -10)
	fp.domain_max = Vector3(10, 12, 10)
	fp.add_box(Vector3(-5.5, 6, 0), Vector3(5, 12, 8), true, "Нижний бак A")
	fp.add_box(Vector3(5.5, 6, 0), Vector3(5, 12, 8), true, "Верхний бак B")
	var sp = _make_sim(fp, {"dx": 1.0, "origin_x": -10.0, "origin_z": -10.0, "nx": 20, "nz": 20, "y_min": 0.0, "y_max": 12.0})
	sp.set_level_in_box(AABB(Vector3(-8, 0, -4), Vector3(5, 12, 8)), 5.0)
	sp.reset_ledger_baseline()
	var pid: int = int(sp.add_pump(Vector3(-5.5, 1.0, 0.0), Vector3(5.5, 1.0, 0.0), 2.0, "Насос 2 м³/с"))
	var v_tot0: int = int(sp.total_volume_ml())
	for _i in 100:
		sp.step()
	var pump_moved: int = int(sp.pumps[pid]["moved_ml"])
	var expected_pump_ml: int = 20000000 # 2 m³/s * 10 s = 20 m³ = 20,000,000 ml
	var lA: float = _water_level(sp, -5.5, 0.0)
	var lB: float = _water_level(sp, 5.5, 0.0)
	var pump_ok: bool = (absi(pump_moved - expected_pump_ml) <= 1) and (int(sp.total_volume_ml()) == v_tot0) and (lB > 0.5) and (lA < 4.5) and (sp.balance_error_ml() == 0)

	# B. FlowZone in wide pool + dry rock shelf inside open air of pool above water.
	var ff = SdfField.new()
	ff.base_solid = true
	ff.domain_min = Vector3(-10, 0, -7)
	ff.domain_max = Vector3(10, 10, 7)
	ff.add_box(Vector3(0, 4, 0), Vector3(18, 8, 10), true, "Открытый водоём")
	ff.add_box(Vector3(-6, 3.0, 3.0), Vector3(4, 1.0, 2.0), false, "Сухая скальная полка")
	var sf = _make_sim(ff, {"dx": 1.0, "origin_x": -10.0, "origin_z": -7.0, "nx": 20, "nz": 14, "y_min": 0.0, "y_max": 10.0})
	sf.set_level_in_box(AABB(Vector3(-10, 0, -7), Vector3(20, 2.5, 14)), 2.0)
	sf.reset_ledger_baseline()
	sf.add_flow_zone(AABB(Vector3(-10, 0, -7), Vector3(20, 8, 14)), Vector3(2.0, 0, 0), true, "Попутное течение +2 м/с")
	var fl = Floaters.new()
	fl.setup(sf)
	fl.add_body(Vector3(-7.0, 1.5, 0.0), Vector3(0.4, 0.3, 0.4), 400.0, "Плот в воде", Color.RED)
	fl.add_body(Vector3(-6.0, 3.8, 3.0), Vector3(0.4, 0.3, 0.4), 400.0, "Ящик на сухой полке", Color.BLUE)
	for _i in 60:
		sf.step()
		fl.step(0.1)
	var b_water = fl.bodies[0]
	var b_dry = fl.bodies[1]
	var dx_water: float = float(b_water.pos.x) - (-7.0)
	var dx_dry: float = float(b_dry.pos.x) - (-6.0)
	var flow_vec: Vector3 = sf.sample_flow(Vector3(-4.0, 1.0, 0.0))
	var dry_sw: Dictionary = sf.sample_water(b_dry.pos)
	var dry_subm: float = float(sf.pontoon_submersion(b_dry.pos, 0.3)["fraction"])
	var flow_ok: bool = (dx_water > 1.0) and (absf(dx_dry) < 0.05) and (flow_vec.x > 0.5) and (not bool(dry_sw["in_water"])) and (dry_subm == 0.0) and (sf.balance_error_ml() == 0)

	var ok: bool = pump_ok and flow_ok
	var detail: String = "Насос: перенесено %.6f м³ из %d ожидаемых (Δ=%d мл), уровни A=%.3f, B=%.3f м; FlowZone: скорость в воде (%.2f, %.2f, %.2f) м/с, плот снесён на %.2f м в +X, сухой ящик на полке сдвинут на %.3f м (in_water=%s, subm=%.3f), баланс %d мл" % [
		float(pump_moved) * 1e-6, expected_pump_ml, pump_moved - expected_pump_ml, lA, lB, flow_vec.x, flow_vec.y, flow_vec.z, dx_water, dx_dry, str(dry_sw["in_water"]), dry_subm, sf.balance_error_ml()]
	_record("FLOW_ZONE_AND_PUMP_TRANSPORT", ok, detail, {
		"pump_moved_ml": pump_moved,
		"pump_expected_ml": expected_pump_ml,
		"pump_level_a_m": snappedf(lA, 0.0001),
		"pump_level_b_m": snappedf(lB, 0.0001),
		"flow_velocity_x_mps": snappedf(flow_vec.x, 0.01),
		"water_body_dx_m": snappedf(dx_water, 0.001),
		"dry_body_dx_m": snappedf(dx_dry, 0.001),
		"dry_body_in_water": dry_sw["in_water"],
		"dry_body_subm": dry_subm,
		"balance_error_ml": sf.balance_error_ml(),
	})


# --- 9. MASS_CONSERVATION_RANDOMIZED ---

func _test_mass_conservation_randomized() -> void:
	var ok: bool = true
	var worst_err_ml: int = 0
	var min_vol_seen: int = 1 << 60
	var worst_over_ml: int = 0

	# Part A: closed systems (no external sources/sinks) with topology gate toggles -> exact initial == final to 1 ml.
	for seed_a in [11, 22, 33, 44]:
		var c: Dictionary = Scenarios.create_scenario(1) # U-tube + pressure gallery plug (closed world, no controllers).
		var sim = c["sim"]
		sim.pour_volume_in_box(c["meta"]["left_shaft_box"], 60.0)
		sim.reset_ledger_baseline()
		var rng := RandomNumberGenerator.new()
		rng.seed = seed_a
		var init_ml: int = int(sim.total_volume_ml())
		for t in 300:
			if t % 45 == 0:
				Scenarios.apply_action(c, "pipe_plug_toggle")
			sim.step()
			if int(sim.total_volume_ml()) != init_ml or sim.balance_error_ml() != 0:
				ok = false
				worst_err_ml = maxi(worst_err_ml, absi(int(sim.total_volume_ml()) - init_ml))
			min_vol_seen = mini(min_vol_seen, _min_vol_ml(sim))
			worst_over_ml = maxi(worst_over_ml, _max_over_cap_ml(sim))
		if int(sim.total_volume_ml()) != init_ml:
			ok = false

	# Part B: with random sources, sinks, pumps and instant fractional pours/drains (8 seeds x 300 ticks).
	for seed_val in [1, 7, 42, 99, 123, 555, 2026, 31415]:
		var rng2 := RandomNumberGenerator.new()
		rng2.seed = seed_val
		var fc: Dictionary = Scenarios.create_scenario(0)
		var fsim = fc["sim"]
		fsim.pour_volume_in_box(fc["meta"]["west_box"], 25.0)
		fsim.reset_ledger_baseline()
		for tick_i in 300:
			if tick_i % 7 == 0:
				var x: float = rng2.randf_range(-11.0, 10.0)
				var z: float = rng2.randf_range(-7.0, 7.0)
				var b := AABB(Vector3(x, 0.0, z), Vector3(4.0, 12.0, 4.0))
				var dv: float = rng2.randf_range(1.0, 15.0)
				if rng2.randf() < 0.5:
					fsim.pour_volume_in_box(b, dv)
				else:
					fsim.drain_volume_in_box(b, dv * 0.7)
			if tick_i == 10:
				fsim.add_source(Vector3(-6.0, 8.0, 0.0), 1.5, 3.0, 2.0, "rand_src")
			if tick_i == 60:
				fsim.add_sink(Vector3(6.0, 2.0, 0.0), 1.2, 0.3, "rand_sink")
			if tick_i == 150:
				fsim.add_pump(Vector3(-8.0, 1.0, 0.0), Vector3(6.0, 1.0, 0.0), 1.1, "rand_pump")
			if tick_i == 210:
				# Toggle divider breach-like gate via SDF prim rebuild? Keep geometry stable here, pumps/sources enough.
				pass
			fsim.step()
			var e_ml: int = absi(int(fsim.balance_error_ml()))
			worst_err_ml = maxi(worst_err_ml, e_ml)
			if e_ml != 0 or fsim.last_internal_leak_ml != 0:
				ok = false
			if tick_i % 20 == 0:
				min_vol_seen = mini(min_vol_seen, _min_vol_ml(fsim))
				worst_over_ml = maxi(worst_over_ml, _max_over_cap_ml(fsim))
		if int(fsim.balance_error_ml()) != 0:
			ok = false

	var ok_final: bool = ok and (min_vol_seen >= 0) and (worst_over_ml == 0) and (worst_err_ml == 0)
	_record("MASS_CONSERVATION_RANDOMIZED", ok_final, "Закрытые системы с перестройкой шлюзов и 8 сидов × 300 тиков случайных источников/стоков/насосов/наливов/сливов: макс. ошибка баланса = %d мл, мин. объём слота = %d мл, макс. переполнение над cap = %d мл" % [
		worst_err_ml, min_vol_seen, worst_over_ml], {
		"max_balance_error_ml": worst_err_ml,
		"min_slot_volume_ml": min_vol_seen,
		"max_over_cap_ml": worst_over_ml,
	})


# --- 10. ORDER_INDEPENDENCE ---

func _test_order_independence() -> void:
	var cA: Dictionary = Scenarios.create_scenario(0)
	var cB: Dictionary = Scenarios.create_scenario(0)
	Scenarios.apply_action(cA, "level_overflow_5_5m")
	Scenarios.apply_action(cB, "level_overflow_5_5m")
	# Also add controllers in REVERSE insertion order on identical points vs forward (sources summed canonically? Keep identical points so commutes).
	var rng := RandomNumberGenerator.new()
	rng.seed = 12345
	for _i in 300:
		cA["sim"].step()
		# Randomly permute active_list in B before step (different traversal order of candidate gathering).
		var aL: PackedInt32Array = cB["sim"].active_list
		for k in range(aL.size() - 1, 0, -1):
			var j: int = rng.randi_range(0, k)
			var tmp: int = int(aL[k])
			aL[k] = aL[j]
			aL[j] = tmp
		cB["sim"].active_list = aL
		cB["sim"].step()
	var identical: bool = (cA["sim"].vol_ml == cB["sim"].vol_ml)
	var sum_diff: int = absi(int(cA["sim"].total_volume_ml()) - int(cB["sim"].total_volume_ml()))
	# Also build two grids with Dictionary keys inserted in opposite order:
	var dict1 := {}
	var dict2 := {}
	var keys_l := ["nx", "nz", "dx", "origin_x", "origin_z", "y_min", "y_max"]
	var vals_l := [24.0, 16.0, 1.0, -12.0, -8.0, 0.0, 13.0]
	for i in keys_l.size():
		dict1[keys_l[i]] = vals_l[i]
		dict2[keys_l[keys_l.size() - 1 - i]] = vals_l[keys_l.size() - 1 - i]
	var f1 = SdfField.new()
	f1.base_solid = false
	f1.domain_min = Vector3(-12, 0, -8)
	f1.domain_max = Vector3(12, 13, 8)
	f1.add_box(Vector3(0, 2, 0), Vector3(2, 4, 16), false, "wall")
	var s1 = Hydraulics.new()
	var g1 = IntervalGrid.new()
	f1.bake_grid(0.5)
	g1.build(f1, dict1)
	s1.setup(f1, g1, {})
	var s2 = Hydraulics.new()
	var g2 = IntervalGrid.new()
	f1.bake_grid(0.5)
	g2.build(f1, dict2)
	s2.setup(f1, g2, {})
	var topology_same: bool = (g1.s_bot == g2.s_bot) and (g1.s_cap == g2.s_cap) and (g1.e_a == g2.e_a)
	s1.set_level_in_box(AABB(Vector3(-12, 0, -8), Vector3(11, 13, 16)), 3.0)
	s2.set_level_in_box(AABB(Vector3(-12, 0, -8), Vector3(11, 13, 16)), 3.0)
	for _i in 300:
		s1.step()
		s2.step()
	var vol_bit_same: bool = (s1.vol_ml == s2.vol_ml)
	var ok: bool = identical and (sum_diff == 0) and topology_same and vol_bit_same
	_record("ORDER_INDEPENDENCE", ok, "Перестановка active_list каждый тик и обратный порядок ключей Dictionary: объёмы совпадают побитово (%s, %s), суммарное расхождение %d мл" % [str(identical), str(vol_bit_same), sum_diff], {
		"shuffled_active_bit_identical": identical,
		"dict_order_bit_identical": vol_bit_same,
		"topology_same": topology_same,
		"total_volume_diff_ml": sum_diff,
	})


# --- 11. CA_COMPARISON_RUN ---

func _test_ca_comparison() -> void:
	# Build identical single U-tube geometry for both solvers.
	var f = SdfField.new()
	f.base_solid = false
	f.domain_min = Vector3(-16, 0, -8)
	f.domain_max = Vector3(16, 14, 8)
	f.add_box(Vector3(-14.5, 7, 0), Vector3(3, 14, 16), false, "wallW")
	f.add_box(Vector3(14.5, 7, 0), Vector3(3, 14, 16), false, "wallE")
	f.add_box(Vector3(0, 7, 0), Vector3(14, 8, 16), false, "bridge")

	f.bake_grid(0.5)
	var grid = IntervalGrid.new()
	grid.build(f, {"dx": 1.0, "origin_x": -16.0, "origin_z": -8.0, "nx": 32, "nz": 16, "y_min": 0.0, "y_max": 14.0})
	var sim = Hydraulics.new()
	sim.setup(f, grid, {})
	var left_box := AABB(Vector3(-13, 0, -8), Vector3(6, 14, 16))
	sim.set_level_in_box(left_box, 6.0)
	sim.reset_ledger_baseline()

	var ca = CAReference.new()
	ca.setup(f, Vector3(-16, 0, -8), Vector3(32, 14, 16), 1.0) # CA on 1 m voxels (same cell width as interval dx).
	ca.fill_box_m3(left_box, sim.ledger_total_m3())
	var ca_v0: float = float(ca.total_volume_m3())
	var int_t_eq: int = -1
	var ca_t_eq: int = -1
	var ca_ms_sum: float = 0.0
	var int_ms_sum: float = 0.0
	for t in 300:
		sim.step()
		ca.step(4)
		ca_ms_sum += float(ca.last_tick_ms)
		int_ms_sum += float(sim.last_tick_ms)
		var il: float = _water_level(sim, -10.0, 0.0)
		var ir: float = _water_level(sim, 10.0, 0.0)
		var cl: float = float(ca.column_fill_depth_m(-10.0, 0.0))
		var cr: float = float(ca.column_fill_depth_m(10.0, 0.0))
		if int_t_eq < 0 and absf(il - ir) < 0.005:
			int_t_eq = t + 1
		if ca_t_eq < 0 and absf(cl - cr) < 0.02 and t > 5:
			ca_t_eq = t + 1

	var int_err_eq: float = absf(_water_level(sim, -10.0, 0.0) - _water_level(sim, 10.0, 0.0))
	var ca_diff_final: float = absf(float(ca.column_fill_depth_m(-10.0, 0.0)) - float(ca.column_fill_depth_m(10.0, 0.0)))
	var ca_drift: float = absf(float(ca.total_volume_m3()) - ca_v0)

	# Simple open basin comparison (both poured exact volume into basin; check level/volume conservation).
	var f2 = SdfField.new()
	f2.base_solid = true
	f2.domain_min = Vector3(-10, 0, -10)
	f2.domain_max = Vector3(10, 10, 10)
	f2.add_box(Vector3(0, 5, 0), Vector3(14, 10, 14), true, "Чаша")
	var g2 = IntervalGrid.new()
	f2.bake_grid(0.5)
	g2.build(f2, {"dx": 1.0, "origin_x": -10.0, "origin_z": -10.0, "nx": 20, "nz": 20, "y_min": 0.0, "y_max": 10.0})
	var s2 = Hydraulics.new()
	s2.setup(f2, g2, {})
	s2.set_level_in_box(AABB(Vector3(-7, 0, -7), Vector3(14, 10, 14)), 1.5)
	s2.reset_ledger_baseline()
	var ca2 = CAReference.new()
	ca2.setup(f2, Vector3(-10, 0, -10), Vector3(20, 10, 20), 1.0)
	ca2.fill_box_m3(AABB(Vector3(-7, 0, -7), Vector3(14, 1.5, 14)), s2.ledger_total_m3())
	var ca2_v0: float = float(ca2.total_volume_m3())
	for _i in 80:
		s2.step()
		ca2.step(4)
	var ca2_drift: float = absf(float(ca2.total_volume_m3()) - ca2_v0)

	# Fine-grid CA reference probe at 0.5 m (brief run to measure cell-count cost scaling honestly).
	var ca_fine = CAReference.new()
	ca_fine.setup(f, Vector3(-16, 0, -8), Vector3(32, 14, 16), 0.5)
	ca_fine.fill_box_m3(left_box, 3.0 * 6.0 * 16.0)
	for _i in 30:
		ca_fine.step(4)

	var int_open_units: int = int(sim.slot_count())
	var ca_open_vox: int = _ca_open_count(ca)
	var ok: bool = (sim.balance_error_ml() == 0) and (ca_drift < 0.000001) and (ca2_drift < 0.000001) and (int_t_eq > 0) and (int_err_eq < 0.005)
	var detail: String = "U-труба: интервал выравнивается за %d тиков (|Δ|=%.5f м, %.3f мс/тик, %d слотов), 3D CA (1 м) t_eq=%d, |Δ|=%.3f м, %.2f мс/тик (%d откр. ячеек); дрейф CA=%s м³, баланс интервала=%d мл; CA 0.5 м: %.2f мс/тик на %d вокселей" % [
		int_t_eq, int_err_eq, int_ms_sum / 300.0, int_open_units, ca_t_eq, ca_diff_final, ca_ms_sum / 300.0, ca_open_vox, str(ca_drift), sim.balance_error_ml(), float(ca_fine.mean_tick_ms), ca_fine.vol_m3.size()]
	_record("CA_COMPARISON_RUN", ok, detail, {
		"utube": {
			"interval_ticks_to_eq": int_t_eq,
			"interval_seconds_to_eq": snappedf(float(int_t_eq) * 0.1, 0.1),
			"interval_level_diff_m": snappedf(int_err_eq, 0.00001),
			"interval_mean_tick_ms": snappedf(int_ms_sum / 300.0, 0.001),
			"interval_slots_stored": int_open_units,
			"interval_balance_error_ml": sim.balance_error_ml(),
			"ca_cell_m": 1.0,
			"ca_ticks_to_eq": ca_t_eq,
			"ca_level_diff_m_after_300": snappedf(ca_diff_final, 0.0001),
			"ca_mean_tick_ms": snappedf(ca_ms_sum / 300.0, 0.001),
			"ca_domain_voxels": ca.vol_m3.size(),
			"ca_open_voxels": ca_open_vox,
			"ca_volume_drift_m3": ca_drift,
		},
		"basin": {
			"interval_balance_error_ml": s2.balance_error_ml(),
			"ca_volume_drift_m3": ca2_drift,
		},
		"ca_fine_0_5m": {
			"domain_voxels": ca_fine.vol_m3.size(),
			"mean_tick_ms": snappedf(float(ca_fine.mean_tick_ms), 0.01),
		},
	})


func _ca_open_count(ca) -> int:
	var c: int = 0
	for v in ca.open_mask:
		if int(v) != 0:
			c += 1
	return c


# --- 12. LARGE_SCALE_BENCHMARK_AND_SLEEP ---

func _test_large_scale() -> void:
	var t_c0 := Time.get_ticks_usec()
	var ctx: Dictionary = Scenarios.create_scenario(5)
	var create_ms: float = float(Time.get_ticks_usec() - t_c0) * 0.001
	var grid_build_ms: float = float(ctx["grid"].build_ms)
	var sim = ctx["sim"]
	var cols_total: int = int(sim.grid.nx) * int(sim.grid.nz)
	var slots: int = int(sim.slot_count())
	var vol_m3_init: float = float(sim.ledger_total_m3())

	# Sleep until active_list stays empty for 3 consecutive ticks.
	var quiet_run: int = 0
	var settle_ticks: int = 0
	while settle_ticks < 300 and quiet_run < 3:
		sim.step()
		settle_ticks += 1
		if sim.active_list.size() == 0:
			quiet_run += 1
		else:
			quiet_run = 0
	var active_at_sleep: int = sim.active_list.size()
	var sleeping_wet: int = int(sim.count_sleeping_wet())
	var sleep_bench: Dictionary = Scenarios.run_benchmark(sim, 100)
	var sleep_mean_ms: float = float(sleep_bench["mean_ms"])
	var sleep_max_ms: float = float(sleep_bench["max_ms"])
	var active_after_sleep_bench: int = sim.active_list.size()

	# Instant hypsometric fractional fill: +4321.5 m³ without re-probing SDF voxels.
	var v_before_fill: int = int(sim.total_volume_ml())
	var pe_before: int = int(sim.grid.probe_evals)
	var lvl_before_fill: float = _water_level(sim, -60.0, 0.0)
	var tf0 := Time.get_ticks_usec()
	var fr: Dictionary = sim.pour_volume_in_box(ctx["meta"]["west_lobe"], 4321.5)
	var fill_ms: float = float(Time.get_ticks_usec() - tf0) * 0.001
	var added_ml: int = int(sim.total_volume_ml()) - v_before_fill
	var pe_during_fill: int = int(sim.grid.probe_evals) - pe_before
	var lvl_after_fill: float = _water_level(sim, -60.0, 0.0)
	var fill_exact_ml: int = added_ml - 4321500000

	# Open causeway gate -> geometry change preserves all mass exactly, active flow benchmark.
	Scenarios.apply_action(ctx, "large_gate_toggle")
	var rebase_m: int = int(sim.last_rebase_mismatch_ml)
	var flow_bench: Dictionary = Scenarios.run_benchmark(sim, 40)
	# Measure east-of-causeway inflow after 120 flow ticks:
	var east_before_ml: int = _region_volume_ml(sim, -19.9, 99.0)
	for _i in 120:
		sim.step()
	var east_after_ml: int = _region_volume_ml(sim, -19.9, 99.0)
	var east_gain_m3: float = float(east_after_ml - east_before_ml) * 1e-6

	var ok: bool = (cols_total >= 20000) and (vol_m3_init > 10000.0) and (active_at_sleep == 0) and (active_after_sleep_bench == 0) and (sleep_mean_ms < 1.0) \
		and (fill_exact_ml == 0) and (int(fr["unplaced_ml"]) == 0) and (pe_during_fill == 0) and (fill_ms < 3000.0) and (lvl_after_fill > lvl_before_fill) \
		and (rebase_m == 0) and (east_gain_m3 > 1.0) and (sim.balance_error_ml() == 0)
	var detail: String = "Бассейн 200×120 м (%d колонок, %d слотов): %.0f м³ (%.1f млн л) воды; постройка %.0f мс (grid %.0f мс); сон через %d тиков: active=%d, спящих мокрых %d, шаг покоя %.3f мс (макс %.3f мс); мгновенный налив +4321.5 м³ ровно за %.1f мс (Δ=%d мл, SDF-проб %d); затвор открыт: поток %.1f мс/тик, в восточную часть перетекло +%.1f м³, баланс %d мл" % [
		cols_total, slots, vol_m3_init, vol_m3_init * 0.001, create_ms, grid_build_ms, settle_ticks, active_at_sleep, sleeping_wet, sleep_mean_ms, sleep_max_ms, fill_ms, fill_exact_ml, pe_during_fill, float(flow_bench["mean_ms"]), east_gain_m3, sim.balance_error_ml()]
	_record("LARGE_SCALE_BENCHMARK_AND_SLEEP", ok, detail, {
		"columns": cols_total,
		"slots": slots,
		"edges": int(sim.edge_count()),
		"initial_volume_m3": snappedf(vol_m3_init, 0.01),
		"initial_volume_million_liters": snappedf(vol_m3_init * 0.001, 0.01),
		"scenario_create_ms": snappedf(create_ms, 0.1),
		"initial_grid_build_ms": snappedf(grid_build_ms, 0.1),
		"settle_ticks_to_zero_active": settle_ticks,
		"active_at_sleep": active_at_sleep,
		"active_after_sleep_bench": active_after_sleep_bench,
		"sleeping_wet_slots": sleeping_wet,
		"sleep_tick_mean_ms": snappedf(sleep_mean_ms, 0.0001),
		"sleep_tick_max_ms": snappedf(sleep_max_ms, 0.0001),
		"instant_fill_volume_m3": 4321.5,
		"instant_fill_ms": snappedf(fill_ms, 0.01),
		"instant_fill_volume_error_ml": fill_exact_ml,
		"instant_fill_sdf_probe_calls": pe_during_fill,
		"gate_rebase_mismatch_ml": rebase_m,
		"active_flow_40t_mean_ms": snappedf(float(flow_bench["mean_ms"]), 0.01),
		"active_flow_40t_p95_ms": snappedf(float(flow_bench["p95_ms"]), 0.01),
		"east_cross_gate_gain_m3": snappedf(east_gain_m3, 0.1),
		"balance_error_ml": sim.balance_error_ml(),
	})


# --- 13. NO_PRODUCT_PATHS_TOUCHED ---

func _test_no_product_paths() -> void:
	var wt_path: String = ProjectSettings.globalize_path("res://").rstrip("/")
	var out_diff: Array = []
	# Compare against immutable branch base SHA, not moving remote-tracking ref origin/main
	# (external git fetch in shared repository can advance origin/main by other agents' commits).
	var base_sha: String = "e8993aee8926874b6ccd1d234a383f3692f57610"
	var code1: int = OS.execute("git", PackedStringArray(["-C", wt_path, "diff", "--diff-filter=MDR", "--name-only", base_sha]), out_diff, true)
	var modified_files: String = " ".join(PackedStringArray(out_diff)).strip_edges()

	var out_status: Array = []
	var code2: int = OS.execute("git", PackedStringArray(["-C", wt_path, "status", "--porcelain"]), out_status, true)
	var non_new_entries: int = 0
	for line_v in out_status:
		var ln: String = str(line_v)
		if ln.is_empty():
			continue
		# Any staged addition/modification outside ?? or any modification M/D is a tracked change; allow only untracked ?? new files.
		if not ln.begins_with("??"):
			non_new_entries += 1

	var ok: bool = (code1 == 0) and (code2 == 0) and (modified_files.is_empty()) and (non_new_entries == 0)
	_record("NO_PRODUCT_PATHS_TOUCHED", ok, "git diff --diff-filter=MDR по базовому SHA %s пуст (%s), изменённых/удалённых/переименованных файлов продукта: %d, staged/модификаций индекса: %d" % [base_sha.substr(0, 10), str(modified_files.is_empty()), (0 if modified_files.is_empty() else modified_files.split(" ").size()), non_new_entries], {
		"base_commit": base_sha,
		"git_diff_exit": code1,
		"modified_tracked_files": modified_files,
		"staged_or_index_changes": non_new_entries,
	})
