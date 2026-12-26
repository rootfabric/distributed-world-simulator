extends SceneTree
## Head-to-head benchmark of pre-optimization (from git HEAD) vs optimized lake patch solver
## on identical shoreline coordinates in the same process. Checks exact mass conservation.

const OptModel = preload("res://scripts/research/water/water_big_lake_model.gd")

var OldModel = null


func _initialize() -> void:
	create_timer(180.0).timeout.connect(func() -> void: quit(2))
	call_deferred("_run")


func _stats(a: Array) -> Dictionary:
	var s: Array = a.duplicate()
	s.sort()
	var sum: float = 0.0
	var mx: float = 0.0
	for v in s:
		sum += float(v)
		mx = maxf(mx, float(v))
	return {
		"mean": snappedf(sum / maxf(1.0, float(s.size())), 0.001),
		"p95": snappedf(float(s[mini(s.size() - 1, int(float(s.size()) * 0.95))]), 0.001),
		"max": snappedf(mx, 0.001),
	}


func _run_case(label: String, use_old: bool, shore_pts: Array, pours: Array) -> Dictionary:
	var m = OldModel.new() if use_old else OptModel.new()
	m.tick_dt = 0.1
	# Build flat-bottom shallow beach + deep bowl bathymetry where every test point is real shore:
	var nx: int = 256
	var nz: int = 256
	var fl := PackedFloat32Array()
	fl.resize(nx * nz)
	# Depth varies smoothly 0..10 m along X so there is wide beach band:
	for iz in nz:
		for ix in nx:
			fl[ix + nx * iz] = 7.2 + 4.0 * sin(float(ix) / float(nx) * PI)
	# Initial lake level 10 m -> shore cells around ix near middle slopes.
	m.build_from_floor_array(fl, nx, nz, 1.0, -128.0, -128.0, 10.0, 3.0)

	# Use first points from shore_indices of THIS model for exact shore hits:
	var shore_pool: Array = []
	for s in m.shore_indices:
		var ci: int = int(s)
		var fy: float = float(m.floor_y[ci])
		if fy > 8.5 and fy < 9.8:
			shore_pool.append(Vector2(m.origin_x + float(ci % nx) + 0.5, m.origin_z + float(ci / nx) + 0.5))
	if shore_pool.is_empty():
		for s in m.shore_indices:
			var ci: int = int(s)
			shore_pool.append(Vector2(m.origin_x + float(ci % nx) + 0.5, m.origin_z + float(ci / nx) + 0.5))

	var t_start_pour: int = Time.get_ticks_usec()
	for i in pours.size():
		var pr: Dictionary = pours[i]
		var p: Vector2 = shore_pool[(i * 7 + 3) % shore_pool.size()]
		m.pour_local_patch(p.x, p.y, float(pr["r"]), float(pr["v"]))
	var pour_cpu_ms: float = float(Time.get_ticks_usec() - t_start_pour) * 0.001

	var step_ms := []
	var active_max: int = m.count_active_shore()
	var t_sleep_tick: int = -1
	var max_bal_err: int = 0
	for t in 400:
		m.step()
		step_ms.append(float(m.last_tick_ms))
		active_max = maxi(active_max, m.count_active_shore())
		max_bal_err = maxi(max_bal_err, absi(m.balance_error_ml()))
		if m.count_active_shore() == 0 and t_sleep_tick < 0:
			t_sleep_tick = t + 1
	var st := _stats(step_ms)
	var r: Dictionary = {
		"label": label,
		"solver_version": ("OLD (git HEAD pre-opt)" if use_old else "OPTIMIZED (budget + fast loop)"),
		"shore_pool_cells": shore_pool.size(),
		"pours_count": pours.size(),
		"pour_calls_cpu_ms_total": snappedf(pour_cpu_ms, 0.1),
		"max_active_local_cells": active_max,
		"active_after_400t": m.count_active_shore(),
		"ticks_to_full_sleep": t_sleep_tick,
		"step_mean_ms_over_400t": st["mean"],
		"step_p95_ms_over_400t": st["p95"],
		"step_max_ms_over_400t": st["max"],
		"active_patch_volume_left_ml": int(m.active_vol_sum_ml),
		"max_balance_error_ml": max_bal_err,
		"final_balance_error_ml": m.balance_error_ml(),
	}
	print("CASE [", label, "] ", r["solver_version"], ": max_active=", active_max, " step mean=", st["mean"], " ms p95=", st["p95"], " ms max=", st["max"], " ms | sleep tick=", t_sleep_tick, " | active_left_vol_ml=", m.active_vol_sum_ml, " | bal_err_ml=", m.balance_error_ml())
	return r


func _run() -> void:
	# Load pre-optimization committed model from git HEAD into user:// script and load it:
	var git_out := []
	var code: int = OS.execute("git", PackedStringArray(["-C", ProjectSettings.globalize_path("res://"), "show", "HEAD:scripts/research/water/water_big_lake_model.gd"]), git_out, false)
	if code != 0 or git_out.is_empty():
		print("Cannot read HEAD model via git show")
		quit(1)
		return
	var old_src: String = "\n".join(PackedStringArray(git_out))
	var f := FileAccess.open("user://water_big_lake_model_preopt.gd", FileAccess.WRITE)
	f.store_string(old_src)
	f.close()
	OldModel = load("user://water_big_lake_model_preopt.gd")
	if OldModel == null:
		print("Failed loading preopt model")
		quit(1)
		return

	var moderate := []
	for i in 8:
		moderate.append({"r": 10.0, "v": 100.0})
	var heavy := []
	for i in 30:
		heavy.append({"r": 18.0, "v": 200.0})

	var results := {}
	results["moderate_8_clicks_old"] = _run_case("8 moderate shore pours 100 m³", true, [], moderate)
	results["moderate_8_clicks_opt"] = _run_case("8 moderate shore pours 100 m³", false, [], moderate)
	results["spam_30_clicks_old"] = _run_case("30 rapid shore spam pours 200 m³", true, [], heavy)
	results["spam_30_clicks_opt"] = _run_case("30 rapid shore spam pours 200 m³", false, [], heavy)

	# Correctness check on optimized case: zero balance error, zero leftover volume after retirement, sleeps.
	var ok: bool = true
	for k in ["moderate_8_clicks_opt", "spam_30_clicks_opt"]:
		if int(results[k]["final_balance_error_ml"]) != 0 or int(results[k]["active_after_400t"]) != 0 or int(results[k]["active_patch_volume_left_ml"]) != 0:
			ok = false

	var dir := "C:/distributed-world-simulator/artifacts/water-r1-stage0/reports"
	var jf := FileAccess.open(dir + "/big_lake_patch_opt_compare.json", FileAccess.WRITE)
	if jf != null:
		jf.store_string(JSON.stringify(results, "\t", true))
		jf.close()
	print("PATCH_OPT_COMPARE: ", "PASS" if ok else "FAIL")
	quit(0 if ok else 1)
