extends SceneTree
const F = preload("res://scripts/research/fabric_bridge/structures.gd")
const Truss = preload("res://scripts/research/fabric_bridge/truss.gd")
const Owner = preload("res://scripts/research/fabric_bridge/lab_owner.gd")


func _initialize() -> void:
	quit(1)
	var observations := []
	for shape in [[4, 1.75, false], [6, 2.25, true], [8, 2.0, true], [16, 2.5, true]]:
		var data := F.bridge(shape[0], shape[1], shape[2], 5000.0)
		var t0 := Time.get_ticks_usec()
		var compiled := Truss.compile(data.snapshot, data.batch, 9.81)
		if not compiled.success:
			printerr(compiled)
			return
		var model = compiled.details.truss
		var t1 := Time.get_ticks_usec()
		var baked: Dictionary = model.bake(data.deck)
		if not baked.success:
			return
		var t2 := Time.get_ticks_usec()
		var full_times := []
		var compact_times := []
		var max_n := 0.0
		var max_m := 0.0
		var length: float = 2.0 * shape[0]
		for i in 41:
			var at := length * i / 40.0
			var load_map := F.vertical_load(data.deck, at, 80.0, 9.81)
			var start := Time.get_ticks_usec()
			var full: Dictionary = model.evaluate(data.snapshot.checksum, load_map, false)
			var mid := Time.get_ticks_usec()
			var reduced: Dictionary = model.evaluate(data.snapshot.checksum, load_map)
			var end := Time.get_ticks_usec()
			if not full.success or not reduced.success or reduced.details.mode != "BAKE":
				printerr("bad mode ", reduced.get("error_code"))
				return
			full_times.append(mid - start)
			compact_times.append(end - mid)
			var r: Dictionary = full.details.reactions
			var dead: float = 9.0 * data.deck.size() * 9.81
			var right := dead / 2 + 40 * 9.81 * at / length
			if absf(r[data.deck.back()].y - right) > 1e-5 or absf(r[data.deck.front()].y - (dead + 40 * 9.81 - right)) > 1e-5:
				return
			for key in full.details.axial:
				max_n = maxf(max_n, absf(full.details.axial[key] - reduced.details.axial[key]))
			for id in full.details.u:
				max_m = maxf(max_m, full.details.u[id].distance_to(reduced.details.u[id]))
		if max_n > 1e-5 or max_m > 1e-10:
			return
		var lateral: Dictionary = model.evaluate(model.source, {data.deck[1]: Vector2(5, 0)})
		if not lateral.success or lateral.details.mode != "FULL":
			return
		full_times.sort()
		compact_times.sort()
		var row := {"panels": shape[0], "dof": model.free.size(), "basis": model.basis.size(),
			"parts": data.snapshot.parts.size(), "bonds": data.snapshot.bonds.size(),
			"compile_us": t1 - t0, "bake_us": t2 - t1,
			"full_us_41": full_times, "bake_us_41": compact_times,
			"max_axial_error_n": max_n, "max_u_error_m": max_m}
		observations.append(row)
		print("panels=", shape[0], " full/compact median us=", full_times[20], "/", compact_times[20], " max_n=", max_n)
	var default_data := F.bridge()
	var guarded = Truss.compile(default_data.snapshot, default_data.batch, 9.81).details.truss
	if not guarded.bake(default_data.deck).success:
		return
	for kg in [320, 400]:
		var load_map := F.vertical_load(default_data.deck, 8.0, kg, 9.81)
		var compact: Dictionary = guarded.evaluate(guarded.source, load_map)
		var full: Dictionary = guarded.evaluate(guarded.source, load_map, false)
		if compact.details.mode != "FULL" or compact.details.proposal != full.details.proposal:
			return
	# The bounded dense backend must refuse an oversized monolithic solve.
	for count in [49, 499, 4999]:
		var too_big := F.bridge(count)
		var rejected := Truss.compile(too_big.snapshot, too_big.batch, 9.81)
		if rejected.success or rejected.error_code not in ["TRUSS_INPUT_LIMIT", "TRUSS_DOF_LIMIT"]:
			return
		print("parts=", too_big.snapshot.parts.size(), " refused=", rejected.error_code)
	var file := FileAccess.open("res://artifacts/bridge/timing.json", FileAccess.WRITE)
	file.store_string(JSON.stringify(observations, "  ", true, true) + "\n")
	file.close()
	print("TRUSS_REDUCTION_PASS")
	quit(0)
