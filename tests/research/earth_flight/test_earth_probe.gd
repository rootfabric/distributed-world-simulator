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
	probes.stow()
	check(probes.mode == -1,"stow")
	OS.unset_environment(Probe.KEY)
	server.free()
	print("EARTH_PROBE ", "FAIL" if failed else "PASS")
	quit(int(failed))
