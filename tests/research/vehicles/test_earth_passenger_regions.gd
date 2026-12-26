extends SceneTree
## Real M3 region and car protocol. The two simulated endpoints deliberately
## use different ENet identities for the same logical players.
const Fleet = preload("res://scripts/research/vehicles/earth_fleet.gd")
const Regions = preload("res://scripts/world/earth/earth_regions.gd")

class Players:
	var blocked := ""
	var destination := "region/user1/b"

	func get_player(_actor: String) -> Dictionary:
		return {"position":{"x":80.4,"y":0.0,"z":0.0},"velocity":{"x":5.0,"y":0.0,"z":0.0},
			"orientation_yaw":0.0,"last_input_sequence":123}

	func get_product_seam_state(_actor: String) -> Dictionary:
		return {"region_id":destination,"transfer_state":"ACTIVE"}

	func project_earth_motion(actor: String, _pose: Dictionary, _take: bool) -> bool:
		return actor != blocked


class Graph:
	var busy := ""

	func pinned(actor: String) -> bool:
		return actor == busy

	func save(_force: bool) -> bool:
		return true


class Endpoint extends Node:
	const RealtimeChannelPolicy := {"CONTROL":1}
	var earth_regions := Regions.new()
	var _kart_server := Fleet.new()
	var _server_tick := 7
	var _peer_to_session := {}
	var _peer_input_buffers := {}
	var _service := Players.new()
	var _movement_snapshot_dirty := false
	var notifications := {}

	func _send_on_channel(peer: String, _kind: String, row: Dictionary, _id: int, _policy: String) -> bool:
		notifications[peer] = row
		return true


var failures := 0


func check(ok: bool, label: String) -> void:
	if not ok:
		push_error(label)
		failures += 1


func endpoint(role: String) -> Endpoint:
	var host := Endpoint.new()
	root.add_child(host)
	var link := host.earth_regions
	link.role = role
	link.host = host
	link.graph = Graph.new()
	host.add_child(host._kart_server)
	host._kart_server.start(host)
	for actor in ["driver","passenger"]:
		var peer: String = role + "/" + actor
		host._peer_to_session[peer] = peer + "/session"
		host._peer_input_buffers[peer] = [1]
		link.bindings[actor] = {"peer":peer,"session":host._peer_to_session[peer],"token":actor}
		link.other[actor] = actor
	return host


func packet(link) -> Dictionary:
	return bytes_to_var(link.wire._queue.pop_front().slice(4))


func _initialize() -> void:
	call_deferred("run")


func run() -> void:
	var b := endpoint("B")
	var a := endpoint("A")
	var src := b.earth_regions
	var dst := a.earth_regions
	var car := b._kart_server.cars[0]
	var mirror := a._kart_server.cars[0]
	car.driver = "driver"
	car.session = src.bindings.driver.session
	car.passenger = "passenger"
	car.passenger_session = src.bindings.passenger.session
	car.passenger_peer = src.bindings.passenger.peer
	car.queue = [{"code":1}]
	car.seq = 17
	car.rig.state.x = 80.4
	src.graph.busy = "passenger"
	check(not src._offer("driver") and src.owns_car(car) and src.departing.is_empty(),"pinned passenger")
	src.graph.busy = ""
	check(src._offer("passenger"), "passenger-first visit")
	check(src.departing.size()==2 and not src.owns_car(car) and car.queue.is_empty(),"retire both")
	var offer := packet(src)
	a._service.blocked = "driver"
	dst._dispatch(offer)
	check(not dst.owns_car(mirror) and not dst.owns("passenger") and a.notifications.is_empty(),"partial activation")
	a._service.blocked = ""
	dst._claim(dst.activating.passenger)
	check(a.notifications.size()==2 and a._peer_input_buffers.is_empty(),"two client notifications")
	check(dst.owns_car(mirror) and mirror.seq==17 and mirror.queue.size()==1,"vehicle lease and input queue")
	check(mirror.passenger_peer=="A/passenger" and mirror.passenger_session=="A/passenger/session","new peer")
	check(mirror.session=="A/driver/session" and mirror.passenger=="passenger","seats preserved")
	for i in 2:
		src._dispatch(packet(dst))
	check(not src.owns("driver") and not src.owns("passenger") and src.departing.is_empty(),"two confirmations")
	a._service.destination = "region/user1/a"
	check(dst._offer("driver"),"return trip")
	src._dispatch(packet(dst))
	for i in 2:
		dst._dispatch(packet(src))
	dst._dispatch(offer)
	check(src.owns_car(car) and not dst.owns_car(mirror) and src.owns("passenger") and src.owns("driver"),"old lease replay")
	check(car.passenger_session=="B/passenger/session" and src.generations.passenger==2,"restored passenger")
	check(src._offer("driver"),"disconnect transfer")
	dst.bindings.passenger.token = "replacement"
	dst._dispatch(packet(src))
	for i in 2:
		src._dispatch(packet(dst))
	check(dst.owns_car(mirror) and mirror.driver=="driver" and mirror.passenger=="","replacement cannot inherit seat")
	check(src.owns("passenger") and not dst.owns("passenger") and dst.owns("driver"),"disconnect releases passenger only")
	a.free()
	b.free()
	check_coasting()
	print("EARTH_PASSENGER_REGIONS failures=",failures)
	quit(int(failures > 0))

func check_coasting() -> void:
	var b := endpoint("B")
	var a := endpoint("A")
	var src := b.earth_regions
	var dst := a.earth_regions
	var car := b._kart_server.cars[0]
	var mirror := a._kart_server.cars[0]
	car.rig.state.x = 80.4
	car.rig.state.s = 5.0
	car.passenger = "passenger"
	car.passenger_session = src.bindings.passenger.session
	car.passenger_peer = src.bindings.passenger.peer
	src._transfer_empty_cars()
	check(src.owns_car(car), "coasting passenger must not cross with the empty-car path")
	car.exits.driver = {}
	check(not src._offer("passenger") and src.owns_car(car),"wait for driver dismount")
	car.exits.clear()
	check(src._offer("passenger"), "coasting with passenger")
	dst._dispatch(packet(src))
	src._dispatch(packet(dst))
	check(dst.owns_car(mirror) and mirror.passenger=="passenger" and mirror.driver=="","passenger alone")
	check(mirror.crossings==1 and mirror.region=="B" and mirror.coasting(),"passenger-only crossing")
	check(src._offer("driver"), "unseated pedestrian transfer")
	dst._dispatch(packet(src))
	src._dispatch(packet(dst))
	check(dst.owns("driver") and not src.owns("driver"), "pedestrian received")
	a.free()
	b.free()
