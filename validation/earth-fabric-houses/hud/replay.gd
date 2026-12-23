extends SceneTree
const Motion = preload("res://scripts/world/earth/earth_local_motion.gd")


func _initialize() -> void:
	var input := FileAccess.open("res://validation/earth-fabric-houses/hud/movement.csv",FileAccess.READ)
	input.get_csv_line()
	var motion := Motion.new()
	var leg := -1
	var frame := 0
	var prev := Vector2.ZERO
	var raw := []
	var shown := []
	while not input.eof_reached():
		var cols := input.get_csv_line()
		if cols.size()<6:
			break
		var next := int(cols[0])
		if next!=leg:
			motion = Motion.new()
		var speed := 2.1 if next%2==0 else -2.1
		var x := float(cols[2])*0.001
		var state := {"position":{"x":x,"z":0.0},"velocity":{"x":speed,"z":0.0}}
		var time_s := float(cols[1])*0.000001
		var y: float = motion.present(state,{},frame,time_s).position.x
		if leg==next and leg>=2:
			raw.append(absf(x-prev.x-speed*time_s)*1000)
			shown.append(absf(y-prev.y-speed*time_s)*1000)
		prev = Vector2(x,y)
		leg = next
		frame += 1
	raw.sort()
	shown.sort()
	var index := floori(0.95*(raw.size()-1))
	if raw.size()!=456:
		quit(1)
		return
	print("p95, mm ",raw[index]," -> ",shown[index])
	quit(int(shown[index]>=raw[index]))
