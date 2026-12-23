extends SceneTree

const Buildings = preload("res://scripts/world/earth/earth_buildings.gd")
const Soil = preload("res://scripts/world/earth/earth_excavation.gd")
const Probe = preload("res://scripts/world/earth/earth_probe.gd")
var server := Buildings.new()
var soil := Soil.new()
var row := {"position":{"x":-5.0,"y":0.0,"z":0.0},"orientation_yaw":0.0,"transport_session_id":"pair"}
var events := []
var failed := false


func check(ok: bool, label: String) -> void:
	if not ok:
		push_error(label)
		failed = true


func command(serial: int, mode: int, fire: bool, pitch := 0.0) -> Dictionary:
	return {"mode":mode,"fire":fire,"proof":Probe.proof("a",serial,mode,fire,row.transport_session_id,pitch)}


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	root.add_child(server)
	server.setup(true)
	server.bind_terrain(soil)
	server.enable_objects()
	var probes: Probe = server.probes
	probes.event.connect(func(data): events.append(data))
	for i in 4:
		check(Probe.energy(i) == [216.0,1200.0,43008.0,67600.0][i],"material range energy")
	OS.unset_environment(Probe.KEY)
	check(not probes.request("a",row,0,1,command(1,2,false),soil),"no capability")
	OS.set_environment(Probe.KEY,Crypto.new().generate_random_bytes(32).hex_encode())
	var select := command(1,2,false)
	check(not probes.request("b",row,0,1,select,soil),"ordinary player")
	check(not probes.request("a",row,0,1,{"mode":2,"fire":false,"proof":"forged"},soil),"invalid credential")
	check(not probes.request("a",row,0,1,command(1,9,false),soil),"bad index")
	check(not probes.request("a",row,0,1,command(1,2,true),soil),"not equipped")
	check(probes.request("a",row,0,2,command(2,2,false),soil),"equip")
	var fire := command(3,2,true)
	check(not probes.request("a",row,-1,3,fire,soil),"changed pitch")
	row.transport_session_id = "new"
	check(not probes.request("a",row,0,3,fire,soil),"old session")
	row.transport_session_id = "pair"
	check(not probes.request("a",row,0,3,fire.merged({"sight":[0,1750,-320]}),soil),"changed viewpoint")
	for bad in [[0,1750,-800],[0,500,0],[0,1750,0.1],[220,1650,0],[0,0],["0",1700,0],null]:
		check(not Probe.Sight.valid(bad),"invalid view rejected")
	var eye := Probe.Sight.cast(row,0,[0,1750,-320],soil,3.3)
	var base: Vector3 = soil.map.point(-5,1.65,0)
	check((eye.eye+eye.ray*eye.limit).distance_to(base) <= 3.30001,"no extra reach")
	var query := soil.item_line_clear
	soil.item_line_clear = func(_from,_to,_id): return false
	check(Probe.Sight.cast(row,0,[0,1750,-320],soil,3.3).eye.is_equal_approx(base),"eye blocked")
	soil.item_line_clear = query
	check(probes.request("a",row,0,3,fire,soil),"fire")
	check(not probes.request("a",row,0,3,fire,soil),"replay")
	check(not probes.request("a",row,0,4,command(4,2,true),soil),"rate")
	for frame in 30:
		await physics_frame
	print("wall ",events.back())
	check(events.back().get("target") == "house" and server.houses[0].hits == 1,"first wall")
	check(probes.active.is_empty(),"round retired")
	var crate := {"at":Transform3D(Basis.IDENTITY,Vector3(-6,0.16,-1.8)), "key":"crate","launch":0}
	server.objects.reconcile({"crate":crate})
	for frame in 110:
		await physics_frame
	row.position.x = -6
	probes._last = -1000
	var angle := -atan2(1.5,1.8)
	check(probes.request("a",row,angle,5,command(5,2,true,angle),soil),"item shot")
	for frame in 10:
		await physics_frame
	print("crate ",events.back())
	check(events.back().get("target") == "item" and server.objects.bodies.crate.body.position.z < -1.9,"impulse")
	probes._last = -1000
	check(probes.request("a",row,-1.4,6,command(6,2,true,-1.4),soil),"ground shot")
	for frame in 10:
		await physics_frame
	print("ground ",events.back())
	check(events.back().get("target") == "soil" and server.houses[0].hits == 1,"terrain blocks shot")
	var before: int = server.objects.bodies.crate.strikes
	var body: RigidBody3D = server.objects.bodies.crate.body
	var shot := {"at":body.position+Vector3.UP,"ray":Vector3.DOWN,"mode":1,"left":3.0,"id":42}
	probes.active.append(shot)
	probes.commit_hit = func(_shot,_id,_damage): return false
	probes.step(server,0.15)
	check(probes.active.size()==1 and server.objects.bodies.crate.strikes==before,"busy, no impulse")
	probes.commit_hit = func(_shot,id,damage): return id == "crate" and damage == 1
	probes.step(server,0.15)
	check(probes.active.is_empty() and server.objects.bodies.crate.strikes==before+1,"resume once")
	# A detached hill rock uses the mining ledger, not M4. It must still
	# stop the shot before the crate and receive its momentum.
	var rock := preload("res://scripts/world/earth/hill/rock_body.gd").new()
	rock.key = "test"
	rock.mass = 80.0
	rock.gravity_scale = 0.0
	rock.position = body.position+Vector3.UP*0.65
	var collider := CollisionShape3D.new()
	collider.shape = BoxShape3D.new()
	collider.shape.size = Vector3.ONE*0.3
	rock.add_child(collider)
	root.add_child(rock)
	await physics_frame
	var shielded := {"at":rock.position+Vector3.UP*0.4,"ray":Vector3.DOWN,"mode":1,"left":3.0,"id":43}
	probes.active.append(shielded)
	probes.step(server,0.05)
	probes.step(server,0.15)
	await physics_frame
	check(events.back().target=="rock" and rock.linear_velocity.y<0 and server.objects.bodies.crate.strikes==before+1,"rock shields crate")
	rock.free()
	probes.authorize = func(_shot): return false
	probes.active.append(shot)
	probes.step(server,0.15)
	check(probes.active.is_empty() and events.back().target=="miss","stale session cannot strike")
	probes.stow()
	check(probes.mode == -1,"stow")
	OS.unset_environment(Probe.KEY)
	server.free()
	print("EARTH_PROBE ", "FAIL" if failed else "PASS")
	quit(int(failed))
