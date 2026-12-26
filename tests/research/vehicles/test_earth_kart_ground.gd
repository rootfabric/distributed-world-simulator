extends SceneTree

const Car = preload("res://scripts/research/vehicles/earth_kart.gd")
var failures := 0


func check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		push_error(label)


func _initialize() -> void:
	run.call_deferred()


func excavate(soil, at: Vector3) -> void:
	# Same one metre cut and depth as a vertical shovel strike.
	var stamp: Vector3 = soil.map.point(at.x,.42,at.z)
	soil.field.add_cut((stamp*1000).round(),{})
	soil.revision += 1


func run() -> void:
	var rig := Car.new()
	root.add_child(rig)
	var soil := Car.RegionalTerrain.new()
	Car.Movement.earth_floor = soil
	rig.state.merge({"x":-6.0,"z":26.0,"h":-PI*.5},true)
	var start := rig.state.duplicate()
	var at := Car.pose(start)
	var hubs := []
	for wheel in rig.model.wheels_live:
		var hub: Vector3 = rig.model.parts[wheel].at
		if hub.x>0:
			hubs.push_front(at*hub)
		else:
			hubs.append(at*hub)
	excavate(soil,hubs[0])
	for i in 24:
		rig.step(4)
	check(absf(rig.state.lift)<.005,"three wheels support chassis")
	excavate(soil,hubs[1])
	rig.step(4)
	check(rig.state.lift<0 and rig.state.lift>-.01,"gravity starts descent")
	for i in 40:
		rig.step(4)
	print("front axle ",rig.state)
	check(rig.state.pitch<-.25 and absf(rig.state.lift+.29)<.01,"nose follows excavated axle")
	check(absf((Car.pose(rig.state)*Vector3(-.87,0,0)).y)<.03,"rear stays on lip")
	for i in [2,3]:
		excavate(soil,hubs[i])
	for i in 40:
		rig.step(4)
	check(absf(rig.state.lift+.58)<.01 and absf(rig.state.pitch)<.01,"parked chassis follows all cuts")
	var lost = rig.model.wheels_live.pop_back()
	rig.settle_ground(rig.state)
	check(absf(rig.state.lift+.58)<.01 and absf(rig.state.pitch)<.01,"missing wheel gives no phantom support")
	rig.model.wheels_live.append(lost)
	var decoded := Car.decode_motion(Car.encode_motion(rig.state))
	check(Car.pose(decoded).is_equal_approx(Car.pose(rig.state)),"remote chassis height")
	rig.state = start.duplicate()
	rig.state.z -= 3.0
	var lowest := 0.0
	for i in 90:
		rig.step(5)
		lowest = minf(lowest,rig.state.lift)
	check(lowest<-.15,"moving wheels follow a dug trench")
	soil.field.cuts.clear()
	soil.revision += 1
	rig.settle_ground(rig.state)
	check(rig.state.lift==0.0,"restored surface")
	Car.Movement.earth_floor = null
	rig.free()
	print("EARTH_KART_GROUND failures=",failures)
	quit(int(failures>0))
