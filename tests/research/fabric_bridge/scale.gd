extends SceneTree
const F = preload("res://scripts/research/fabric_bridge/structures.gd")
const Truss = preload("res://scripts/research/fabric_bridge/truss.gd")


func _initialize() -> void:
	quit(1)
	var results := []
	for count in [8, 16, 49, 499, 4999]:
		var data := F.bridge(count, 2.0, true, 5000.0, 8)
		var start := Time.get_ticks_usec()
		var compiled := Truss.compile(data.snapshot, data.batch, 9.81, true)
		var elapsed := Time.get_ticks_usec() - start
		if not compiled.success:
			printerr(compiled)
			return
		var model = compiled.details.truss
		var reference
		if count <= 16:
			reference = Truss.compile(data.snapshot, data.batch, 9.81).details.truss
		var times := []
		for fraction in [0.0, 0.023, 0.33, 0.5, 0.99, 1.0]:
			var x: float = 2.0 * count * fraction
			var load_map := F.vertical_load(data.deck, x, 80, 9.81)
			start = Time.get_ticks_usec()
			var result: Dictionary = model.evaluate(data.snapshot.checksum, load_map)
			times.append(Time.get_ticks_usec() - start)
			if not result.success:
				printerr(result)
				return
			var d: Dictionary = result.details
			if reference != null:
				var full: Dictionary = reference.evaluate(data.snapshot.checksum, load_map)
				for id in d.axial:
					if absf(d.axial[id] - full.details.axial[id]) > 1.0e-5:
						return
				for id in d.u:
					if d.u[id].distance_to(full.details.u[id]) > 1.0e-10:
						return
			var total := Vector2.ZERO
			var moment := 0.0
			for id in model.nodes:
				var node: Dictionary = model.nodes[id]
				var net: Vector2 = d.reactions[id] + load_map.get(id, Vector2.ZERO) + Vector2(0, -1) * node.kg * 9.81
				total += net
				moment += node.p.cross(net)
			if total.length() > 1e-4 or absf(moment) > 1e-4 * count:
				printerr("balance ", total, " ", moment)
				return
		var row := {"parts": data.snapshot.parts.size(), "bonds": data.snapshot.bonds.size(),
			"free": model.free.size(), "compile_us": elapsed, "full_us": times}
		print(row)
		results.append(row)
	var file := FileAccess.open("res://artifacts/bridge/scale.json", FileAccess.WRITE)
	file.store_string(JSON.stringify(results, "  ", true) + "\n")
	file.close()
	print("TRUSS_SCALE_PASS")
	quit(0)
