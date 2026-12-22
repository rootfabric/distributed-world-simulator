extends SceneTree

const Dig = preload("res://scripts/world/earth/earth_excavation.gd")
const Pages = preload("res://scripts/world/earth/earth_voxel_pages.gd")
var failed := false


func check(ok: bool, label: String) -> void:
	if not ok:
		failed = true
		push_error(label)


func _initialize() -> void:
	var host := Dig.new()
	var client := Dig.new()
	var folder := "user://excavation-test-%d-%d" % [OS.get_process_id(),Time.get_ticks_usec()]
	check(host.open(ProjectSettings.globalize_path(folder)), "page store")
	host.focus([Vector3.ZERO])
	var row := {"position":{"x":-4.0,"y":0.0,"z":0.0},"orientation_yaw":0.0,"transport_session_id":"a"}
	check(host.dig("a",row,0,1).get("reject") == "AIM_DOWN", "aim")
	check(host.dig("a",row,-1.3,1).is_empty(),"no duplicate")
	for i in range(2,35):
		host._last_ms.clear()
		var edit := host.dig("a",row,-1.3,i)
		check(client.receive(edit) and host.checksum == client.checksum, "same geometry")
		check(not client.receive(edit), "no replay")
		for id in host.last.removed:
			check(id in ["matter/soil","matter/basalt"],"no ores")
		var lower := host.height(-4,0,row.position.y)
		check(absf(lower-row.position.y+0.58)<0.002,"one local step")
		row.position.y = lower
		for x in [-4.001,-4.000000000000001,-4,-3.999]:
			for z in [-0.001,-1e-10,0,0.001]:
				check(absf(lower-host.height(x,z,lower)) < 0.015,"tile join")
	check(row.position.y < -19.0,"no former depth clamp")
	var old := host.checksum
	check(host.focus([Vector3(200,0,0)]) == "changed" and host.tiles.is_empty(),"eviction")
	check(host.focus([Vector3(0,-10,0)]) == "changed" and host.checksum == old,"stream-in")
	var reboot := Dig.new()
	check(reboot.open(ProjectSettings.globalize_path(folder)), "reopen")
	reboot.focus([Vector3(0,-10,0)])
	check(reboot.checksum == old and reboot.revision == host.revision,"durable cuts")
	var late := Dig.new()
	for packet in reboot.join_frames():
		check(late.receive(packet),"join page")
	check(late.checksum == host.checksum,"replica after restart")
	var chamber := Dig.new()
	for point in [Vector2(500,0),chamber.map.geographic(-33,151),chamber.map.geographic(89.99,179.99)]:
		for y in [0.0,-1000.0,-1000000.0,-6370000.0]:
			var p: Vector3 = chamber.map.point(point.x,y,point.y)
			var up: Vector3 = chamber.map.basis(point.x,point.y).y
			if y < 0:
				var mm := ((p + up)*1000.0).round()
				chamber.field.add_cut(mm,{})
				var key := Pages.key_for(mm)
				check(Pages.decode(key,Pages.encode(key,[mm])) == [mm],"body millimetres")
			row.position = {"x":point.x,"y":y,"z":point.y}
			chamber._last_ms.clear()
			var packet := chamber.dig("a",row,-1.3,chamber.revision+1)
			check(packet.has("data") and chamber.distance(p) > 0.5, "global dig")
			if y < 0:
				check(chamber.distance(p+up*3.0)<0,"roof retained")
	print("EARTH_EXCAVATION ", "FAIL" if failed else "PASS")
	quit(int(failed))
