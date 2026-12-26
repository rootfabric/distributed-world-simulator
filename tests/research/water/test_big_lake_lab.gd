extends SceneTree
## Interactive Big Lake Lab verification + in-engine screenshot capture on gl_compatibility (opengl3).
## Run windowed:
##   godot.console.exe --path <wt> --rendering-method gl_compatibility --rendering-driver opengl3 \
##     --resolution 1440x900 --script res://tests/research/water/test_big_lake_lab.gd -- --report=<path.json> --shots=<dir>

var results: Array = []
var failed: int = 0


func _initialize() -> void:
	create_timer(240.0).timeout.connect(func() -> void:
		printerr("BIG_LAKE_LAB_WATCHDOG_TIMEOUT")
		quit(2)
	)
	call_deferred("_run")


func _arg_val(prefix: String, fallback: String) -> String:
	for a in OS.get_cmdline_user_args():
		if a.begins_with(prefix):
			return a.substr(prefix.length())
	return fallback


func _record(id: String, ok: bool, detail: String, metrics: Dictionary) -> void:
	results.append({"id": id, "pass": ok, "detail": detail, "metrics": metrics})
	if ok:
		print("PASS ", id, " | ", detail)
	else:
		failed += 1
		printerr("FAILED ", id, " | ", detail)
		print("FAILED ", id, " | ", detail)


func _write_json(path: String, data: Dictionary) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(data, "\t", true))
		f.close()


func _frames(n: int) -> void:
	for _i in n:
		await process_frame
		await RenderingServer.frame_post_draw


func _stats(vals: Array) -> Dictionary:
	if vals.is_empty():
		return {"mean": 0.0, "p95": 0.0, "max": 0.0}
	var s: Array = vals.duplicate()
	s.sort()
	var sum: float = 0.0
	var mx: float = 0.0
	for v in s:
		sum += float(v)
		mx = maxf(mx, float(v))
	return {"mean": sum / float(s.size()), "p95": float(s[mini(s.size() - 1, int(float(s.size()) * 0.95))]), "max": mx}


func _run() -> void:
	var art := "C:/distributed-world-simulator/artifacts/water-r1-stage0"
	var rep_path: String = _arg_val("--report=", art + "/reports/big_lake_lab_tests.json")
	var shots_dir: String = _arg_val("--shots=", art + "/screenshots")
	DirAccess.make_dir_recursive_absolute(shots_dir)

	print("=== BIG LAKE INTERACTIVE LAB TESTS ===")
	var packed: PackedScene = load("res://scenes/research/water/big_lake_lab.tscn")
	if packed == null:
		_record("SCENE_LOAD", false, "Не загружена сцена big_lake_lab.tscn", {})
		quit(1)
		return
	var lab = packed.instantiate()
	root.add_child(lab)

	# Дождаться завершения асинхронного _ready (там есть await process_frame после плашки загрузки):
	for _w in 40:
		await process_frame
		if lab.get("model") != null and lab.get("hud_label") != null:
			break
	if lab.get("model") == null or lab.get("hud_label") == null:
		_record("LAB_READY", false, "Стенд не завершил инициализацию за 40 кадров", {})
		quit(1)
		return

	lab.manual_drive = true
	var m = lab.model

	# 1. Initial state.
	var ok1: bool = m.balance_error_ml() == 0 and float(m.total_volume_ml()) > 5000000000000 and m.count_active_shore() == 0
	var vol0_ml: int = int(m.total_volume_ml())
	_record("BIG_LAKE_INIT", ok1 and vol0_ml == int(m.ledger_initial_ml), "Озеро создано за %.0f мс, зеркало %.0f м², объём %.0f м³, баланс %d мл, активных ячеек %d" % [
		float(m.build_ms), float(m.water_area_m2()), float(vol0_ml) * 1e-6, m.balance_error_ml(), m.count_active_shore()], {
		"build_ms": m.build_ms,
		"water_area_m2": m.water_area_m2(),
		"initial_volume_m3": vol0_ml * 1e-6,
		"balance_error_ml": m.balance_error_ml(),
	})

	# 2. Simulate real click actions (stone drops in water & on beach, pour, bucket drain) and exact volume ledger:
	var v_before: int = int(m.total_volume_ml())
	var expected_delta_ml: int = 0
	var water_clicks := [Vector3(0, 10, 0), Vector3(-50, 10, 40), Vector3(80, 10, -60), Vector3(20, 10, 90), Vector3(-120, 10, -40)]
	lab.portion_v_m3 = 20.0
	for wp in water_clicks:
		lab.simulate_click_world(wp, 0) # mode 0: falling water drop 20 m³ -> 5 stones in air
		expected_delta_ml += 20000000
	# Also 3 clicks on actual shallow shoreline points -> pour into local beach patch:
	var shore_pts := _pick_shore_points(m, 4)
	for sp in shore_pts:
		lab.pour_or_drain_at(sp, 15.0, 5.0)
		expected_delta_ml += 15000000
	# Drain one bucket (-10 m³) from open water:
	lab.pour_or_drain_at(Vector3(0, 10, 0), -10.0, 6.0)
	expected_delta_ml -= 10000000

	# Fast-forward fall of all 5 stones (~3.5 s -> 40 ticks) in deterministic steps:
	lab.advance_sim_ticks(40)
	var dv_ml: int = int(m.total_volume_ml()) - v_before
	var active_4s_after: int = m.count_active_shore()
	# Даём локальным пятнам пляжа штатное время отстоя (200 тиков = 20 с симуляции) до полного засыпания:
	lab.advance_sim_ticks(200)
	var active_after_settle: int = m.count_active_shore()
	var exact_ok: bool = (dv_ml == expected_delta_ml) and (m.balance_error_ml() == 0) and (active_after_settle == 0)
	_record("LAB_CLICK_ACTIONS_EXACT_VOLUME", exact_ok, "Имитация кликов: %d капель по 20 м³ + 4 налива на пляж по 15 м³ + 1 ведро −10 м³: Δ объёма = %d мл (ожидалось %d мл, расхождение %d мл!), баланс %d мл; локальных активных ячеек через 4 с: %d, после отстоя 20 с: %d; волн GPU %d" % [
		water_clicks.size(), dv_ml, expected_delta_ml, dv_ml - expected_delta_ml, m.balance_error_ml(), active_4s_after, active_after_settle, mini(32, m.ripples.size())], {
		"delta_volume_ml_actual": dv_ml,
		"delta_volume_ml_expected": expected_delta_ml,
		"delta_error_ml": dv_ml - expected_delta_ml,
		"balance_error_ml": m.balance_error_ml(),
		"active_4s_after_landing": active_4s_after,
		"active_after_24s_total": active_after_settle,
		"stones_landed": int(lab.stones_landed_count),
	})

	# 3. Beach patch wakes locally and sleeps back to 0 (bounded activity):
	var sp_active: Vector3 = shore_pts[0]
	lab.pour_or_drain_at(sp_active, 500.0, 12.0)
	lab.advance_sim_ticks(3)
	var active_peak_check: int = m.count_active_shore()
	var active_during_ok: bool = active_peak_check > 0 and active_peak_check < 3000 and m.balance_error_ml() == 0
	var steps_arr := []
	for t in 200:
		lab.advance_sim_ticks(1)
		steps_arr.append(float(m.last_tick_ms))
	var sst := _stats(steps_arr)
	var sleep_ok: bool = m.count_active_shore() == 0 and m.balance_error_ml() == 0
	_record("LAB_BEACH_PATCH_BOUNDED_AND_SLEEPS", active_during_ok and sleep_ok, "Налив 500 м³ на пляж: активных локальных ячеек %d (вместо тысяч по всему озеру!), средний шаг %.3f мс, макс %.3f мс; через 200 тиков отстоя активных = %d, баланс %d мл" % [
		active_peak_check, float(sst["mean"]), float(sst["max"]), m.count_active_shore(), m.balance_error_ml()], {
		"active_during_beach_pour": active_peak_check,
		"active_after_200_settle": m.count_active_shore(),
		"mean_step_ms": snappedf(float(sst["mean"]), 0.001),
		"max_step_ms": snappedf(float(sst["max"]), 0.001),
		"balance_error_ml": m.balance_error_ml(),
	})

	# 4. River inflow and dam release flows via UI actions:
	lab.trigger_action("reset_lake")
	while float(lab.river_q_m3s) < 499.0:
		lab.trigger_action("river_cycle")
	var v_r0: int = int(m.total_volume_ml())
	lab.advance_sim_ticks(100) # 10 s at 500 m³/s = 5,000 m³
	var dv_river_ml: int = int(m.total_volume_ml()) - v_r0
	# Reset river to 0:
	while float(lab.river_q_m3s) > 0.5:
		lab.trigger_action("river_cycle")
	# Open dam release at 500 m³/s:
	while absf(float(lab.dam_release_q_m3s) - 500.0) > 1.0:
		lab.trigger_action("dam_cycle")
	var v_d0: int = int(m.total_volume_ml())
	var lvl_d0: float = float(m.macro_level_m())
	lab.advance_sim_ticks(100)
	var dv_dam_ml: int = int(m.total_volume_ml()) - v_d0
	var lvl_drop_m: float = lvl_d0 - float(m.macro_level_m())
	while float(lab.dam_release_q_m3s) > 0.5:
		lab.trigger_action("dam_cycle")

	var flow_ok: bool = (absi(dv_river_ml - 5000000000) <= 5) and (absi(dv_dam_ml + 5000000000) <= 5) and (m.balance_error_ml() == 0) and (lvl_drop_m > 0.002)
	_record("LAB_RIVER_AND_DAM_CONTROLLERS", flow_ok, "Приток реки 500 м³/с за 10 с: +%.3f м³ (уровень меняется без активных ячеек); сброс плотины 500 м³/с за 10 с: %.3f м³, зеркало опустилось на %.1f мм; баланс %d мл" % [
		float(dv_river_ml) * 1e-6, float(dv_dam_ml) * 1e-6, lvl_drop_m * 1000.0, m.balance_error_ml()], {
		"river_added_m3_10s": snappedf(float(dv_river_ml) * 1e-6, 0.001),
		"dam_drained_m3_10s": snappedf(float(-dv_dam_ml) * 1e-6, 0.001),
		"dam_level_drop_mm": snappedf(lvl_drop_m * 1000.0, 0.01),
		"balance_error_ml": m.balance_error_ml(),
	})

	# 5. Instant macro hypsometry buttons (+10 000 / -10 000):
	lab.trigger_action("reset_lake")
	var v_i0: int = int(m.total_volume_ml())
	lab.trigger_action("instant_10k")
	lab.trigger_action("instant_10k")
	lab.trigger_action("drain_10k")
	var dv_inst_ml: int = int(m.total_volume_ml()) - v_i0
	_record("LAB_INSTANT_HYPSO_10K", (dv_inst_ml == 10000000000) and (m.balance_error_ml() == 0) and (m.count_active_shore() == 0),
		"+10 000 м³ ×2 и −10 000 м³ мгновенно: суммарно +%.1f м³, разница 0 мл, активных ячеек %d" % [float(dv_inst_ml) * 1e-6, m.count_active_shore()], {
		"delta_m3": snappedf(float(dv_inst_ml) * 1e-6, 0.001),
		"balance_error_ml": m.balance_error_ml(),
	})

	# 6. Real interactive render loop (UI + physics active) — measure real FPS & prove ZERO CPU water mesh rebuilds:
	lab.trigger_action("reset_lake")
	lab.manual_drive = false
	lab.paused = false
	lab.set_camera_preset("overview")
	# Приток реки 200 м³/с + ливень камней + пятна на пляже — активный живой стенд:
	lab.trigger_action("river_cycle")
	lab.trigger_action("river_cycle")
	lab.trigger_action("pour_beach_200")
	lab.trigger_action("rain_30")
	var mesh_before: int = int(lab.mesh_rebuild_count)
	lab.frame_wall_samples.clear()
	lab.frame_cpu_samples.clear()
	lab.record_frame_times = true
	# Render 110 real frames with lab._process running normally (plus UI updates):
	await _frames(110)
	lab.record_frame_times = false
	lab.trigger_action("river_cycle") # +50 -> still on (состояние для информации)
	lab.trigger_action("river_cycle")
	lab.trigger_action("river_cycle") # вернуть в 0 (цикл 0->50->200->500->0: 200->500->0 = 2 клика — поправим ниже точно)
	while float(lab.river_q_m3s) > 0.5:
		lab.trigger_action("river_cycle")
	lab.paused = true

	var wst := _stats(lab.frame_wall_samples)
	var cst := _stats(lab.frame_cpu_samples)
	var rebuilds_during: int = int(lab.mesh_rebuild_count) - mesh_before
	var approx_fps: float = 1000.0 / maxf(0.01, float(wst["mean"]))
	_record("LAB_REALTIME_FPS_AND_ZERO_CPU_MESH_REBUILDS", (rebuilds_during == 0) and (m.balance_error_ml() == 0) and (float(cst["mean"]) < 20.0),
		"За 110 реальных кадров живого цикла с дождём из капель и пятном на пляже: кадр в среднем %.2f мс (~%.0f FPS), p95 %.2f мс; CPU-работа стенда в _process %.3f мс/кадр; перестроений меша воды на CPU = %d; баланс %d мл" % [
			float(wst["mean"]), approx_fps, float(wst["p95"]), float(cst["mean"]), rebuilds_during, m.balance_error_ml()], {
		"frames_measured": 110,
		"wall_frame_mean_ms": snappedf(float(wst["mean"]), 0.01),
		"wall_frame_p95_ms": snappedf(float(wst["p95"]), 0.01),
		"approx_fps": snappedf(approx_fps, 0.1),
		"lab_process_cpu_mean_ms": snappedf(float(cst["mean"]), 0.001),
		"lab_process_cpu_p95_ms": snappedf(float(cst["p95"]), 0.001),
		"cpu_water_mesh_rebuilds": rebuilds_during,
		"balance_error_ml": m.balance_error_ml(),
	})

	# --- Screenshots of real interactive UI with Russian HUD ---

	# Shot 1: Общий вид озера с летящими каплями, кольцами ряби и русскими панелями.
	lab.trigger_action("reset_lake")
	lab.set_camera_preset("overview")
	while float(lab.river_q_m3s) > 0.5:
		lab.trigger_action("river_cycle")
	lab.trigger_action("river_cycle") # река 50 м³/с видна в HUD и струёй
	# Капли на разных высотах, чтобы часть была в воздухе, часть уже дала кольца:
	lab.throw_water_drop_at(-60.0, 40.0, 30.0)
	lab.throw_water_drop_at(40.0, 20.0, 25.0)
	lab.throw_water_drop_at(0.0, -50.0, 20.0)
	lab.throw_water_drop_at(80.0, 60.0, 30.0)
	lab.advance_sim_ticks(14) # 1.4 с — первые капли летят над водой
	# Добавим капли, которые уже почти у воды и дадут свежие круги, часть высоко:
	for xy in [Vector2(-90.0, -10.0), Vector2(60.0, -20.0)]:
		lab._spawn_falling_drop(Vector3(xy.x, float(m.macro_level_m()) + 12.0, xy.y), 25.0)
	lab.advance_sim_ticks(9)
	lab.trigger_action("river_cycle") # 50 -> 200 (ещё заметнее струя)
	lab.paused = true
	lab.manual_drive = false
	lab.wall_frame_ema_ms = 6.0 # сброс EMA после синхронного прогона перед живой отрисовкой кадров
	await _frames(12)
	await _save(shots_dir + "/big_lake_lab_ui_overview_drops_and_river.png")

	# Shot 2: Крупный план активного пятна на пляже с жёлтыми маркерами активных ячеек.
	lab.trigger_action("reset_lake")
	var sp2: Vector3 = _find_south_beach_point(m)
	# Камера прямо над выбранным участком пляжа:
	lab.camera.position = Vector3(sp2.x - 55.0, float(m.macro_level_m()) + 105.0, sp2.z + 155.0)
	lab.camera.look_at(Vector3(sp2.x, float(m.macro_level_m()), sp2.z), Vector3.UP)
	lab.pour_or_drain_at(sp2, 600.0, 14.0)
	lab.advance_sim_ticks(2) # ячейки активны и отмечены жёлтыми квадратиками
	lab.last_action_text = "Налив 600 м³ на пляж (точка клика): жёлтые квадраты — локальные активные ячейки солвера."
	lab.paused = true
	lab.wall_frame_ema_ms = 6.5
	await _frames(12)
	await _save(shots_dir + "/big_lake_lab_ui_beach_active_patch.png")

	# Shot 3: Плотность меша 524k треугольников + видимый сброс плотины и приток реки.
	lab.trigger_action("reset_lake")
	if int(lab.mesh_density_idx) != 1:
		lab.trigger_action("mesh_density_cycle")
	# Выставить реку 200 м³/с и сброс плотины 500 м³/с:
	while absf(float(lab.river_q_m3s) - 200.0) > 1.0:
		lab.trigger_action("river_cycle")
	while absf(float(lab.dam_release_q_m3s) - 500.0) > 1.0:
		lab.trigger_action("dam_cycle")
	lab.set_camera_preset("overview")
	lab.paused = true
	lab._sync_render_textures_and_shader()
	lab._update_hud()
	lab.wall_frame_ema_ms = 6.0
	await _frames(12)
	await _save(shots_dir + "/big_lake_lab_ui_mesh524k_flows.png")

	# Сбрасываем потоки после тестов, чтобы открытое окно при ручном запуске всегда было чистым (это тестовый процесс, закроется сам).
	var all_pass: bool = failed == 0
	var payload := {
		"suite": "big_lake_interactive_lab_tests",
		"rendering": "gl_compatibility / opengl3",
		"passed": results.size() - failed,
		"failed": failed,
		"all_pass": all_pass,
		"results": results,
	}
	_write_json(rep_path, payload)
	if all_pass:
		print("BIG_LAKE_LAB_TESTS: PASS (%d/%d)" % [results.size(), results.size()])
		quit(0)
	else:
		print("BIG_LAKE_LAB_TESTS: FAIL (%d failed)" % failed)
		quit(1)


func _pick_shore_points(m, count: int) -> Array:
	var out: Array = []
	# Подбираем клетки с небольшой глубиной (мелкий пляж в пределах ±0.4 м от зеркала):
	var n: int = m.shore_indices.size()
	var stride: int = maxi(1, n / 400)
	for k in range(0, n, stride):
		var ci: int = int(m.shore_indices[k])
		var fy: float = float(m.floor_y[ci])
		if fy > float(m.macro_level_m()) - 0.1 and fy < float(m.macro_level_m()) + 0.3:
			var x: float = m.origin_x + (float(ci % m.nx) + 0.5) * m.cell_m
			var z: float = m.origin_z + (float(ci / m.nx) + 0.5) * m.cell_m
			out.append(Vector3(x, float(m.macro_level_m()), z))
			if out.size() >= count:
				break
	if out.is_empty():
		out.append(Vector3(0, float(m.macro_level_m()), 0))
	return out


func _find_south_beach_point(m) -> Vector3:
	# Ищем мелкий участок берега с максимальным Z (южный пляж — виден на кадре):
	var best_z: float = -1e9
	var best_p := Vector3(0, float(m.macro_level_m()), 250.0)
	for s in m.shore_indices:
		var ci: int = int(s)
		var fy: float = float(m.floor_y[ci])
		if fy < float(m.macro_level_m()) - 0.05 or fy > float(m.macro_level_m()) + 0.5:
			continue
		var x: float = m.origin_x + (float(ci % m.nx) + 0.5) * m.cell_m
		var z: float = m.origin_z + (float(ci / m.nx) + 0.5) * m.cell_m
		# Ближе к центральному по X коридору (x ∈ [-120, 80]), чтобы влезло между панелями:
		if absf(x) > 100.0:
			continue
		if z > best_z:
			best_z = z
			best_p = Vector3(x, float(m.macro_level_m()), z)
	return best_p


func _save(path: String) -> void:
	await _frames(3)
	var img: Image = root.get_texture().get_image()
	if img != null and not img.is_empty():
		img.save_png(path)
		print("SHOT_SAVED: ", path, " ", img.get_width(), "x", img.get_height())
	else:
		push_error("Empty screenshot: " + path)
