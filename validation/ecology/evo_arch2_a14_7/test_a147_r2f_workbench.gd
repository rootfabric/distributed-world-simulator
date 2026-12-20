extends SceneTree
## Exercise the actual polygon button, Controller, worker and UI publication.
const Lab = preload("res://scenes/labs/ecology/eco_arch2_polygon_lab.tscn")
var checks := 0
var failed := 0

func _initialize() -> void:
	call_deferred("_run")

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failed += 1
		push_error("R2F_GUI " + label)

func _run() -> void:
	var lab := Lab.instantiate()
	root.add_child(lab)
	var bench = lab.workbench
	var c = lab.controller
	var toggle: CheckBox = bench.get_node("WorkbenchUI/PlacementControls/R2F")
	check(toggle.visible and not toggle.button_pressed and not bench.staged_live_enabled, "default")
	var period: SpinBox = bench.get_node("WorkbenchUI/PlacementControls/TickPeriod")
	period.value = 10.0
	check(bench.ticks_per_second == 0.1 and not bench.staged_live_enabled, "LAB period independent of opt-in")
	period.value = 0.5
	check(bench.ticks_per_second == 2.0, "restore default rate")
	var initial: Dictionary = c.serialize_state()
	check(initial.success and bench.command_step(), "reference tick")
	var reference: Dictionary = c.serialize_state()
	check(c.load_state(initial.state_text, initial.manifest_hash, initial.state_checksum).success, "restore")
	check(bench.configure_staged_live(true, 30000, 1, 1, 64, 8388608, true, 4096, true, true)
		and not bench.staged_r2e2_owned_fast and bench.staged_r2f_worksets_per_resume == 1
		and bench.staged_r2f_parallel_workers == 1, "legacy call")
	for pair in [[0,4], [65,4], [16,0], [16,9]]:
		check(not bench.configure_staged_live(true, 30000, 1, 1, 64, 8388608,
			true, 4096, true, true, true, true, pair[0], pair[1]), "bounds")
	for flags in [[false,true,true,true,true], [true,false,true,true,true],
			[true,true,false,true,true], [true,true,true,false,true], [true,true,true,true,false]]:
		check(not bench.configure_staged_live(flags[0], 30000, 1, 1, 64, 8388608,
			flags[1], 4096, flags[2], false, flags[3], flags[4], 16, 4), "policy")
	c._manifest.mode = "WORLD_COMPAT"
	toggle.button_pressed = true
	check(not toggle.button_pressed and not toggle.visible and not bench.staged_r2e2_owned_fast
		and c.get_staged_telemetry().off_main.jobs_started == 0, "no WORLD dispatch")
	c._manifest.mode = "LAB"
	bench.configure_staged_live(false)
	toggle.button_pressed = true
	check(bench.staged_r2e3_original_a4 and bench.staged_r323_presentation_enabled, "UI opt-in")
	bench.command_run_to_tick(1)
	bench._process(1.0)
	check(c.has_pending_staged_tick() and c.tick() == 0, "pending")
	check(not bench.configure_staged_live(true, 30000, 1, 1, 64, 8388608,
		true, 4096, true, true, true, true, 16, 9) and c.has_pending_staged_tick(), "reject atomically")
	toggle.button_pressed = false
	bench.command_pause()
	var deadline := Time.get_ticks_msec() + 60000
	while c.get_staged_telemetry().off_main.tasks_joined < 1 and Time.get_ticks_msec() < deadline:
		await process_frame
	check(c.tick() == 0 and c.serialize_state().state_text == initial.state_text, "no partial adoption")
	check(c.load_state(initial.state_text, initial.manifest_hash, initial.state_checksum).success, "restore after cancel")
	toggle.button_pressed = true
	bench.command_run_to_tick(1)
	while (bench.running or bench.get_r323_ui_telemetry().pending) and Time.get_ticks_msec() < deadline:
		await process_frame
	var w: Dictionary = c.get_staged_telemetry().off_main
	check(w.jobs_started == 2 and w.jobs_committed == 1 and w.tasks_joined == 2 and w.jobs_failed == 0, "join")
	check(w.last_worker_r2e2_owned_fast and w.last_worker_r2e3_original_a4
		and w.last_worker_worksets_per_resume == 16 and w.last_r2c_parallel_workset_workers == 4
		and w.last_worker_phase_profile.get("r2e3_original_global_a4_barriers", 0) == 1, "E2 E3 16/4")
	check(bench.get_r323_ui_telemetry().completed == 1 and c.tick() == 1
		and c.serialize_state().state_text == reference.state_text, "A8 byte exact")
	var expected = Lab.instantiate()
	root.add_child(expected)
	check(expected.workbench.command_step_n(2), "legacy reference pair")
	var pair_checkpoint: Dictionary = expected.controller.serialize_state()
	expected.queue_free()
	# Switch policies while the previous generation is still in flight.
	bench.command_run_to_tick(2)
	bench._process(1.0)
	check(c.has_pending_staged_tick(), "switch source pending")
	check(bench.configure_staged_live(true, 30000, 1, 1, 64, 8388608, true, 4096, true, true), "switch to 1/1")
	bench._process(0.0)
	check(bench.running, "reconfiguration must not stop RUN")
	while (bench.running or bench.get_r323_ui_telemetry().pending) and Time.get_ticks_msec() < deadline:
		await process_frame
	check(c.tick() == 2 and c.serialize_state().state_text == pair_checkpoint.state_text
		and c.get_staged_telemetry().off_main.last_worker_worksets_per_resume == 1,
		"resume 1/1 after cancelled 16/4")
	# Rebinding must not cancel an incoming controller's own pending work.
	var other = Lab.instantiate()
	root.add_child(other)
	var incoming = other.controller
	toggle.button_pressed = true
	bench.command_run()
	bench._process(1.0)
	incoming.run_staged_frame(30000, 1, 1, 64, 8388608, true, 4096, true, true, true, true, 16, 4)
	check(c.has_pending_staged_tick() and incoming.has_pending_staged_tick(), "both tasks pending")
	bench.bind_controller(incoming)
	check(not toggle.button_pressed and incoming.has_pending_staged_tick(), "incoming task preserved")
	incoming.cancel_staged_tick()
	# A telemetry read itself reaps tasks. Check the pool id directly here.
	while (c._staged_session._off_main._task_id >= 0 or incoming._staged_session._off_main._task_id >= 0) \
			and Time.get_ticks_msec() < deadline:
		await process_frame
	check(c._staged_session._off_main._task_id == -1 and incoming._staged_session._off_main._task_id == -1,
		"workbench drained detached task")
	other.queue_free()
	lab.queue_free()
	await process_frame
	print("R2F_GUI checks=%d failed=%d" % [checks, failed])
	if failed == 0:
		print("R2F_GUI PASS")
	quit(0 if failed == 0 else 1)
