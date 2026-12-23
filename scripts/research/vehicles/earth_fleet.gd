extends Node3D
## All cars in the session share one simulation barrier, one contact decision
## and a single outbound packet, even while SM1 changes a regional owner.
const Server = preload("earth_kart_server.gd")
const Contact = preload("earth_contact.gd")
var cars: Array[Server] = []
var contact := Contact.new()
var host
var timing := {}
var last_cost := 0
var last_collision_us := 0


func start(server) -> void:
	host = server
	for index in 2:
		var car := Server.new()
		car.rig.configure(index)
		car.pool = self
		cars.append(car)
		add_child(car)
		car.start(host)


func busy(who: String) -> bool:
	for car in cars:
		if car.driver==who or car.exits.has(who):
			return true
	return false


func driving(sid: String) -> bool:
	for car in cars:
		if car.session==sid and sid!="":
			return true
	return false


func occupied(source,q: Dictionary) -> bool:
	for car in cars:
		if car!=source:
			var delta := Contact.Road.offset(car.rig.state,q).rotated(car.rig.state.h)
			if absf(delta.x)<1.6 and absf(delta.y)<1.31:
				return true
	return false


func receive(peer: String,sid: String,p: Dictionary) -> void:
	for car in cars:
		if p.get("vehicle")==car.rig.vehicle:
			car.receive(peer,sid,p)
			return


func project(who: String,record: Dictionary,next: Dictionary) -> void:
	for car in cars:
		car.project(who,record,next)


func regional_rows() -> Array:
	var rows := []
	for car in cars:
		rows.append(car.regional_row())
	return rows


func send(peer: String,base: bool) -> void:
	var rows := []
	for car in cars:
		rows.append(car.snapshot(base))
	var frame := {"fleet":rows,"contact_us":last_collision_us}
	if base:
		if not host._send_on_channel(peer,"KART_BASE",frame,host.RealtimeChannelPolicy.RESYNC,"RELIABLE_ORDERED"):
			push_error("[duel] base rejected ",host._last_error_code)
	else:
		host._send_on_channel(peer,"KART_FRAME",frame,host.RealtimeChannelPolicy.SNAPSHOT,"UNRELIABLE_SEQUENCED")


func measure(label: String,us: int) -> void:
	var row: Dictionary = timing.get(label,{"count":0,"sum":0,"max":0})
	row.count += 1
	row.sum += us
	row.max = maxi(row.max,us)
	timing[label] = row


func advance(now: int) -> void:
	var start_us := Time.get_ticks_usec()
	var active := false
	var budget := 0
	for car in cars:
		car.advance(now)
		active = active or car.driver!="" or not car.flying.is_empty()
		budget = maxi(budget,car.queue.size())
	var struck := false
	# Normal packets contain three ticks. Replay recovered history in bounded
	# lockstep substeps, testing overlap before accepting another increment.
	for i in mini(2 if budget>7 else 1,budget):
		for car in cars:
			car.consume()
		var before := Time.get_ticks_usec()
		if contact.solve(cars[0],cars[1]):
			last_collision_us = Time.get_ticks_usec()-before
			struck = true
			print("[duel] contact ",JSON.stringify(contact.last)," us=",last_collision_us)
	var base := false
	for car in cars:
		if budget:
			car.rig.show_state(car.rig.state)
		base = base or car.dirty
		car.dirty = false
	var phase := "hit" if struck else ("drive" if active else "idle")
	var solver := Time.get_ticks_usec()-start_us
	if base or now%30==0 or (active and now%3==0):
		for peer in host._peer_to_player:
			send(peer,base)
	last_cost = Time.get_ticks_usec()-start_us
	measure(phase,solver)
	measure(phase+"_with_send",last_cost)
	if now%120==0 or struck:
		print("[duel] perf ",JSON.stringify(timing))


func hit(start: Vector3,ray: Vector3,reach: float,joules: float) -> Dictionary:
	var target: Server
	var nearest := {}
	for car in cars:
		var h := car.trace(start,ray,reach)
		if h and (not nearest or h.distance<nearest.distance):
			nearest = h
			target = car
	return target.apply_shot(nearest,start,ray,joules) if target!=null else {}
