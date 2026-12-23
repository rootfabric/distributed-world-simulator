extends SceneTree
## Re-evaluate the six stops with the identical input positions and tick timings.
const Motion = preload("res://scripts/world/earth/earth_local_motion.gd")


func _initialize() -> void:
	var input := FileAccess.open("res://validation/earth-motion/traces/cold.csv", FileAccess.READ)
	input.get_csv_line()
	var motion := Motion.new()
	var last_tick := -1
	var previous_phase := -1
	var direction := Vector2.ZERO
	var peak := Vector2.ZERO
	var worst := Vector2.ZERO
	var stops := 0
	while not input.eof_reached():
		var c := input.get_csv_line()
		if c.size() < 20:
			break
		var tick := int(c[17])
		var authority := int(c[18])
		var phase := int(c[3])
		var raw := Vector2(float(c[9]), float(c[10]))
		var velocity := Vector2(float(c[11]), float(c[12]))
		var old := Vector2(float(c[13]), float(c[14]))
		var predicted := Vector2(float(c[7]), float(c[8]))
		var report := {"prediction_tick":tick, "last_authoritative_tick":authority,
			"fixed_delta_seconds":1.0/60, "hard_corrections":int(c[16]),
			"visual_offset_m":predicted.distance_to(raw),
			"prediction_capped":tick == last_tick and tick-authority >= 8}
		var pose := {"position":{"x":raw.x,"z":raw.y},"velocity":{"x":velocity.x,"z":velocity.y}}
		var pos: Dictionary = motion.present(pose,report,int(c[1]),float(c[2])).position
		last_tick = tick
		if not velocity.is_zero_approx():
			direction = velocity.normalized()
		elif phase in [6,8,10,12,73,75]:
			var travel := Vector2(old.dot(direction), Vector2(pos.x,pos.z).dot(direction))
			if phase != previous_phase:
				stops += 1
				peak = travel
				previous_phase = phase
			peak = peak.max(travel)
			worst = worst.max(peak-travel)
	print("Earth stops ", stops, " worst reverse mm before/after ", worst*1000)
	quit(int(stops != 6 or worst.x < 0.05 or worst.y >= worst.x))
