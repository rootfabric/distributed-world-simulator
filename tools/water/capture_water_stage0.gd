extends SceneTree
## Automated screenshot capture of the 6 Stage 0 water scenarios on gl_compatibility (opengl3).
## Uses ONLY in-engine viewport texture readback after RenderingServer.frame_post_draw
## (no CUA, no desktop screenshots, no SendKeys).
##
## Run:
##   godot.windows.editor.double.x86_64.console.exe --path <wt> --rendering-method gl_compatibility \
##     --rendering-driver opengl3 --resolution 1440x900 --position 30,30 \
##     --script res://tools/water/capture_water_stage0.gd -- --capture=<abs_dir>

const Scenarios = preload("res://scripts/research/water/water_stage0_scenarios.gd")

var lab = null
var out_dir: String = ""
var shots: Array = []


func _initialize() -> void:
	create_timer(280.0).timeout.connect(func() -> void:
		printerr("CAPTURE_WATCHDOG_TIMEOUT")
		quit(2)
	)
	var args: PackedStringArray = OS.get_cmdline_user_args()
	out_dir = "C:/distributed-world-simulator/artifacts/water-r1-stage0/screenshots"
	for a in args:
		if a.begins_with("--capture="):
			out_dir = a.substr(10)
	out_dir = out_dir.replace("\\", "/").rstrip("/")
	DirAccess.make_dir_recursive_absolute(out_dir)
	call_deferred("_run")


func _settle_frames(n: int = 3) -> void:
	for _i in n:
		await process_frame
		await RenderingServer.frame_post_draw


func _step_chunked(total: int, chunk: int = 15) -> void:
	var done: int = 0
	while done < total:
		var n: int = mini(chunk, total - done)
		lab.step_sim_only(n)
		done += n
		await process_frame
	lab.refresh_all()
	await _settle_frames(2)


func _save_shot(file_name: String, caption: String) -> void:
	await _settle_frames(3)
	var img: Image = root.get_texture().get_image()
	if img == null or img.is_empty():
		printerr("CAPTURE_EMPTY_IMAGE: ", file_name)
		return
	var path: String = out_dir + "/" + file_name
	var err: int = img.save_png(path)
	var sim = lab.ctx["sim"]
	var rec: Dictionary = {
		"file": path,
		"caption": caption,
		"save_error": err,
		"width": img.get_width(),
		"height": img.get_height(),
		"scenario_id": int(lab.ctx["id"]),
		"scenario_title": str(lab.ctx["title"]),
		"sim_tick": sim.tick_count,
		"volume_m3": snappedf(sim.ledger_total_m3(), 0.01),
		"balance_error_ml": sim.balance_error_ml(),
		"active_slots": sim.active_list.size(),
	}
	shots.append(rec)
	print("SHOT_SAVED: ", file_name, " ", img.get_width(), "x", img.get_height(), " err=", err, " tick=", sim.tick_count, " vol_m3=", snappedf(sim.ledger_total_m3(), 0.01), " balance_ml=", sim.balance_error_ml())


func _run() -> void:
	print("=== CAPTURE WATER STAGE 0 START (dir=", out_dir, ") ===")
	var packed: PackedScene = load("res://scenes/research/water/water_stage0_lab.tscn")
	if packed == null:
		printerr("CAPTURE_FAIL: cannot load water_stage0_lab.tscn")
		quit(1)
		return
	lab = packed.instantiate()
	root.add_child(lab)
	await _settle_frames(4)
	lab.manual_drive = true
	lab.capture_mode = true

	# --- Scenario 1: Partial fill + weir overflow ---
	lab.load_scenario(0)
	lab.manual_drive = true
	lab.set_camera_pose(Vector3(0.0, 33.0, 24.0), Vector3(-0.5, 1.5, 0.0))
	await _step_chunked(10, 10)
	await _save_shot("01_partial_fill_initial_2m.png", "Частичный налив: левый бассейн на 2.0 м (50% до гребня 4 м), правый сухой")

	Scenarios.apply_action(lab.ctx, "level_overflow_5_5m")
	Scenarios.apply_action(lab.ctx, "source_toggle_s0")
	await _step_chunked(70, 10)
	lab.set_camera_pose(Vector3(1.0, 31.0, 25.0), Vector3(-0.5, 2.0, 0.0))
	lab.refresh_all()
	await _save_shot("02_partial_fill_overflow_stream.png", "Перелив через каменную перемычку 4 м и работающий источник со струёй")

	# --- Scenario 2: U-tube interval vs CA side by side ---
	lab.load_scenario(1)
	lab.manual_drive = true
	Scenarios.apply_action(lab.ctx, "ca_reset_equal")
	lab.set_camera_pose(Vector3(18.0, 44.0, 44.0), Vector3(18.0, 1.5, 0.0), 86.0)
	await _step_chunked(40, 10)
	await _save_shot("03_u_tube_interval_vs_ca_40ticks.png", "U-лотки после 40 тиков: слева наш солвер, справа эталон 3D CA — сравнение скорости перетока")

	await _step_chunked(200, 15)
	lab.set_camera_pose(Vector3(18.0, 44.0, 44.0), Vector3(18.0, 1.5, 0.0), 86.0)
	lab.refresh_all()
	await _save_shot("04_u_tube_interval_equalized_ca_lag.png", "Спустя 240 тиков интервальный солвер выровнял уровни обоих лотков, 3D CA ещё имеет перепад")

	# --- Scenario 3: Multi-level cave 40% and drain ---
	lab.load_scenario(2)
	lab.manual_drive = true
	# Interior grotto view from inside cave mouth under the rock ceiling: shows 40% water and dry air above.
	lab.set_camera_pose(Vector3(2.8, 4.35, 7.3), Vector3(-5.5, 2.6, -0.8))
	await _step_chunked(15, 15)
	await _save_shot("05_cave_40pct_interior_grotto_view.png", "Вид изнутри пещеры под сводом (5 м): зеркало 2.0 м (40%), над водой 3 м сухого воздуха, плывёт бочка")

	# Aerial overview of both tiers (upper lake on slab + open lower water).
	lab.set_camera_pose(Vector3(13.0, 34.0, 23.0), Vector3(-2.5, 4.8, -0.5))
	lab.refresh_all()
	await _save_shot("06_cave_aerial_upper_and_lower_tiers.png", "Общий вид на два яруса: на каменной плите независимое верхнее озеро 9.0 м, ниже пещерное зеркало 2.0 м")

	Scenarios.apply_action(lab.ctx, "drain_plug_toggle")
	await _step_chunked(110, 10)
	lab.set_camera_pose(Vector3(15.0, 30.0, 20.0), Vector3(-4.0, 5.5, -1.0))
	lab.refresh_all()
	await _save_shot("07_cave_drain_open_levels_drop.png", "Скважина в плите открыта: верхнее озеро сливается в нижний зал, уровни перераспределяются")

	# --- Scenario 4: Dam sluice and breach (high initial head 7 m vs low 1 m!) ---
	lab.load_scenario(3)
	lab.manual_drive = true
	Scenarios.apply_action(lab.ctx, "gate_50")
	lab.set_camera_pose(Vector3(-13.0, 31.0, 29.0), Vector3(0.0, 2.2, -1.0))
	await _step_chunked(32, 8)
	await _save_shot("08_dam_gate50_flow.png", "Плотина: шлюз открыт на 50%, верхний уровень ~6 м, нижний наполняется через проход шлюза")

	lab.load_scenario(3)
	lab.manual_drive = true
	lab.set_camera_pose(Vector3(-13.0, 31.0, 29.0), Vector3(0.0, 2.2, -1.0))
	await _step_chunked(5, 5)
	await _save_shot("08b_dam_intact_full_head.png", "Плотина до прорыва: верхний бьеф 7 м держится плотиной, нижний бассейн почти сухой")

	Scenarios.apply_action(lab.ctx, "breach_dam")
	await _step_chunked(28, 7)
	lab.set_camera_pose(Vector3(-13.0, 31.0, 29.0), Vector3(0.0, 2.2, -1.0))
	lab.refresh_all()
	await _save_shot("09_dam_breached_sdf_flow.png", "Прорыв плотины: широкая брешь в SDF при полном напоре 7 м, перепад бьефов и сохранение объёма")

	# --- Scenario 5: River with FlowZone, PumpLink and flow arrows ---
	lab.load_scenario(4)
	lab.manual_drive = true
	Scenarios.apply_action(lab.ctx, "boost_flow_toggle")
	Scenarios.apply_action(lab.ctx, "side_flow_toggle")
	Scenarios.apply_action(lab.ctx, "pump_river_toggle")
	lab.show_arrows = true
	lab.set_camera_pose(Vector3(-46.0, 38.0, 32.0), Vector3(4.0, 1.0, 0.0))
	await _step_chunked(120, 12)
	lab.set_camera_pose(Vector3(-46.0, 38.0, 32.0), Vector3(4.0, 1.0, 0.0))
	lab.show_arrows = true
	lab.refresh_all()
	await _save_shot("10_river_current_flowzones_pump_arrows.png", "Река с уклоном: стрелки течения, зоны FlowZone (жёлтая подсветка), насос перекачки вверх и плотики")

	# --- Scenario 6: Large scale 24,000 columns ---
	lab.load_scenario(5)
	lab.manual_drive = true
	lab.show_arrows = false
	lab.set_camera_pose(Vector3(-22.0, 195.0, 130.0), Vector3(-14.0, 0.0, 0.0))
	await _step_chunked(60, 20)
	Scenarios.apply_action(lab.ctx, "large_add_5000")
	lab.refresh_all()
	await _settle_frames(3)
	await _save_shot("11_large_scale_24000_columns.png", "Большое пространство 200×120 м: 24 000 колонок, десятки миллионов литров, мгновенный налив +5 000 м³")

	Scenarios.apply_action(lab.ctx, "large_gate_toggle")
	await _step_chunked(40, 10)
	lab.set_camera_pose(Vector3(-25.0, 185.0, 125.0), Vector3(-12.0, 0.0, 0.0))
	lab.refresh_all()
	await _save_shot("12_large_scale_gate_open_flow.png", "Открыт затвор косы на большом стенде: переток воды между бассейнами с сохранением баланса")

	# Summary JSON.
	var summary: Dictionary = {
		"suite": "water_stage0_screenshot_capture",
		"rendering_method": "gl_compatibility",
		"rendering_driver": "opengl3",
		"resolution": [root.get_visible_rect().size.x, root.get_visible_rect().size.y],
		"shots_count": shots.size(),
		"all_balance_zero": shots.all(func(r): return int(r["balance_error_ml"]) == 0),
		"shots": shots,
	}
	var f := FileAccess.open(out_dir + "/capture_summary.json", FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(summary, "\t", true))
		f.close()
	print("CAPTURE_COMPLETE: shots=", shots.size(), " all_balance_zero=", summary["all_balance_zero"])
	quit(0)
