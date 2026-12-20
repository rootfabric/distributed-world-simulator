extends SceneTree
const F = preload("res://scripts/research/fabric_bridge/structures.gd")
const Truss = preload("res://scripts/research/fabric_bridge/truss.gd")


func _initialize() -> void:
	quit(1)
	var f = F.new()
	var fixed := f.joint("fixed", 0, 0, "PIN")
	var free := f.joint("mobile", 1, 0, "ROLLER")
	f.link("steel", fixed, free)
	var data := f.build()
	var truss = Truss.compile(data.snapshot, data.batch, 0).details.truss
	var initial := {"u": [0.0001], "v": [0.0], "source": truss.source}
	var previous := 1.0
	# Quarter period, k = 20 MN/m, m = 1 kg. Measure phase error separately
	# from energy: a large stable step can still miss the entire oscillation.
	var quarter := PI / (2.0 * sqrt(20000000.0))
	for steps in [4, 8, 16, 32]:
		var state := initial
		for step in steps:
			var response: Dictionary = truss.advance(truss.source, state, {}, quarter / steps, 0.0)
			if not response.success:
				return
			state = response.details
			if absf(state.energy - 0.1) > 1e-10:
				return
		var error := absf(state.u[0]) / 0.0001
		print("quarter steps=", steps, " relative error=", error)
		if error >= previous * 0.3:
			return
		previous = error
	if previous > 0.0004:
		return
	var damped := initial
	var energy := 0.1
	for step in 240:
		var response: Dictionary = truss.advance(truss.source, damped, {}, 1.0 / 60.0, 12.0)
		if not response.success:
			return
		damped = response.details
		if damped.energy > energy or absf(energy - damped.energy - damped.loss) > 1e-10:
			return
		energy = damped.energy
	if truss.advance(truss.source, initial, {}, 0, 0).success or truss.advance("old", initial, {}, 0.01, 0).success:
		return
	var bridge := F.bridge(4)
	var model = Truss.compile(bridge.snapshot, bridge.batch, 9.81).details.truss
	var zero := Truss.Linear._zero_vector(model.free.size())
	var motion := {"source": model.source, "u": zero, "v": zero}
	energy = 0.0
	for i in 30:
		var applied := F.vertical_load(bridge.deck, 4.0, 80.0, 9.81)
		var response: Dictionary = model.advance(model.source, motion, applied, 0.00005, 2.0)
		if not response.success:
			return
		motion = response.details
		if absf(motion.energy - energy + motion.loss - motion.work) > 1e-9:
			return
		energy = motion.energy
	print("TRUSS_DYNAMICS_PASS")
	quit(0)
