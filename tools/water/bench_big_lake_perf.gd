extends SceneTree
## Performance benchmark for large lake water architectures on Stage 0 research branch.
##
## Usage:
##   godot.console.exe --headless --path <wt> --script res://tools/water/bench_big_lake_perf.gd -- --mode=cpu --report=<path.json>
##   godot.console.exe --path <wt> --rendering-method gl_compatibility --rendering-driver opengl3 \
##       --resolution 1440x900 --script res://tools/water/bench_big_lake_perf.gd -- --mode=gpu --report=<path.json> --shots=<dir>
##
## Exit code depends ONLY on measured physics invariants (mass conservation, sleep, sanity), never on report writing.

const LakeModel = preload("res://scripts/research/water/water_big_lake_model.gd")
const Scenarios = preload("res://scripts/research/water/water_stage0_scenarios.gd")
const SurfaceMesh = preload("res://scripts/research/water/water_surface_mesh.gd")

const ART_DEFAULT := "C:/distributed-world-simulator/artifacts/water-r1-stage0"


func _initialize() -> void:
	create_timer(150.0).timeout.connect(func() -> void:
		printerr("BIG_LAKE_BENCH_WATCHDOG_TIMEOUT")
		quit(2)
	)
	call_deferred("_run")


func _arg_value(prefix: String, fallback: String) -> String:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	for a in args:
		if a.begins_with(prefix):
			return a.substr(prefix.length())
	return fallback


func _write_json(path: String, data: Dictionary) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		push_error("Cannot write JSON report: " + path)
		return
	f.store_string(JSON.stringify(data, "\t", true))
	f.close()
	print("JSON_REPORT_WRITTEN: ", path)


static func proc_lake_floor(x: float, z: float, half_w: float = 512.0, half_l: float = 512.0) -> float:
	# Natural lake basin surrounded by land: center deep bowl y = -4 m (14 m below level 10 m),
	# sandy beach ring around y = 10 m, surrounding green hills up to ~30 m, plus one small island inside.
	var ang: float = atan2(z / half_l, x / half_w)
	var rx: float = x / (half_w * 0.88)
	var rz: float = z / (half_l * 0.88)
	var r: float = sqrt(rx * rx + rz * rz)
	var coast_r: float = 1.0 + 0.08 * sin(ang * 3.0 + 0.7) + 0.04 * cos(ang * 7.0 - 1.1)
	# t < 0 inside lake, t = 0 on shoreline, t > 0 outside on land:
	var t: float = clampf((r - coast_r) / 0.25, -1.0, 1.3)
	var floor_h: float = 10.0 + t * 14.0
	# Gentle underwater bottom relief on lake bed:
	floor_h += 0.8 * sin(x * 0.017) * cos(z * 0.019) * clampf(-t * 3.0, 0.0, 1.0)
	# Small island inside lake at (135, -90) rising to ~19 m (9 m above water 10 m):
	var ix: float = x - 135.0
	var iz: float = z + 90.0
	var idist2: float = ix * ix + iz * iz
	var island_top: float = -4.0 + 23.0 * exp(-idist2 / (48.0 * 48.0))
	floor_h = maxf(floor_h, island_top)
	return floor_h


# Single-floor binary search per column on SDF (alternative topology init for open lakes: no band/slice/edge probes).
func _bathymetry_from_sdf_bisect(field, nx: int, nz: int, origin_x: float, origin_z: float, dx: float, y_lo: float, y_hi: float, probe_counter: Array) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(nx * nz)
	out.fill(y_lo)
	for iz in nz:
		var pz: float = origin_z + (float(iz) + 0.5) * dx
		for ix in nx:
			var px: float = origin_x + (float(ix) + 0.5) * dx
			# If whole column open above y_lo (not rock), floor is y_lo; else bisect boundary of open_solid_distance.
			probe_counter[0] = int(probe_counter[0]) + 1
			if float(field.open_solid_distance(Vector3(px, y_lo + 0.05, pz))) > 0.0:
				out[ix + nx * iz] = y_lo
				continue
			probe_counter[0] = int(probe_counter[0]) + 1
			if float(field.open_solid_distance(Vector3(px, y_hi, pz))) < 0.0:
				out[ix + nx * iz] = y_hi
				continue
			var a: float = y_lo
			var b: float = y_hi
			for _it in 11:
				var mid: float = (a + b) * 0.5
				probe_counter[0] = int(probe_counter[0]) + 1
				if float(field.open_solid_distance(Vector3(px, mid, pz))) > 0.0:
					b = mid
				else:
					a = mid
			out[ix + nx * iz] = b
	return out


func _run() -> void:
	var mode: String = _arg_value("--mode=", "cpu")
	var report_path: String = _arg_value("--report=", ART_DEFAULT + "/reports/big_lake_" + mode + "_perf.json")
	print("=== BIG LAKE PERF BENCHMARK mode=", mode, " ===")
	if mode == "gpu":
		await _run_gpu(report_path)
	else:
		_run_cpu(report_path)


# ============================== CPU BENCHMARK ==============================

func _run_cpu(report_path: String) -> void:
	var results: Dictionary = {}
	var all_ok: bool = true

	# 1. Topology / bathymetry build cost on same SDF field (S6 200x120 m = 24,000 columns).
	print("--- 1. Topology init comparison on S6 SDF (200x120 m) ---")
	var t_s0: int = Time.get_ticks_usec()
	var c_s6: Dictionary = Scenarios.create_scenario(5)
	var s6_create_ms: float = float(Time.get_ticks_usec() - t_s0) * 0.001
	var s6_grid = c_s6["grid"]
	results["baseline_s6_interval_grid"] = {
		"columns": int(s6_grid.nx) * int(s6_grid.nz),
		"create_scenario_total_ms": snappedf(s6_create_ms, 0.1),
		"grid_build_ms": snappedf(float(s6_grid.build_ms), 0.1),
		"scan_ms": snappedf(float(s6_grid.scan_ms), 0.1),
		"lateral_ms": snappedf(float(s6_grid.lateral_ms), 0.1),
		"probe_evals": int(s6_grid.probe_evals),
		"probes_per_column": snappedf(float(s6_grid.probe_evals) / float(s6_grid.nx * s6_grid.nz), 0.1),
		"slots": int(s6_grid.s_bot.size()),
	}
	print("Baseline S6 grid: build_ms=", snappedf(float(s6_grid.build_ms), 0.1), " probes=", int(s6_grid.probe_evals))

	# Same SDF field, single floor per column via bisection (for open lake bathymetry):
	var pc := [0]
	var t_bis: int = Time.get_ticks_usec()
	var floors_bis := _bathymetry_from_sdf_bisect(c_s6["field"], 200, 120, -100.0, -60.0, 1.0, 0.0, 8.0, pc)
	var bis_ms: float = float(Time.get_ticks_usec() - t_bis) * 0.001
	# Build two-scale model on that SDF bathymetry:
	var m_sdf_bath = LakeModel.new()
	m_sdf_bath.tick_dt = 0.1
	var t_m2: int = Time.get_ticks_usec()
	m_sdf_bath.build_from_floor_array(floors_bis, 200, 120, 1.0, -100.0, -60.0, 4.2, 3.0)
	var m2_on_sdf_build_ms: float = float(Time.get_ticks_usec() - t_m2) * 0.001
	results["sdf_bisect_bathymetry_200x120"] = {
		"sdf_probes": int(pc[0]),
		"bisect_floor_ms": snappedf(bis_ms, 0.1),
		"two_scale_model_build_ms": snappedf(m2_on_sdf_build_ms, 0.1),
		"combined_bathymetry_plus_model_ms": snappedf(bis_ms + m2_on_sdf_build_ms, 0.1),
		"shore_spawn_candidates": int(m_sdf_bath.shore_indices.size()),
	}
	print("SDF bisect bathymetry: ms=", snappedf(bis_ms, 0.1), " sdf_probes=", int(pc[0]), " model_build_ms=", snappedf(m2_on_sdf_build_ms, 0.1))

	# Direct floor-array (terrain heightmap route — 0 SDF probes) on 200x120:
	var floors_direct_200 := PackedFloat32Array()
	floors_direct_200.resize(200 * 120)
	var t_fd: int = Time.get_ticks_usec()
	for iz in 120:
		for ix in 200:
			var x: float = -100.0 + (float(ix) + 0.5)
			var z: float = -60.0 + (float(iz) + 0.5)
			# Approximate basin bathymetry 0..8 m without SDF calls:
			floors_direct_200[ix + 200 * iz] = 1.0 + 2.0 * sin(x * 0.03) + cos(z * 0.04)
	var fill_200_ms: float = float(Time.get_ticks_usec() - t_fd) * 0.001
	var m_direct_200 = LakeModel.new()
	m_direct_200.tick_dt = 0.1
	m_direct_200.build_from_floor_array(floors_direct_200, 200, 120, 1.0, -100.0, -60.0, 4.2, 3.0)
	results["heightfield_array_bathymetry_200x120"] = {
		"sdf_probes": 0,
		"floor_array_fill_ms": snappedf(fill_200_ms, 0.01),
		"two_scale_model_build_ms": snappedf(m_direct_200.build_ms, 0.01),
		"combined_ms": snappedf(fill_200_ms + m_direct_200.build_ms, 0.01),
	}

	# 2. Head-to-head local disturbance comparison on comparable 200x120 basin:
	# Stage 0 solver vs two-scale model for 800 m³ disturbance.
	print("--- 2. Local 800 m³ disturbance head-to-head on 200x120 scale ---")
	var s6_sim = c_s6["sim"]
	for i in 60:
		s6_sim.step()
	var s0_act := []
	var s0_ms := []
	s6_sim.pour_volume_in_box(AABB(Vector3(-60, 0, -10), Vector3(10, 8, 10)), 800.0)
	var s0_max_act: int = 0
	for t in 110:
		s6_sim.step()
		s0_max_act = maxi(s0_max_act, int(s6_sim.active_list.size()))
		s0_ms.append(float(s6_sim.last_tick_ms))
	s0_act.append(s0_max_act)
	var s0_stats := _stats_of_array(s0_ms)
	results["disturbance_800m3_stage0_interval_solver"] = {
		"max_active_slots": s0_max_act,
		"mean_step_ms": snappedf(s0_stats["mean"], 0.01),
		"p95_step_ms": snappedf(s0_stats["p95"], 0.01),
		"max_step_ms": snappedf(s0_stats["max"], 0.01),
		"active_after_110t": s6_sim.active_list.size(),
		"balance_error_ml": s6_sim.balance_error_ml(),
	}
	print("Stage0 800 m³ pour: max_active=", s0_max_act, " mean_ms=", snappedf(s0_stats["mean"], 0.01), " max_ms=", snappedf(s0_stats["max"], 0.01), " active_end=", s6_sim.active_list.size())

	# Two-scale model on 200x120 basin: open water pour vs shore beach pour:
	# (a) Open deep water splash 800 m³ -> O(1) macro + GPU ripple, 0 active cells!
	var m2a = LakeModel.new()
	m2a.tick_dt = 0.1
	m2a.build_from_floor_array(floors_direct_200, 200, 120, 1.0, -100.0, -60.0, 4.2, 3.0)
	var ms_spl := []
	for t in 100:
		if t == 5:
			m2a.add_open_water_splash(-55.0, 0.0, 800.0)
		m2a.step()
		ms_spl.append(float(m2a.last_tick_ms))
	var spl_stats := _stats_of_array(ms_spl)
	results["disturbance_800m3_big_lake_open_water_macro"] = {
		"max_active_local_cells": int(m2a.max_active_seen),
		"active_after_100t": m2a.count_active_shore(),
		"mean_step_ms": snappedf(spl_stats["mean"], 0.001),
		"max_step_ms": snappedf(spl_stats["max"], 0.001),
		"balance_error_ml": m2a.balance_error_ml(),
	}
	print("BigLake open water 800 m³ splash: active_end=", m2a.count_active_shore(), " max_active_seen=", m2a.max_active_seen, " max_step_ms=", snappedf(spl_stats["max"], 0.001), " balance_ml=", m2a.balance_error_ml())

	# (b) Shore beach pour 800 m³ over radius 15 m -> local shore cells relax, then sleep:
	var m2b = LakeModel.new()
	m2b.tick_dt = 0.1
	m2b.build_from_floor_array(floors_direct_200, 200, 120, 1.0, -100.0, -60.0, 4.2, 3.0)
	# Pick deterministic shoreline spawn candidate near middle of shore candidates:
	var shore_pt := _find_shore_point(m2b, 4.2)
	var ms_beach := []
	for t in 300:
		if t == 5:
			m2b.pour_local_patch(shore_pt.x, shore_pt.y, 14.0, 800.0)
		m2b.step()
		ms_beach.append(float(m2b.last_tick_ms))
	var beach_stats := _stats_of_array(ms_beach)
	results["disturbance_800m3_big_lake_shore_patch"] = {
		"shore_point": [shore_pt.x, shore_pt.y],
		"max_active_local_cells": int(m2b.max_active_seen),
		"active_after_300t": m2b.count_active_shore(),
		"mean_step_ms": snappedf(beach_stats["mean"], 0.001),
		"p95_step_ms": snappedf(beach_stats["p95"], 0.001),
		"max_step_ms": snappedf(beach_stats["max"], 0.001),
		"balance_error_ml": m2b.balance_error_ml(),
	}
	print("BigLake shore 800 m³ patch: max_active=", m2b.max_active_seen, " end_active=", m2b.count_active_shore(), " mean_ms=", snappedf(beach_stats["mean"], 0.001), " max_ms=", snappedf(beach_stats["max"], 0.001), " balance_ml=", m2b.balance_error_ml())
	if m2b.balance_error_ml() != 0 or m2b.count_active_shore() != 0 or m2a.balance_error_ml() != 0:
		all_ok = false

	# 3. Large 1 km x 1 km lake (512x512 bathymetry at 2 m spacing) physics at lake scale:
	print("--- 3. 1 km^2 lake physics (512x512 bathymetry) ---")
	var n_big: int = 512
	var big_floors := PackedFloat32Array()
	big_floors.resize(n_big * n_big)
	var t_bf: int = Time.get_ticks_usec()
	for iz in n_big:
		var z: float = -512.0 + (float(iz) + 0.5) * 2.0
		for ix in n_big:
			var x: float = -512.0 + (float(ix) + 0.5) * 2.0
			big_floors[ix + n_big * iz] = proc_lake_floor(x, z, 512.0, 512.0)
	var floor_gen_ms: float = float(Time.get_ticks_usec() - t_bf) * 0.001

	var big = LakeModel.new()
	big.tick_dt = 0.1
	big.build_from_floor_array(big_floors, n_big, n_big, 2.0, -512.0, -512.0, 10.0, 3.0)
	var initial_stats: Dictionary = big.stats_summary()
	initial_stats["floor_array_generation_ms"] = snappedf(floor_gen_ms, 0.01)
	initial_stats["sdf_probes_for_bathymetry"] = 0
	results["big_lake_1km2_initial"] = initial_stats
	print("1 km^2 lake initial: shore_spawn_candidates=", initial_stats["shore_spawn_candidates"], " water_m3=", initial_stats["total_volume_m3"], " build_ms=", initial_stats["build_ms"])

	# 3a) River inflow Q = 500 m³/s for 300 ticks (30 s -> +15,000 m³):
	big.set_macro_inflow_rate(500.0)
	var in_ms := []
	var in_balance_max: int = 0
	var t_in0: int = Time.get_ticks_usec()
	for t in 300:
		big.step()
		in_ms.append(float(big.last_tick_ms))
		in_balance_max = maxi(in_balance_max, absi(big.balance_error_ml()))
	var in_wall_total_ms: float = float(Time.get_ticks_usec() - t_in0) * 0.001
	big.set_macro_inflow_rate(0.0)
	# Run 150 more ticks so beach wake from rising macro level settles:
	for t in 150:
		big.step()
		in_balance_max = maxi(in_balance_max, absi(big.balance_error_ml()))
	var in_stats := _stats_of_array(in_ms)
	results["big_lake_1km2_river_inflow_500m3s"] = {
		"simulated_inflow_m3": 15000.0,
		"mean_step_ms": snappedf(in_stats["mean"], 0.001),
		"p95_step_ms": snappedf(in_stats["p95"], 0.001),
		"max_step_ms": snappedf(in_stats["max"], 0.001),
		"wall_total_300t_ms": snappedf(in_wall_total_ms, 0.1),
		"macro_level_after_m": snappedf(big.macro_level_m(), 0.0001),
		"active_after_settle_only": big.count_active_shore(),
		"active_after_settle": big.count_active_shore(),
		"max_balance_error_ml": in_balance_max,
	}
	print("1 km^2 river 500 m³/s: mean_step_ms=", snappedf(in_stats["mean"], 0.001), " max_step_ms=", snappedf(in_stats["max"], 0.001), " balance=", in_balance_max)

	# 3b) 200 open-water splashes (rocks / rain drops in deep lake): O(1) each + GPU ripple list:
	var splash_call_us_total: int = 0
	var splash_call_us_max: int = 0
	var spl2_bal: int = 0
	var expected_spl_ml: int = 0
	var max_active_in_spl_loop: int = 0
	for k in 200:
		var sx: float = -250.0 + float((k * 73) % 500)
		var sz: float = -240.0 + float((k * 131) % 480)
		var ts0: int = Time.get_ticks_usec()
		var d_ml: int = big.add_open_water_splash(sx, sz, 3.0, 0.2)
		var dt_us: int = Time.get_ticks_usec() - ts0
		splash_call_us_total += dt_us
		splash_call_us_max = maxi(splash_call_us_max, dt_us)
		expected_spl_ml += int(d_ml)
		big.step()
		spl2_bal = maxi(spl2_bal, absi(big.balance_error_ml()))
		max_active_in_spl_loop = maxi(max_active_in_spl_loop, big.count_active_shore())
	results["big_lake_1km2_200_open_splashes"] = {
		"splashes_count": 200,
		"mean_splash_call_ms": snappedf(float(splash_call_us_total) * 0.001 / 200.0, 0.001),
		"max_splash_call_ms": snappedf(float(splash_call_us_max) * 0.001, 0.001),
		"active_cells_woken_by_open_splashes_max": max_active_in_spl_loop,
		"active_shore_during_open_splashes_end": big.count_active_shore(),
		"volume_added_m3": snappedf(float(expected_spl_ml) * 1e-6, 0.01),
		"max_balance_error_ml": spl2_bal,
		"gpu_ripple_ring_entries": big.ripples.size(),
	}
	print("1 km^2 200 open splashes: mean call ms=", snappedf(float(splash_call_us_total) * 0.001 / 200.0, 0.001), " active_shore_end=", big.count_active_shore(), " balance=", spl2_bal)
	if spl2_bal != 0:
		all_ok = false

	# 3c) Continuous local shore activity stress (25 shore splashes of 20 m³ every 12 ticks over 400 ticks):
	var sh_ms := []
	var sh_bal_max: int = 0
	for t in 400:
		if t % 12 == 3:
			# Vary point along shore by rotating through shore spawn candidates:
			var pick: int = int(big.shore_indices[(t * 7) % maxi(1, big.shore_indices.size())])
			var px: float = big.origin_x + (float(pick % big.nx) + 0.5) * big.cell_m
			var pz: float = big.origin_z + (float(pick / big.nx) + 0.5) * big.cell_m
			big.pour_local_patch(px, pz, 5.0, 20.0)
		big.step()
		sh_ms.append(float(big.last_tick_ms))
		sh_bal_max = maxi(sh_bal_max, absi(big.balance_error_ml()))
	var active_before_settle: int = big.count_active_shore()
	for t in 200:
		big.step()
		sh_bal_max = maxi(sh_bal_max, absi(big.balance_error_ml()))
	var sh_stats := _stats_of_array(sh_ms)
	results["big_lake_1km2_shore_activity_stress"] = {
		"mean_step_ms_during_stress": snappedf(sh_stats["mean"], 0.001),
		"p95_step_ms_during_stress": snappedf(sh_stats["p95"], 0.001),
		"max_step_ms_during_stress": snappedf(sh_stats["max"], 0.001),
		"active_at_stress_end": active_before_settle,
		"active_after_200_settle_ticks": big.count_active_shore(),
		"max_balance_error_ml": sh_bal_max,
	}
	print("1 km^2 shore stress: mean_ms=", snappedf(sh_stats["mean"], 0.001), " p95_ms=", snappedf(sh_stats["p95"], 0.001), " active_stress_end=", active_before_settle, " active_after_settle=", big.count_active_shore(), " balance=", sh_bal_max)
	if sh_bal_max != 0 or big.count_active_shore() != 0:
		all_ok = false

	# 3d) CPU deviation texture packing cost (PackedFloat32Array -> bytes) on 512x512:
	var pack_ms_list := []
	for r in 10:
		var tp0: int = Time.get_ticks_usec()
		var bytes: PackedByteArray = big.dev_values.to_byte_array()
		var img: Image = Image.create_from_data(big.nx, big.nz, false, Image.FORMAT_RF, bytes)
		pack_ms_list.append(float(Time.get_ticks_usec() - tp0) * 0.001)
		img = null
	var pack_stats := _stats_of_array(pack_ms_list)
	results["cpu_dev_texture_pack_512x512_ms"] = {
		"mean_ms": snappedf(pack_stats["mean"], 0.001),
		"max_ms": snappedf(pack_stats["max"], 0.001),
		"note": "Executed only on frames with active local deviations; calm frames upload zero bytes (macro level is a scalar uniform).",
	}

	results["all_physics_checks_ok"] = all_ok
	print("BIG_LAKE_CPU_BENCH: ", "PASS" if all_ok else "FAIL")
	_write_json(report_path, results)
	quit(0 if all_ok else 1)


func _find_shore_point(m, _ref_depth_level: float) -> Vector2:
	if m.shore_indices.size() > 0:
		var idx: int = int(m.shore_indices[m.shore_indices.size() / 2])
		var nx: int = int(m.nx)
		return Vector2(m.origin_x + (float(idx % nx) + 0.5) * m.cell_m, m.origin_z + (float(idx / nx) + 0.5) * m.cell_m)
	return Vector2(0, 0)


func _stats_of_array(vals: Array) -> Dictionary:
	if vals.is_empty():
		return {"mean": 0.0, "p95": 0.0, "max": 0.0}
	var s: Array = vals.duplicate()
	s.sort()
	var sum: float = 0.0
	var mx: float = 0.0
	for v in s:
		sum += float(v)
		mx = maxf(mx, float(v))
	var mean: float = sum / float(s.size())
	var p95: float = float(s[mini(s.size() - 1, int(float(s.size()) * 0.95))])
	return {"mean": mean, "p95": p95, "max": mx}


# ============================== GPU BENCHMARK ==============================

func _make_gpu_water_material(floor_tex: ImageTexture, dev_tex: ImageTexture, nx: int) -> ShaderMaterial:
	var sh := Shader.new()
	sh.code = """
shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_disabled, specular_schlick_ggx;

uniform sampler2D floor_tex : filter_linear, repeat_disable;
uniform sampler2D dev_tex : filter_linear, repeat_disable;
uniform float macro_level = 10.0;
uniform float u_time = 0.0;
uniform vec4 domain_rect = vec4(-512.0, -512.0, 1024.0, 1024.0);
uniform vec4 ripples[16];
uniform vec3 sun_dir = vec3(0.42, 0.78, 0.46);

varying vec2 v_uv;
varying vec3 v_wpos;

void vertex() {
	vec2 wxz = VERTEX.xz;
	v_uv = (wxz - domain_rect.xy) / domain_rect.zw;
	float fy = textureLod(floor_tex, v_uv, 0.0).r;
	float dev = textureLod(dev_tex, v_uv, 0.0).r;
	float surf = macro_level + dev;
	// Follow shoreline contour smoothly on dry side (discarded per-pixel below).
	VERTEX.y = max(surf, fy);
	v_wpos = vec3(VERTEX.x, VERTEX.y, VERTEX.z);
}

void fragment() {
	float fy = textureLod(floor_tex, v_uv, 0.0).r;
	float dev = textureLod(dev_tex, v_uv, 0.0).r;
	float depth = (macro_level + dev) - fy;
	if (depth < 0.025) {
		discard;
	}

	// Analytic surface slope from 3 capillary-gravity wave trains:
	vec2 xz = v_wpos.xz;
	float dx = 0.0;
	float dz = 0.0;
	// 4 non-collinear soft wave trains with different directions/frequencies (no periodic zebra stripes):
	dx += cos(xz.x * 0.075 + xz.y * 0.041 + u_time * 1.3) * 0.018;
	dz += cos(xz.x * 0.075 + xz.y * 0.041 + u_time * 1.3) * 0.010;
	dx += cos(-xz.x * 0.052 + xz.y * 0.083 - u_time * 1.05) * 0.016;
	dz += cos(-xz.x * 0.052 + xz.y * 0.083 - u_time * 1.05) * 0.022;
	dx += cos(xz.x * 0.16 - xz.y * 0.12 + u_time * 1.9) * 0.009;
	dz += cos(xz.x * 0.16 - xz.y * 0.12 + u_time * 1.9) * (-0.007);
	dx += cos(-xz.x * 0.23 - xz.y * 0.19 - u_time * 2.2) * 0.007;
	dz += cos(-xz.x * 0.23 - xz.y * 0.19 - u_time * 2.2) * 0.006;

	// 16 expanding damped ripple rings on GPU (zero CPU physics wake per ripple):
	// wavelength ~ 8.5 m and expanding front 14 m/s so rings read clearly even from aerial views.
	float crest_light = 0.0;
	for (int i = 0; i < 16; i++) {
		vec4 rp = ripples[i];
		float age = u_time - rp.z;
		if (rp.w > 0.0005 && age >= 0.0 && age < 8.0) {
			vec2 d = xz - rp.xy;
			float dist = length(d) + 0.001;
			float front = age * 14.0;
			float env = exp(-pow((dist - front) * 0.11, 2.0)) * exp(-age * 0.26) * rp.w;
			float wave_h = sin((dist - front) * 0.75) * env;
			float ph = cos((dist - front) * 0.75) * env;
			vec2 g = (d / dist) * ph * 1.4;
			dx += g.x;
			dz += g.y;
			crest_light += wave_h;
		}
	}

	vec3 n_world = normalize(vec3(-dx, 1.0, -dz));
	NORMAL = normalize((VIEW_MATRIX * vec4(n_world, 0.0)).xyz);

	float atten = 1.0 - exp(-depth * 0.20);
	vec3 shallow_col = vec3(0.14, 0.64, 0.74);
	vec3 deep_col = vec3(0.02, 0.22, 0.52);
	vec3 col = mix(shallow_col, deep_col, clamp(atten, 0.0, 1.0));

	// Subtle foam/brightening right along shallow beach margin.
	float shore_foam = clamp(1.0 - depth / 0.45, 0.0, 1.0);
	col = mix(col, vec3(0.78, 0.93, 0.95), shore_foam * 0.35);

	ALBEDO = col;
	ROUGHNESS = 0.06;
	METALLIC = 0.04;
	SPECULAR = 0.7;
	ALPHA = clamp(0.55 + depth * 0.18, 0.55, 0.95);
}
"""
	var sm := ShaderMaterial.new()
	sm.shader = sh
	sm.set_shader_parameter("floor_tex", floor_tex)
	sm.set_shader_parameter("dev_tex", dev_tex)
	return sm


func _build_static_grid_mesh(quads: int, half_size: float) -> Mesh:
	# Native C++ PlaneMesh (XZ plane centered at origin): built in milliseconds, never rebuilt on CPU afterwards.
	var pm := PlaneMesh.new()
	pm.size = Vector2(half_size * 2.0, half_size * 2.0)
	pm.subdivide_width = quads
	pm.subdivide_depth = quads
	return pm


func _build_terrain_mesh(floors: PackedFloat32Array, nx: int, nz: int, cell: float, org: float, stride: int = 2) -> ArrayMesh:
	# Static terrain mesh sampled every `stride` bathymetry cells (built once).
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var ox: float = org
	var oz: float = org
	var lim_x: int = nx - stride
	var lim_z: int = nz - stride
	var i: int = 0
	while i < lim_z:
		var k: int = 0
		while k < lim_x:
			var f00: float = floors[(k) + nx * (i)]
			var f10: float = floors[(k + stride) + nx * (i)]
			var f11: float = floors[(k + stride) + nx * (i + stride)]
			var f01: float = floors[(k) + nx * (i + stride)]
			var v00 := Vector3(ox + float(k) * cell, f00 - 0.08, oz + float(i) * cell)
			var v10 := Vector3(ox + float(k + stride) * cell, f10 - 0.08, oz + float(i) * cell)
			var v11 := Vector3(ox + float(k + stride) * cell, f11 - 0.08, oz + float(i + stride) * cell)
			var v01 := Vector3(ox + float(k) * cell, f01 - 0.08, oz + float(i + stride) * cell)
			_add_terrain_tri(st, v00, v10, v11, 10.0)
			_add_terrain_tri(st, v00, v11, v01, 10.0)
			k += stride
		i += stride
	return st.commit()


func _terrain_col(y: float, water_y: float) -> Color:
	if y < water_y - 0.2:
		return Color(0.30, 0.35, 0.32) # underwater silt/rock
	if y < water_y + 1.4:
		return Color(0.72, 0.67, 0.48) # sandy beach
	return Color(0.34, 0.52, 0.28) # grass/meadow on hills


func _add_terrain_tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, water_y: float) -> void:
	var n: Vector3 = (c - a).cross(b - a).normalized()
	if n.y < 0.0:
		n = -n
	st.set_normal(n)
	st.set_color(_terrain_col(a.y, water_y))
	st.add_vertex(a)
	st.set_color(_terrain_col(b.y, water_y))
	st.add_vertex(b)
	st.set_color(_terrain_col(c.y, water_y))
	st.add_vertex(c)


func _await_frames(n: int) -> void:
	for _i in n:
		await process_frame
		await RenderingServer.frame_post_draw


func _run_gpu(report_path: String) -> void:
	var shots_dir: String = _arg_value("--shots=", ART_DEFAULT + "/screenshots")
	DirAccess.make_dir_recursive_absolute(shots_dir)

	# Environment and lights.
	var we := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var psm := ProceduralSkyMaterial.new()
	psm.sky_top_color = Color(0.22, 0.48, 0.85)
	psm.sky_horizon_color = Color(0.74, 0.86, 0.98)
	psm.ground_horizon_color = Color(0.62, 0.68, 0.70)
	psm.ground_bottom_color = Color(0.25, 0.3, 0.32)
	sky.sky_material = psm
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.62, 0.70, 0.80)
	env.ambient_light_energy = 0.55
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	we.environment = env
	root.add_child(we)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-42.0, 32.0, 0.0)
	sun.light_energy = 1.4
	sun.light_color = Color(1.0, 0.96, 0.88)
	root.add_child(sun)

	var cam := Camera3D.new()
	cam.fov = 55.0
	cam.near = 1.0
	cam.far = 6000.0
	root.add_child(cam)
	cam.current = true

	# Build 1 km x 1 km lake bathymetry on 512x512 (2 m cells).
	var n: int = 512
	var cell: float = 2.0
	var org: float = -512.0
	var floors := PackedFloat32Array()
	floors.resize(n * n)
	var t_f0: int = Time.get_ticks_usec()
	for iz in n:
		var z: float = org + (float(iz) + 0.5) * cell
		for ix in n:
			var x: float = org + (float(ix) + 0.5) * cell
			floors[ix + n * iz] = proc_lake_floor(x, z, 512.0, 512.0)
	var floor_fill_ms: float = float(Time.get_ticks_usec() - t_f0) * 0.001

	var model = LakeModel.new()
	model.tick_dt = 0.1
	model.build_from_floor_array(floors, n, n, cell, org, org, 10.0, 3.0)

	# Static floor texture (FORMAT_RF) uploaded ONCE.
	var t_ft0: int = Time.get_ticks_usec()
	var floor_bytes: PackedByteArray = floors.to_byte_array()
	var floor_img: Image = Image.create_from_data(n, n, false, Image.FORMAT_RF, floor_bytes)
	var floor_tex := ImageTexture.create_from_image(floor_img)
	var floor_tex_ms: float = float(Time.get_ticks_usec() - t_ft0) * 0.001

	# Dynamic deviation texture (FORMAT_RF).
	var dev_img: Image = Image.create_from_data(n, n, false, Image.FORMAT_RF, model.dev_values.to_byte_array())
	var dev_tex := ImageTexture.create_from_image(dev_img)

	# Terrain static mesh (stride 4 = 8 m triangles -> fast & clean).
	var terrain_mi := MeshInstance3D.new()
	terrain_mi.mesh = _build_terrain_mesh(floors, n, n, cell, org, 2)
	var tmat := StandardMaterial3D.new()
	tmat.vertex_color_use_as_albedo = true
	tmat.roughness = 0.95
	tmat.cull_mode = BaseMaterial3D.CULL_DISABLED
	terrain_mi.material_override = tmat
	root.add_child(terrain_mi)

	var mat := _make_gpu_water_material(floor_tex, dev_tex, n)
	var water_mi := MeshInstance3D.new()
	water_mi.material_override = mat
	root.add_child(water_mi)

	var res: Dictionary = {
		"lake_area_m2": 1024.0 * 1024.0,
		"lake_size_label": "1024 m × 1024 m (1 км²)",
		"bathymetry_texels": n * n,
		"initial_water_volume_m3": snappedf(model.total_volume_ml() * 1e-6, 0.0),
		"shore_spawn_candidates_count": model.shore_indices.size(),
		"model_build_ms": snappedf(model.build_ms, 0.01),
		"floor_texture_upload_once_ms": snappedf(floor_tex_ms, 0.01),
		"floor_array_fill_ms": snappedf(floor_fill_ms, 0.1),
	}

	# Measure dynamic dev_tex packing + upload cost (512x512 R32F = 1 MB):
	var upd_ms_list := []
	for k in 30:
		var tu0: int = Time.get_ticks_usec()
		var b: PackedByteArray = model.dev_values.to_byte_array()
		dev_img.set_data(n, n, false, Image.FORMAT_RF, b)
		dev_tex.update(dev_img)
		upd_ms_list.append(float(Time.get_ticks_usec() - tu0) * 0.001)
	var upd_stats := _stats_of_array(upd_ms_list)
	res["dev_texture_full_update_512x512_ms"] = {"mean_ms": snappedf(upd_stats["mean"], 0.001), "p95_ms": snappedf(upd_stats["p95"], 0.001)}

	# Set camera to wide cinematic aerial view over lake (whole lake visible).
	cam.position = Vector3(-520.0, 620.0, 690.0)
	cam.look_at(Vector3(20.0, 5.0, 0.0), Vector3.UP)
	await _await_frames(5)

	# --- Phase A: GPU surface 256x256 quads (131,072 tris) + live two-scale CPU lake ---
	var t_mesh_a0: int = Time.get_ticks_usec()
	water_mi.mesh = _build_static_grid_mesh(256, 512.0)
	var mesh_a_build_ms: float = float(Time.get_ticks_usec() - t_mesh_a0) * 0.001

	var pa := await _measure_live_phase(model, mat, dev_tex, dev_img, water_mi, 100, "GPU 256x256 (131k tris) + двухмасштабный солвер")
	pa["water_mesh_built_once_ms"] = snappedf(mesh_a_build_ms, 0.1)
	pa["water_mesh_quads"] = 256 * 256
	pa["water_triangles"] = 256 * 256 * 2
	res["phase_gpu_256"] = pa
	print("GPU Phase A (131k tris): avg frame ms=", pa["wall_frame_mean_ms"], " p95=", pa["wall_frame_p95_ms"], " FPS~=", pa["approx_fps"], " cpu_step_mean_ms=", pa["model_step_mean_ms"], " cpu_work_per_frame_ms=", pa["cpu_work_per_frame_ms"])

	# Add visible ripple rings around center/island shore for screenshot 1 (so rings mid-expansion at capture).
	var t_vis_base: float = pa["visual_time_end"]
	# Concentric multi-splash sites in open water (guaranteed underwater floor < 5 m):
	for site in [Vector2(-60.0, 40.0), Vector2(80.0, 110.0), Vector2(-120.0, -90.0)]:
		for k in 3:
			model.ripples.append(Vector4(site.x, site.y, t_vis_base - (0.6 + float(k) * 1.3), 0.5))
	while model.ripples.size() > 16:
		model.ripples.pop_front()
	_set_render_ripples(mat, model.ripples)
	await _await_frames(3)
	cam.position = Vector3(-520.0, 620.0, 690.0)
	cam.look_at(Vector3(20.0, 5.0, 0.0), Vector3.UP)
	await _await_frames(4)
	await _save_png(shots_dir + "/big_lake_gpu_1km_aerial_ripples.png")

	# --- Phase B: GPU surface 512x512 quads (524,288 tris) ---
	var t_mesh_b0: int = Time.get_ticks_usec()
	water_mi.mesh = _build_static_grid_mesh(512, 512.0)
	var mesh_b_build_ms: float = float(Time.get_ticks_usec() - t_mesh_b0) * 0.001
	var pb := await _measure_live_phase(model, mat, dev_tex, dev_img, water_mi, 100, "GPU 512x512 (524k tris) + двухмасштабный солвер")
	pb["water_mesh_built_once_ms"] = snappedf(mesh_b_build_ms, 0.1)
	pb["water_mesh_quads"] = 512 * 512
	pb["water_triangles"] = 512 * 512 * 2
	res["phase_gpu_512"] = pb
	print("GPU Phase B (524k tris): avg frame ms=", pb["wall_frame_mean_ms"], " p95=", pb["wall_frame_p95_ms"], " FPS~=", pb["approx_fps"], " cpu_step_mean_ms=", pb["model_step_mean_ms"])

	# Screenshot 2: closer view of shoreline & beach + active splash rings.
	# Splash rings near southern sandy beach and island shore in open water:
	for site in [Vector2(-35.0, 170.0), Vector2(55.0, 195.0), Vector2(95.0, 75.0)]:
		for k in 3:
			model.ripples.append(Vector4(site.x, site.y, t_vis_base + 0.5 - (0.6 + float(k) * 1.3), 0.55))
	while model.ripples.size() > 16:
		model.ripples.pop_front()
	_set_render_ripples(mat, model.ripples)
	cam.position = Vector3(-150.0, 190.0, 520.0)
	cam.look_at(Vector3(20.0, 10.0, 160.0), Vector3.UP)
	await _await_frames(5)
	await _save_png(shots_dir + "/big_lake_gpu_shore_and_ripples_closeup.png")

	# --- Phase C (control): Naive Stage 0 CPU ArrayMesh rebuild on S6 every 0.14 s in the SAME window ---
	print("--- GPU Control Phase C: Stage 0 CPU mesh rebuild on S6 ---")
	water_mi.visible = false
	terrain_mi.visible = false
	# Build small offset S6 rock + water visuals in isolated container far away (x + 6000) so camera looks at it:
	var c_s6: Dictionary = Scenarios.create_scenario(5)
	# Shift S6 visual root position via dedicated Node3D container at world origin (move camera to S6 coords).
	var rock_mi := MeshInstance3D.new()
	rock_mi.mesh = c_s6["field"].build_rock_mesh()
	var rmat := StandardMaterial3D.new()
	rmat.vertex_color_use_as_albedo = true
	rmat.cull_mode = BaseMaterial3D.CULL_DISABLED
	rock_mi.material_override = rmat
	root.add_child(rock_mi)
	var w_s0_mi := MeshInstance3D.new()
	var wmat := StandardMaterial3D.new()
	wmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	wmat.albedo_color = Color(1, 1, 1, 0.9)
	wmat.vertex_color_use_as_albedo = true
	wmat.cull_mode = BaseMaterial3D.CULL_DISABLED
	w_s0_mi.material_override = wmat
	root.add_child(w_s0_mi)
	cam.position = Vector3(-22.0, 195.0, 130.0)
	cam.look_at(Vector3(-14.0, 0.0, 0.0), Vector3.UP)

	# Replicate lab _process mesh policy (rebuild water mesh every 0.14 s even if active_list == 0):
	var pc_frames := 45
	var pc_wall_ms := []
	var pc_mesh_ms := []
	var t_prev: int = Time.get_ticks_usec()
	var mesh_acc: float = 0.0
	for f in pc_frames:
		mesh_acc += 0.14 # force rebuild cadence comparable to 0.14 s timer (every frame at low FPS)
		var tm0: int = Time.get_ticks_usec()
		w_s0_mi.mesh = SurfaceMesh.build_water_mesh(c_s6["sim"], float(f) * 0.1)
		pc_mesh_ms.append(float(Time.get_ticks_usec() - tm0) * 0.001)
		# Also step sim as lab does when not paused (lake mostly sleeping after first few):
		c_s6["sim"].step()
		await process_frame
		await RenderingServer.frame_post_draw
		var t_now: int = Time.get_ticks_usec()
		pc_wall_ms.append(float(t_now - t_prev) * 0.001)
		t_prev = t_now
	var pcw := _stats_of_array(pc_wall_ms.slice(3))
	var pcm := _stats_of_array(pc_mesh_ms)
	res["control_stage0_cpu_mesh_every_0_14s_S6"] = {
		"wall_frame_mean_ms": snappedf(pcw["mean"], 0.1),
		"wall_frame_p95_ms": snappedf(pcw["p95"], 0.1),
		"approx_fps": snappedf(1000.0 / maxf(0.01, float(pcw["mean"])), 0.1),
		"cpu_water_mesh_rebuild_mean_ms": snappedf(pcm["mean"], 0.1),
		"cpu_water_mesh_rebuild_max_ms": snappedf(pcm["max"], 0.1),
		"note": "Lab _process calls _rebuild_water_meshes every 0.14 s whenever not paused, even when active_list == 0.",
	}
	print("Control S6 CPU mesh rebuild: wall frame mean ms=", res["control_stage0_cpu_mesh_every_0_14s_S6"]["wall_frame_mean_ms"], " FPS~=", res["control_stage0_cpu_mesh_every_0_14s_S6"]["approx_fps"], " mesh build mean ms=", pcm["mean"])

	# Restore nice GPU lake as final frame state for clean exit.
	rock_mi.queue_free()
	w_s0_mi.queue_free()

	var ok: bool = int(model.balance_error_ml()) == 0
	res["model_final_balance_error_ml"] = model.balance_error_ml()
	res["rendering_method"] = "gl_compatibility (opengl3)"
	res["gpu"] = RenderingServer.get_video_adapter_name()
	res["all_ok"] = ok
	print("BIG_LAKE_GPU_BENCH: ", "PASS" if ok else "FAIL")
	_write_json(report_path, res)
	quit(0 if ok else 1)


func _set_render_ripples(mat: ShaderMaterial, ripples_arr: Array) -> void:
	# Pack 16 Vector4 into fixed array for shader uniform vec4[16].
	var packed := []
	packed.resize(16)
	for i in 16:
		if i < ripples_arr.size():
			packed[i] = ripples_arr[i]
		else:
			packed[i] = Vector4(0, 0, -1000.0, 0.0)
	mat.set_shader_parameter("ripples", packed)


func _measure_live_phase(model, mat: ShaderMaterial, dev_tex: ImageTexture, dev_img: Image, _wmi: MeshInstance3D, frames: int, label: String) -> Dictionary:
	model.set_macro_inflow_rate(80.0)
	var wall_ms := []
	var cpu_work_ms := []
	var step_ms := []
	var upload_count: int = 0
	var visual_time: float = float(model.sim_time_s) + 50.0
	var t_prev: int = Time.get_ticks_usec()
	# Warmup 5 frames excluded from stats.
	for f in range(-5, frames):
		var w0: int = Time.get_ticks_usec()
		# Advance fixed simulation time matching frame pace (step 0.1 s up to 2 times per frame):
		var steps_this_frame: int = 1 if (f % 2 == 0) else 0
		# Inject local activities periodically to simulate live lake (boat/rock splashes & shore splashes):
		if f % 11 == 0:
			# Open deep water splash (O(1) + GPU ripple):
			var sx: float = -220.0 + float((f * 37) % 440)
			var sz: float = -220.0 + float((f * 53) % 440)
			model.add_open_water_splash(sx, sz, 5.0, 0.25)
		if f % 23 == 0:
			# Local shore splash (wakes only local shore cells):
			var pick: int = int(model.shore_indices[(f * 31) % maxi(1, model.shore_indices.size())])
			var px: float = model.origin_x + (float(pick % model.nx) + 0.5) * model.cell_m
			var pz: float = model.origin_z + (float(pick / model.nx) + 0.5) * model.cell_m
			model.pour_local_patch(px, pz, 4.0, 12.0)
		for _s in steps_this_frame:
			model.step()
			step_ms.append(float(model.last_tick_ms))
		visual_time += 0.016
		mat.set_shader_parameter("u_time", visual_time)
		mat.set_shader_parameter("macro_level", float(model.macro_level_m()))

		# Upload deviation texture ONLY on frames where local deviations changed.
		if model.dev_dirty_any:
			dev_img.set_data(model.nx, model.nz, false, Image.FORMAT_RF, model.dev_values.to_byte_array())
			dev_tex.update(dev_img)
			model.dev_dirty_any = false
			upload_count += 1
		_set_render_ripples(mat, model.ripples)
		await process_frame
		await RenderingServer.frame_post_draw
		var w1: int = Time.get_ticks_usec()
		if f >= 0:
			wall_ms.append(float(w1 - t_prev) * 0.001)
			cpu_work_ms.append(float(w1 - w0) * 0.001)
		t_prev = w1

	model.set_macro_inflow_rate(0.0)
	var wst := _stats_of_array(wall_ms)
	var cst := _stats_of_array(cpu_work_ms)
	var sst := _stats_of_array(step_ms)
	return {
		"label": label,
		"frames_measured": frames,
		"wall_frame_mean_ms": snappedf(wst["mean"], 0.1),
		"wall_frame_p95_ms": snappedf(wst["p95"], 0.1),
		"approx_fps": snappedf(1000.0 / maxf(0.01, float(wst["mean"])), 0.1),
		"cpu_work_per_frame_mean_ms": snappedf(cst["mean"], 0.1),
		"cpu_work_per_frame_p95_ms": snappedf(cst["p95"], 0.1),
		"cpu_work_per_frame_ms": snappedf(cst["mean"], 0.1),
		"model_step_mean_ms": snappedf(sst["mean"], 0.001),
		"model_step_p95_ms": snappedf(sst["p95"], 0.001),
		"dev_texture_uploads_in_%d_frames" % frames: upload_count,
		"active_shore_end": model.count_active_shore(),
		"balance_error_ml": model.balance_error_ml(),
		"visual_time_end": visual_time,
	}


func _save_png(path: String) -> void:
	await _await_frames(3)
	var img: Image = root.get_texture().get_image()
	if img != null and not img.is_empty():
		img.save_png(path)
		print("SHOT_SAVED: ", path, " ", img.get_width(), "x", img.get_height())
	else:
		push_error("Screenshot empty: " + path)
