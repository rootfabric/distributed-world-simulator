extends SceneTree
const Owner = preload("res://scripts/research/fabric_bridge/lab_owner.gd")
const F = preload("res://scripts/research/fabric_bridge/structures.gd")


func _initialize() -> void:
	quit(1)
	var results := []
	for count in [1, 10]:
		var queue := []
		for i in count:
			var owner = Owner.new()
			if not owner.setup(F.bridge()).success or not owner.truss.bake(owner.data.deck).success:
				return
			queue.append(owner)
		var times := []
		var start := Time.get_ticks_usec()
		# One confirmed break per turn. An unfinished owner goes to the tail.
		while not queue.is_empty():
			var owner = queue.pop_front()
			var t := Time.get_ticks_usec()
			var result: Dictionary = owner.settle([{"x": 8.0, "kg": 400.0}], 1)
			times.append(Time.get_ticks_usec() - t)
			if result.error_code == "LAB_OVERLOAD" and owner.data.snapshot.state_revision == 1:
				queue.append(owner)
			elif not result.success or result.details.supported or owner.data.snapshot.state_revision != 2:
				return
		if times.size() != 2 * count:
			return
		var row := {"owners": count, "elapsed_us": Time.get_ticks_usec()-start, "turns_us": times}
		print(row)
		results.append(row)
	var file := FileAccess.open("res://artifacts/bridge/burst.json", FileAccess.WRITE)
	file.store_string(JSON.stringify(results, "  ", true) + "\n")
	file.close()
	print("TRUSS_BURST_PASS")
	quit(0)
