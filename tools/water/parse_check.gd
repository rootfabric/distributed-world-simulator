extends SceneTree
## Loads every Stage 0 script to catch parse/type errors quickly with a hard exit code.
## Watchdog timer guarantees exit even if a script error occurs during initialization.


func _initialize() -> void:
	create_timer(60.0).timeout.connect(func() -> void:
		print("PARSE_CHECK_WATCHDOG_TIMEOUT")
		quit(2)
	)
	call_deferred("_run")


func _run() -> void:
	var paths := [
		"res://scripts/research/water/water_sdf_field.gd",
		"res://scripts/research/water/water_interval_grid.gd",
		"res://scripts/research/water/water_hydraulics.gd",
		"res://scripts/research/water/water_ca_reference.gd",
		"res://scripts/research/water/water_floaters.gd",
		"res://scripts/research/water/water_surface_mesh.gd",
		"res://scripts/research/water/water_stage0_scenarios.gd",
		"res://scenes/research/water/water_stage0_lab.gd",
		"res://tests/research/water/test_water_stage0.gd",
		"res://tools/water/capture_water_stage0.gd",
	]
	var failures := 0
	var checked := 0
	for p in paths:
		var path_s: String = str(p)
		if not ResourceLoader.exists(path_s):
			print("MISSING: ", path_s)
			failures += 1
			continue
		var s = load(path_s)
		checked += 1
		if s == null or not (s is GDScript) or not s.can_instantiate():
			print("LOAD_FAIL: ", path_s)
			failures += 1
		else:
			print("OK: ", path_s)
	print("PARSE_CHECK: checked=", checked, " failures=", failures)
	if failures == 0:
		print("PARSE_CHECK: PASS")
		quit(0)
	else:
		quit(1)
