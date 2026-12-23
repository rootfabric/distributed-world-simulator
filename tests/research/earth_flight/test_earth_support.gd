extends SceneTree

const Houses = preload("res://scripts/world/earth/earth_buildings.gd")
const Soil = preload("res://scripts/world/earth/earth_excavation.gd")
var soil := Soil.new()
var server := Houses.new()
var failed := false


func _initialize() -> void:
	_test.call_deferred()


func check(ok: bool, label: String) -> void:
	if not ok:
		push_error(label)
		failed = true


func cut(p: Vector3, serial: int) -> void:
	var row := {"transport_session_id":str(serial),"orientation_yaw":0.0,
		"position":{"x":p.x,"y":p.y,"z":p.z}}
	var result := soil.dig(str(serial),row,-1.4,serial)
	check(result.get("mode") == "cut","cut %s" % serial)


func _test() -> void:
	root.add_child(server)
	server.setup(true)
	Houses.Movement.earth_floor = soil
	server.bind_terrain(soil)
	var p := Vector3(-5,0,-7.98)
	# A tunnel underneath a solid ceiling should neither wake the house nor
	# let a tool reach it through stone.
	var tunnel := Vector3(-8, -4.0, -7.98)
	cut(tunnel,10)
	check(server.join_frames().all(func(frame): return frame.stats.site >= Houses.Row.FIRST and frame.stats.hits == 0)
			and server.houses[0].lost == 0,"intact cave ceiling")
	var actor := {"transport_session_id":"cave","orientation_yaw":0.0,
		"position":{"x":tunnel.x,"y":-4.0,"z":tunnel.z+0.3}}
	check(server.strike("cave",actor,1.45,1).get("site") == -1,"rock blocks the pickaxe")
	cut(p,1)
	var first := await settled(0)
	check(first < -0.1 and first > -0.65,"bricks must settle inside first cut")
	check(server.houses[1].lost == 0 and server.houses[2].lost == 0,"adjacent buildings unaffected")
	p.y = soil.height(p.x,p.z)
	cut(p,2)
	check(server.houses[0].reactivated > 0,"previously resting bodies must wake")
	var second := await settled(0)
	check(second < first - 0.1 and second > -1.22,"deeper cut")
	var previous: int = server.houses[0].reactivated
	soil._replace(soil.field.pages,soil.revision)
	check(server.houses[0].phase == 0 and server.houses[0].reactivated == previous,"reload is not a cut")
	cut(Vector3(7.91,0,-9.15),3)
	cut(Vector3(19.31,0,-15.15),4)
	for i in [1,2]:
		check(server.houses[i].lost > 0,"concrete foundation %d" % i)
		await settled(i)
	var replica := Houses.new()
	root.add_child(replica)
	replica.setup(false)
	for packet in server.join_frames():
		replica.receive(packet.duplicate(true))
	check(absf(replica.reports[0].lowest_m-second)<0.01,"late join poses")
	var deep: Dictionary = server.houses[0].snapshot()
	deep.poses[0] = Vector3(0,-1200.25,0)
	replica.receive(server.pack_state(0,deep))
	check(replica.reports[0].lowest_m == -1200.25,"pose deeper than 327 m")
	replica.free()
	server.free()
	server = Houses.new()
	root.add_child(server)
	server.setup(true)
	server.bind_terrain(soil)
	check(server.houses[0].lost > 0,"existing excavations at startup")
	print("EARTH_SUPPORT ", "FAIL" if failed else "PASS")
	server.free()
	quit(int(failed))


func settled(index: int) -> float:
	var home = server.houses[index]
	for i in 1100:
		await physics_frame
		if home.phase == 0:
			break
	var lowest := 0.0
	for at: Transform3D in home.rest.values():
		lowest = minf(lowest,at.origin.y)
	print("site=",index," detached=",home.hp.count(0)," resting=",home.rest.size(),
		" lowest=",lowest," reactivated=",home.reactivated," phase=",home.phase)
	check(home.phase == 0 and home.balanced(),"settled with balanced loads")
	return lowest
