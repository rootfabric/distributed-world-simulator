extends SceneTree
## Identical fresh loadouts, excluding construction, contacts and rendering.
const Rig = preload("res://scripts/research/fabric_planet/crash_rig.gd")
const BATCH := 64
const SIZES := [8,64,2048]


func _initialize() -> void:
	var samples := [[],[],[]]
	var reference := {}
	for repeat in 16:
		for j in 3:
			var index := (repeat+j)%3
			var group := []
			for i in BATCH:
				var payload := Rig.Payload.new(1,0,SIZES[index])
				payload.install(Rig.Stock.new(1))
				group.append(payload)
			var start := Time.get_ticks_usec()
			for p in group:
				p.impact(Vector3(0,0.40,0.95),Vector3.FORWARD,62.0,4.6)
			var elapsed := Time.get_ticks_usec()-start
			if repeat>0:
				samples[index].append(float(elapsed)/BATCH)
			for p in group:
				var state: Dictionary = p.report()
				state.erase("elements")
				if not reference:
					reference = state
				if state!=reference or p.visits!=4 or p.strikes==0:
					print("FAIL internal response")
					quit(1)
					return
	for i in 3:
		samples[i].sort()
		print("cells ",SIZES[i]," median_us ",samples[i][7]," samples ",samples[i])
	print("PAYLOAD_COST ",BATCH*15*3," measured calls, stops ",reference.stops)
	quit(0)
