extends SceneTree

const Teleport = preload("res://scripts/world/earth/earth_teleport.gd")
const Dig = preload("res://scripts/world/earth/earth_excavation.gd")
const Movement = Teleport.Movement
var failed := false


func check(ok: bool, label: String) -> void:
	if not ok:
		failed = true
		push_error(label)


func _initialize() -> void:
	var seam := {"transfer_state":"ACTIVE", "region_id":"region/user1/a"}
	check(Teleport.confirmed_region(seam, 0.25, 0.25).is_empty(), "source cannot acknowledge exit")
	check(Teleport.confirmed_region(seam, 0.0, 0.25) == seam.region_id, "inside margin")
	seam.region_id = "region/user1/b"
	check(Teleport.confirmed_region(seam, -0.25, 0.25) == seam.region_id, "return boundary")
	check(Teleport.confirmed_region(seam, -0.26, 0.25).is_empty(), "source cannot acknowledge return")
	seam.transfer_state = "PENDING"
	check(Teleport.confirmed_region(seam, 5.0, 0.25).is_empty(), "pending transfer")
	var gate := Teleport.new()
	var soil := Dig.new()
	Movement.earth_floor = soil
	for mm in [null, [], [0,0], [0,0,NAN], ["0",1,0], [1,2,0.1], [0,INF,0], [0,0,Teleport.LIMIT_MM+1]]:
		check(gate.queue("peer","s","a",{"serial":1,"mm":mm}) == "INVALID", "invalid target")
	var packet := {"serial":2, "mm":[0,2000,0]}
	check(gate.queue("peer","s","a",packet) == "", "queue")
	check(gate.queue("peer","s","a",packet) == "STALE", "replay")
	var next := {}
	gate.apply("a",{"transport_session_id":"other"},next)
	check(next.is_empty(), "stale session")
	gate.apply("a",{"transport_session_id":"s"},next)
	check(absf(next.position.y-2.0)<0.00001 and next.velocity.y == 0, "feet and velocity")
	next.clear()
	gate.apply("a",{"transport_session_id":"s"},next)
	check(next.is_empty(), "apply once")
	check(gate.destination(Vector3.DOWN).get("error") == "TERRAIN", "inside terrain")
	Movement.earth_walls[Vector2.ZERO] = [AABB(Vector3(-1,1,-1),Vector3(2,1,2))]
	check(gate.destination(Vector3.ZERO).get("error") == "WALL", "head obstruction")
	Movement.earth_walls.clear()
	for point in [Vector3(10,0,0),Vector3(-7300000,20,5500000),Vector3(0,5000000,0)]:
		var feet: Vector3 = soil.map.point(point.x,point.y,point.z)
		var p: Dictionary = gate.destination(feet).get("position", {})
		check(not p.is_empty() and feet.distance_to(soil.map.point(p.x,p.y,p.z)) < 0.001,"planet roundtrip")
	Movement.earth_floor = null
	print("EARTH_TELEPORT ", "FAIL" if failed else "PASS")
	quit(1 if failed else 0)
