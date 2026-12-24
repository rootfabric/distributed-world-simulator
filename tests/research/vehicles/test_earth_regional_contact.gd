extends SceneTree

const Fleet = preload("res://scripts/research/vehicles/earth_fleet.gd")
const Regions = preload("res://scripts/world/earth/earth_regions.gd")


class Endpoint extends Node:
	var earth_regions := Regions.new()
	var _kart_server := Fleet.new()


var failures := 0


func check(condition: bool, label: String) -> void:
	if not condition:
		push_error(label)
		failures += 1


func pair(role: String) -> Endpoint:
	var host := Endpoint.new()
	root.add_child(host)
	var regions := host.earth_regions
	regions.role = role
	regions.host = host
	regions.ready = true
	regions.last_receive = Time.get_ticks_msec()
	var fleet := host._kart_server
	host.add_child(fleet)
	fleet.start(host)
	for car in fleet.cars:
		var first := car == fleet.cars[0]
		car.driver = "a" if first else "b"
		car.rig.state.x = 0.0 if first else 2.61
		car.rig.state.h = 0.0 if first else PI
		car.rig.state.s = 14.0
		car.rig.show_state(car.rig.state)
	regions.car_owners[fleet.cars[1].rig.vehicle] = "A"
	return host


func _initialize() -> void:
	call_deferred("run")


func run() -> void:
	var b := pair("B")
	var a := pair("A")
	var sender := b.earth_regions
	var receiver := a.earth_regions
	var local := b._kart_server.cars[0]
	var proxy := b._kart_server.cars[1]
	var remote := a._kart_server.cars[1]
	check(not receiver.solve_pair(a._kart_server), "second arbiter")
	sender.last_receive = -10000
	check(not sender.solve_pair(b._kart_server), "stale proxy contact")
	sender.last_receive = Time.get_ticks_msec()
	check(sender.solve_pair(b._kart_server), "cross-region hit missing")
	check(local.rig.state.s < 0 and not local.rig.impacts.is_empty(), "local response")
	check(proxy.rig.state.s == 14 and proxy.rig.impacts.is_empty(), "proxy simulated damage")
	check(not sender.solve_pair(b._kart_server), "duplicate contact before credit")
	check(sender.wire._queue.size() == 1, "unbounded contact queue")
	var packet: Dictionary = bytes_to_var(sender.wire._queue[0].slice(4))
	receiver._dispatch(packet)
	check(is_equal_approx(remote.rig.state.s,local.rig.state.s), "remote impulse mismatch")
	check(remote.rig.impacts.size() == local.rig.impacts.size(), "remote fracture mismatch")
	var after: Dictionary = remote.rig.state.duplicate()
	receiver._dispatch(packet)
	check(remote.rig.state == after, "duplicate impulse applied")
	packet.serial += 1
	packet.lease += 1
	receiver._dispatch(packet)
	check(remote.rig.state == after, "wrong-generation impulse applied")
	sender._accept_car(receiver._car_data(remote,false),false)
	check(proxy.rig.impacts.size() == remote.rig.impacts.size(), "damage projection missing")
	a.free()
	b.free()
	print("EARTH_REGIONAL_CONTACT failures=", failures)
	quit(int(failures > 0))
