extends SceneTree

const Dig = preload("res://scripts/world/earth/earth_excavation.gd")
var failed := false

func check(ok: bool, label: String) -> void:
	if not ok:
		failed = true
		push_error(label)

func _initialize() -> void:
	var host := Dig.new()
	var client := Dig.new()
	var row := {"position":{"x":-4.0, "y":0.0, "z":0.0}, "orientation_yaw":0.0, "transport_session_id":"a"}
	check(host.dig("a",row,0,1).get("reject") == "AIM_DOWN", "aim")
	check(host.dig("a",row,-1.3,1).is_empty(),"no duplicate")
	for i in range(2, 14):
		host._last_ms.clear()
		var start := Time.get_ticks_usec()
		var edit := host.dig("a",row,-1.3,i)
		print("dig ",i," time ms ",(Time.get_ticks_usec()-start)/1000.0," ",host.last," ",edit.get("reject",""))
		if edit.has("reject"):
			check(edit.reject == "BEDROCK" and row.position.y < -5.3, "depth cap")
			break
		check(client.receive(edit) and host.checksum == client.checksum, "same geometry")
		check(not client.receive(edit), "replica replay")
		var lower := host.height(-4,0)
		check(lower < row.position.y and is_equal_approx(client.height(-4,0),lower), "new floor")
		row.position.y = lower
		check(host.height(-1,0)==0.0, "outside edge")
		for x in [-4.001,-4.000000000000001,-4,-3.999]:
			for z in [-0.001,-1e-10,0,0.001]:
				check(absf(lower-host.height(x,z)) < 0.015, "tile join")
	check(row.position.y < -5.3, "deep shaft")
	var late := Dig.new()
	for packet in host.join_frames():
		check(late.receive(packet), "join frame")
	check(late.checksum == host.checksum and late.field.changes == host.field.changes, "late join")
	for blocked in [[Vector3(-6.6,0,-10),"FOUNDATION"], [Vector3(0,0,80),"OUTSIDE_PAD"]]:
		row.position = {"x":blocked[0].x, "y":0.0, "z":blocked[0].z}
		host._last_ms.clear()
		check(host.dig("a",row,-1.3,host._last_serial.a+1).get("reject") == blocked[1], blocked[1])
	check(host.checksum == late.checksum, "no mutation on reject")
	row.position = {"x":2.0,"y":0.0,"z":5.0}
	host._last_ms.clear()
	check(host.dig("a",row,-0.8,20).has("samples"), "aim ahead")
	check(host.height(2,5) == 0.0 and host.height(2,3.5) < -0.4, "aimed floor")
	print("EARTH_EXCAVATION ", "FAIL" if failed else "PASS")
	quit(int(failed))
