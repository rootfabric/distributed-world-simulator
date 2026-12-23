extends SceneTree
const Server = preload("res://scripts/research/vehicles/earth_kart_server.gd")
const Contact = preload("res://scripts/research/vehicles/earth_contact.gd")
const Road = Contact.Road
var errors := 0


func _initialize() -> void:
	call_deferred("run")


func check(ok: bool,label: String) -> void:
	if not ok:
		print("FAIL ",label)
		errors += 1


func encounter(speed: float,side: bool,sample: int) -> int:
	var a := Server.new()
	var b := Server.new()
	var c := Contact.new()
	for car in [a,b]:
		root.add_child(car)
		car.start(null)
		car.driver = "a" if car==a else "b"
		car.rig.state.x = 0.0 if car==a else (2.32 if side else 2.61)
		car.rig.state.h = 0.0 if car==a else (PI/2 if side else PI)
		car.rig.state.s = 0.0 if side and car==b else speed
		car.rig.show_state(car.rig.state)
	var start := Time.get_ticks_usec()
	check(c.solve(a,b),"impact")
	var us := Time.get_ticks_usec()-start
	if sample==0:
		print("speed=",speed," side=",side," joules=",c.last.energy," parts=",c.last.parts," groups=",a.rig.bodies.size(),"/",b.rig.bodies.size()," breaks=",a.rig.model.graph.broken,"/",b.rig.model.graph.broken," cost_us=",us)
	check(not c.solve(a,b) and c.count==1,"no duplicate")
	if side:
		check(a.rig.model.owner[a.rig.model.ids.front_bar]!=0 and b.rig.model.wheels_live.size()==3 and c.last.parts[1] in b.rig.model.wheels,"side targets")
	else:
		check(a.rig.impacts.size()==b.rig.impacts.size(),"damage parity")
	if not side:
		check(absf(a.rig.state.s+speed*Contact.RESTITUTION)<.001,"bounce")
	if speed==1:
		check(a.rig.bodies.size()==1 and b.rig.bodies.size()==1,"minor")
	if speed==14 and not side:
		check(a.rig.bodies.size()==3 and b.rig.bodies.size()==3,"major")
	a.free()
	b.free()
	return us


class Peers:
	var _peer_to_player := {}
	var _service = self
	var blocked := true

	func get_player(who):
		return {"connected":true,"transport_session_id":who}

	func get_product_seam_state(_who):
		return {"region_id":"region/user1/a","transfer_state":"ACTIVE"}

	func product_mutation_allowed(who):
		return who!="a" or not blocked


func transfer() -> void:
	var fleet := preload("res://scripts/research/vehicles/earth_fleet.gd").new()
	var peers := Peers.new()
	root.add_child(fleet)
	fleet.start(peers)
	var a = fleet.cars[0]
	var b = fleet.cars[1]
	for c in fleet.cars:
		c.driver = "a" if c==a else "b"
		c.session = c.driver
		c.expires = 150
		c.queue.append({"code":5,"pose":{}})
		c.rig.state.h = 0.0 if c==a else PI
		c.rig.state.x = 0.0 if c==a else 20.0
		c.rig.state.s = 7.0
	fleet.advance(1)
	check(a.seq==0 and b.seq==1,"unrelated region continues")
	b.rig.state.x = 2.7
	b.queue.append({"code":5,"pose":{}})
	var old: Dictionary = a.rig.state.duplicate()
	fleet.advance(2)
	check(a.seq==0 and b.seq==1 and a.rig.state==old and fleet.contact.count==0,"handoff barrier")
	peers.blocked = false
	fleet.advance(3)
	check(a.seq==1 and b.seq==2 and fleet.contact.count==1,"resume pair once")
	fleet.free()
	peers._service = null


func polar() -> void:
	var a := Server.new()
	var b := Server.new()
	for car in [a,b]:
		root.add_child(car)
		car.start(null)
		car.driver = "a" if car==a else "b"
		var geo := Road.Map.geographic(90,0 if car==a else 180)
		car.rig.state.x = geo.x
		car.rig.state.z = geo.y+1.30
		car.rig.state.h = PI/2
		car.rig.state.s = 1.0
	var c := Contact.new()
	check(c.solve(a,b) and absf(c.last.closing-2)<.001,"head-on across pole")
	check(Road.distance(a.rig.state,b.rig.state)>2.68,"polar separation")
	a.free()
	b.free()


func reorder() -> void:
	var view := preload("res://scripts/research/vehicles/earth_kart_client.gd").new()
	var server := Server.new()
	root.add_child(server)
	server.start(null)
	view.add_child(view.rig)
	root.add_child(view)
	view.retry = 10000
	view._apply(server.snapshot(true),0)
	server.landed = 1
	var landing := server.snapshot(true)
	var next := server.snapshot(false)
	next["impact"] = 0
	view._apply(next,10)
	check(view.serial==1,"hold compact frame before landing")
	view._apply(landing,12)
	view._apply(next,15)
	check(view.serial==3 and view.confirmed.landed==1,"landing base then resume")
	view.remove_child(view.rig)
	view.rig.free()
	view.camera.free()
	view.hud.free()
	view.free()
	server.free()


func run() -> void:
	reorder()
	var motion := Contact.Car.START.duplicate()
	motion.x = 12000000.10000003
	motion.side = 1.2e-16
	var units := Contact.Car.encode_motion(motion)
	var decoded := Contact.Car.decode_motion(JSON.parse_string(JSON.stringify(units)))
	check(absf(motion.x-decoded.x)<1e-7 and decoded.side==0,"stable motion")
	polar()
	transfer()
	for scenario in [[1,false],[5,false],[8,false],[11,false],[14,false],[14,true]]:
		var samples := []
		for i in 21:
			samples.append(encounter(scenario[0],scenario[1],i))
		samples.sort()
		print("cost_us n=21 median=",samples[10]," p95=",samples[19]," max=",samples.back())
	for lat in [-89.999999,0,69,89.999999]:
		var p := Road.Map.geographic(lat,111)
		var start := {"x":p.x,"z":p.y,"h":-PI/2}
		var end := start.duplicate()
		Road.move(end,Vector2(0,12))
		check(absf(Road.distance(start,end)-12)<.0001,"geographic distance")
		Road.move(end,Vector2(-12,0).rotated(-end.h))
		check(Road.distance(start,end)<.0001,"return")
	print("EARTH_CONTACT errors=",errors)
	quit(int(errors!=0))
