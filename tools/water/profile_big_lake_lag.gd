extends SceneTree
## Diagnostic profiler for interactive big lake lag on gl_compatibility.
## Measures real frame times WITHOUT vsync across phases of interactive load and isolates hotspots.

func _initialize() -> void:
	create_timer(180.0).timeout.connect(func() -> void: quit(2))
	call_deferred("_run")


func _stats(a: Array) -> Dictionary:
	if a.is_empty():
		return {"mean": 0.0, "p95": 0.0, "max": 0.0}
	var s: Array = a.duplicate()
	s.sort()
	var sum: float = 0.0
	var mx: float = 0.0
	for v in s:
		sum += float(v)
		mx = maxf(mx, float(v))
	return {"mean": snappedf(sum / float(s.size()), 0.001), "p95": snappedf(float(s[mini(s.size() - 1, int(float(s.size()) * 0.95))]), 0.001), "max": snappedf(mx, 0.001)}


func _measure_frames(lab, label: String, n: int) -> Dictionary:
	lab.record_frame_times = false
	await process_frame
	await RenderingServer.frame_post_draw
	var wall := []
	var cpu := []
	var prev: int = Time.get_ticks_usec()
	for i in n:
		await process_frame
		await RenderingServer.frame_post_draw
		var now: int = Time.get_ticks_usec()
		wall.append(float(now - prev) * 0.001)
		prev = now
		cpu.append(float(lab.last_real_frame_cpu_ms))
	var w := _stats(wall)
	var c := _stats(cpu)
	print("PROFILE [", label, "]: wall mean=", w["mean"], " ms, p95=", w["p95"], " ms, max=", w["max"], " ms (FPS~", snappedf(1000.0 / maxf(0.01, float(w["mean"])), 0.0), ") | lab _process CPU mean=", c["mean"], " max=", c["max"], " | model last_ms=", snappedf(float(lab.model.last_tick_ms), 0.001), " | active_local=", lab.model.count_active_shore())
	return {"wall": w, "cpu": c, "active": lab.model.count_active_shore(), "model_last_ms": lab.model.last_tick_ms}


func _run() -> void:
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0

	var packed: PackedScene = load("res://scenes/research/water/big_lake_lab.tscn")
	var lab = packed.instantiate()
	root.add_child(lab)
	for _w in 40:
		await process_frame
		if lab.get("model") != null and lab.get("hud_label") != null:
			break
	var m = lab.model

	print("Viewport MSAA_3D: ", root.msaa_3d, " screen_space_aa=", root.screen_space_aa, " scaling_3d_mode=", root.scaling_3d_mode)
	print("Window size: ", root.size, " viewport visible rect: ", root.get_visible_rect())

	var report := {}
	report["msaa_3d"] = root.msaa_3d
	report["screen_space_aa"] = root.screen_space_aa

	# Baseline idle:
	lab.manual_drive = false
	lab.paused = false
	lab.set_camera_preset("overview")
	# Warmup 30 frames to boost GPU clocks from idle 225 MHz!
	report["warmup"] = await _measure_frames(lab, "warmup_30_frames_gpu_clock_ramp", 30)
	report["baseline_idle_overview"] = await _measure_frames(lab, "baseline_idle_overview", 60)

	# Close beach view where water fills whole screen:
	lab.set_camera_preset("shore")
	report["baseline_shore_fullscreen_water"] = await _measure_frames(lab, "shore_fullscreen_water_idle", 60)

	# Now activate 32 ripples fully on screen (worst-case shader ring loop):
	for i in 32:
		m.ripples.append(Vector4(-150.0 + float(i % 8) * 40.0, 120.0 + float(i / 8) * 30.0, float(m.sim_time_s) - float(i % 6) * 0.5, 0.45))
	while m.ripples.size() > 32:
		m.ripples.pop_front()
	report["shader_32_active_ripples"] = await _measure_frames(lab, "shader_32_active_ripples_fullscreen", 60)

	# Simulate user rapid clicking: 25 pours on shore + 15 water drops in air + bucket drains:
	lab.set_camera_preset("overview")
	# Бьём строго по настоящим береговым точкам пляжа (из shore_indices модели), а не в глубину озера:
	for k in 25:
		var ci: int = int(m.shore_indices[(k * 311) % maxi(1, m.shore_indices.size())])
		var sx: float = m.origin_x + (float(ci % 512) + 0.5) * 2.0
		var sz: float = m.origin_z + (float(ci / 512) + 0.5) * 2.0
		lab.pour_or_drain_at(Vector3(sx, 10.0, sz), 200.0, 18.0)
	for k in 15:
		lab.throw_water_drop_at(-150.0 + float(k) * 20.0, -40.0 + float(k % 5) * 30.0, 200.0)
	report["after_25_shore_pours_and_15_drops_t0"] = await _measure_frames(lab, "user_burst_first_60_frames", 60)
	lab.set_camera_preset("shore")
	report["user_burst_shore_close_60_frames"] = await _measure_frames(lab, "user_burst_shore_close_60_frames", 60)
	print("Active local after burst: ", m.count_active_shore(), " stones=", lab.stones.size(), " spray=", lab.spray_drops.size())

	# Isolate model.step cost on current active cells vs marker rebuild cost vs texture upload:
	var n_active: int = m.count_active_shore()
	var t_step0 := Time.get_ticks_usec()
	for i in 20:
		m.step()
	var step_avg_ms := float(Time.get_ticks_usec() - t_step0) * 0.001 / 20.0

	var t_mark0 := Time.get_ticks_usec()
	for i in 20:
		lab._rebuild_active_markers()
	var mark_avg_ms := float(Time.get_ticks_usec() - t_mark0) * 0.001 / 20.0

	var t_hud0 := Time.get_ticks_usec()
	for i in 20:
		lab._update_hud()
	var hud_avg_ms := float(Time.get_ticks_usec() - t_hud0) * 0.001 / 20.0

	var t_tex0 := Time.get_ticks_usec()
	for i in 20:
		lab.dev_img.set_data(512, 512, false, Image.FORMAT_RF, m.dev_values.to_byte_array())
		lab.dev_tex.update(lab.dev_img)
	var tex_avg_ms := float(Time.get_ticks_usec() - t_tex0) * 0.001 / 20.0

	print("BREAKDOWN on active=", n_active, ": model.step avg=", snappedf(step_avg_ms, 0.001), " ms | _rebuild_active_markers avg=", snappedf(mark_avg_ms, 0.001), " ms | _update_hud avg=", snappedf(hud_avg_ms, 0.001), " ms | dev_tex pack+update avg=", snappedf(tex_avg_ms, 0.001), " ms")
	report["micro_breakdown_active"] = {
		"active_local": n_active,
		"model_step_ms": snappedf(step_avg_ms, 0.001),
		"markers_ms": snappedf(mark_avg_ms, 0.001),
		"hud_ms": snappedf(hud_avg_ms, 0.001),
		"dev_tex_update_ms": snappedf(tex_avg_ms, 0.001),
	}

	# Raycast hover cost check (simulated 200 calls):
	var t_ray0 := Time.get_ticks_usec()
	for i in 200:
		lab._ray_to_lake(Vector2(200 + (i % 50), 200 + (i % 40)))
	var ray_us_avg := float(Time.get_ticks_usec() - t_ray0) * 0.001 / 200.0
	print("Hover raycast _ray_to_lake avg ms: ", snappedf(ray_us_avg, 0.001))
	report["hover_raycast_ms"] = snappedf(ray_us_avg, 0.001)

	# Test rendering with water hidden vs water visible to isolate GPU cost of water surface mesh/shader:
	lab.set_camera_preset("shore")
	lab.water_mi.visible = false
	report["water_hidden_shore_60f"] = await _measure_frames(lab, "water_hidden_shore_60f", 60)
	lab.water_mi.visible = true
	lab.terrain_mi.visible = false
	report["terrain_hidden_shore_60f"] = await _measure_frames(lab, "terrain_hidden_shore_60f", 60)
	lab.terrain_mi.visible = true

	# Check mesh density 1024 (2.1M tris) cost:
	lab.trigger_action("mesh_density_cycle")
	lab.trigger_action("mesh_density_cycle")
	report["mesh_density_now_tris"] = lab._current_tris_count()
	lab.set_camera_preset("overview")
	report["mesh_1024_overview_60f"] = await _measure_frames(lab, "mesh_1024_overview_60f", 60)
	lab.set_camera_preset("shore")
	report["mesh_1024_shore_60f"] = await _measure_frames(lab, "mesh_1024_shore_60f", 60)

	var dir := "C:/distributed-world-simulator/artifacts/water-r1-stage0/reports"
	var f := FileAccess.open(dir + "/big_lake_lag_profile.json", FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(report, "\t", true))
		f.close()
	print("LAG_PROFILE_DONE")
	quit(0)
