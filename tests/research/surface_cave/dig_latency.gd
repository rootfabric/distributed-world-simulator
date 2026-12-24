extends "res://tests/research/surface_cave/boundary.gd"
## A repeatable excavation across the z=0 seam and on either side of it.
## Wall-clock samples are diagnostics, not portable CI thresholds.
var slot := "user://dig_trial_%s_%s.bin" % [OS.get_process_id(), Time.get_ticks_usec()]


func median(sorted: PackedFloat64Array) -> float:
	return (sorted[(sorted.size() - 1) / 2] + sorted[sorted.size() / 2]) * 0.5


func _run() -> void:
	lab.storage_path = slot
	root.add_child(lab)
	lab.set_physics_process(false)
	await physics_frame
	lab.player.position = Vector3(0, -0.7, 0)
	var fallen := 0
	var peaks := PackedFloat64Array()
	var elapsed := PackedFloat64Array()
	for pitch in [0.0, -0.22, 0.25]:
		for yaw in [0.0, 0.19, -0.19, 0.3, -0.3]:
			lab.eye.rotation.x = pitch
			lab.player.rotation.y = -PI / 2 + yaw
			var start := Time.get_ticks_usec()
			var result := lab.use_tool(false, true)
			var peak := Time.get_ticks_usec() - start
			while result.is_empty() and Time.get_ticks_usec() - start < 10000000:
				await physics_frame
				var resume := Time.get_ticks_usec()
				result = lab.terrain.finish_tool(lab.player.position)
				peak = maxi(peak, Time.get_ticks_usec() - resume)
			if result.is_empty():
				failed = true
				break
			if result.has("changed"):
				fallen += result.support.failed.size()
				peaks.append(peak / 1000.0)
				elapsed.append((Time.get_ticks_usec() - start) / 1000.0)
				print("cut=", peaks.size(), " blocks=", result.tiles.size(),
					" peak_ms=", peaks[-1], " elapsed_ms=", elapsed[-1])
			await physics_frame
			await physics_frame
	peaks.sort()
	elapsed.sort()
	# The tenth cut now dislodges one site which used to be mined by
	# the following pass. The fallen unit must remain in the terrain.
	var stock := lab.terrain.field.stock
	print("fractured=", fallen, " remaining=", lab.terrain.field.placed.size(), " credited=", stock)
	if peaks.size() != 14 or stock + fallen != 1260 or fallen != 1 or lab.terrain.save_error \
			or lab.terrain.field.placed.size() != fallen or balance() != 0:
		failed = true
	else:
		print("cuts=", peaks.size(), " stock=", lab.terrain.field.stock,
			" peak_median_ms=", median(peaks), " peak_max_ms=", peaks[-1],
			" elapsed_median_ms=", median(elapsed), " elapsed_max_ms=", elapsed[-1])
		audit("after digging")
		await check_transaction()
	DirAccess.remove_absolute(slot)
	if not failed:
		print("CAVE_DIG_PASS")
	quit(1 if failed else 0)


func finish_at(feet: Vector3) -> Dictionary:
	var deadline := Time.get_ticks_msec() + 10000
	while lab.terrain.tool and Time.get_ticks_msec() < deadline:
		await physics_frame
		var result := lab.terrain.finish_tool(feet)
		if not result.is_empty():
			return result
	check(false, "tool timed out")
	return {}


func check_transaction() -> void:
	# Promote both sides of a height-patch seam. No partial scene or save
	# changes are visible between the click and the physics commit.
	var terrain := lab.terrain
	var p := Vector3(24, 0, -4)
	var level := ground(p)
	var feet: Vector3 = ground(p + Vector3.RIGHT * 2.6).position
	var revision := terrain.field.revision
	var stock := terrain.field.stock
	var old_count := terrain.proxies.size()
	check(terrain.start_tool(level, feet, true, true).is_empty(), "queued deposit")
	check(terrain.start_tool(level, feet, true, true).has("error"), "single active operation")
	terrain.follow(Vector3(18, 0, 10), true)
	check(terrain.window == Vector2i.ZERO, "window waits for active edit")
	var unsafe := await finish_at(level.position)
	check(unsafe.has("error") and terrain.field.revision == revision and terrain.field.stock == stock,
		"walked into pending deposit")
	check(terrain.proxies.size() == old_count and ground(p).position == level.position, "no partial collision")
	check(Lab.Field.Store.read(slot, terrain.field.noise.seed).revision == revision, "rejected deposit not saved")
	terrain.start_tool(level, feet, true, true)
	terrain.cancel_tool()
	check(not FileAccess.file_exists(slot + ".tmp") and terrain.field.revision == revision, "cancel cleanup")
	terrain.start_tool(level, feet, true, true)
	var accepted := await finish_at(feet)
	await physics_frame
	await physics_frame
	check(accepted.has("changed") and terrain.proxies.size() == old_count - 2, "publish adjacent pieces")
	check(ground(p).position.y > level.position.y and balance() == 0, "collision and balance")
	check(Lab.Field.Store.read(slot, terrain.field.noise.seed).revision == revision + 1, "accepted deposit saved")
	print("deposit revision=", terrain.field.revision, " stock=", terrain.field.stock)
