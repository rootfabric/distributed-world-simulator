extends SceneTree
const F = preload("res://scripts/research/fabric_bridge/structures.gd")
const Truss = preload("res://scripts/research/fabric_bridge/truss.gd")


func _initialize() -> void:
	quit(1)
	for pair in [[1.5, 4.0], [2.0, 7.0], [3.3, 8.2]]:
		var data := F.triangle(pair[0], pair[1])
		var result := Truss.compile(data.snapshot, data.batch, 0.0)
		if not result.success:
			printerr(result)
			return
		var solution: Dictionary = result.details.truss.evaluate(data.snapshot.checksum, {"part/top": Vector2(0, -1000)})
		if not solution.success:
			printerr(solution)
			return
		var d: Dictionary = solution.details
		var length := Vector2(pair[0], pair[1] / 2.0).length()
		var compression: float = -500.0 * length / pair[0]
		var tie: float = 250.0 * pair[1] / pair[0]
		var expected_y: float = -(2 * compression**2 * length + tie**2 * pair[1]) / 20e9
		if absf(d.axial["bond/left"] - compression) > 1e-6 or absf(d.axial["bond/right"] - compression) > 1e-6:
			return
		if absf(d.axial["bond/bottom"] - tie) > 1e-6 or absf(d.u["part/top"].y - expected_y) > 1e-12:
			return
		for id in ["part/left", "part/right"]:
			if d.reactions[id].distance_to(Vector2(0, 500)) > 1e-6:
				return
		print("triangle ", pair, " N=", d.axial, " y=", d.u["part/top"].y)
	var bridge := F.bridge()
	var compiled := Truss.compile(bridge.snapshot, bridge.batch, 9.81)
	if not compiled.success:
		printerr(compiled)
		return
	var truss = compiled.details.truss
	for kg in [0, 80, 160, 240, 320, 400]:
		var load_map := F.vertical_load(bridge.deck, 8.0, kg, 9.81)
		var measured: Dictionary = truss.evaluate(bridge.snapshot.checksum, load_map)
		if not measured.success:
			printerr(measured)
			return
		var d: Dictionary = measured.details
		print("mass ", kg, " peak ", d.utilization, " critical ", d.critical)
	print("TRUSS_STATIC_PASS")
	quit(0)
