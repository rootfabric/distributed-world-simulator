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
		check(a.rig.model.owner[a.rig.model.ids.front_bar]!=0 and b.rig.model.owner[b.rig.model.ids.wheel_rear_l]!=0,"side targets")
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


func run() -> void:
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
