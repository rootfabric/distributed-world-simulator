extends SceneTree

const Buildings = preload("res://scripts/world/earth/earth_buildings.gd")
const Frame = Buildings.Row.Frame
var failures := 0


class Players:
	var positions := {"near":Vector3(18,0,18),"far":Vector3(18,0,100)}

	func get_player(id: String) -> Dictionary:
		var p: Vector3 = positions[id]
		return {"position":{"x":p.x,"y":p.y,"z":p.z}}


class Server extends "res://scripts/runtime/networked_gameplay/m3/m3_dedicated_server_runtime.gd":
	var sent := []

	func _send_on_channel(peer_id: String, _message: String, data: Dictionary,
			_channel: String, _delivery: String, _flush := true) -> bool:
		sent.append([peer_id,data])
		return true


func check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL ",label)


func _initialize() -> void:
	call_deferred("run")


func run() -> void:
	var server := Server.new()
	var scene := Buildings.new()
	scene.add_child(scene.towers)
	scene.towers.setup(false)
	scene.region = Buildings.BuildingLink.new()
	server._earth_houses = scene
	server._service = Players.new()
	server._peer_to_player = {"n":"near","f":"far"}
	for i in 3:
		var frame := scene.towers.frames[i]
		var site := i+Buildings.Row.FIRST
		var panel: Frame.Piece = Frame.Piece.blank(frame.material_id,[AABB(Vector3(-3,-0.12,-2.4),Vector3(6,0.24,4.8))])
		panel.compile_piece([],Vector3.ZERO,Color.WHITE,false)
		var row := [Transform3D.IDENTITY,false,[Frame._encode(panel),panel.shapes]]
		var rows := {"a0":row,"a1":row}
		var stats := {"site":site,"material":frame.material_id,"count":2,"phase":0}
		frame.stream.publish(rows,stats,true)
		var blob := Frame.Preview.encode(rows)
		scene.region.previews[site] = {"stats":stats,"preview":blob}
		var view := Frame.new(frame.material_id)
		root.add_child(view)
		check(view.receive(scene.region.previews[site]),"preview")
		var mat = view.preview.multimesh.mesh.material
		var source := Frame.Piece.Grid.finish(panel.source).shader.code.replace("\r\n","\n")
		check(source.contains(Frame.Preview.PANEL_VERTEX),"panel vertex contract")
		check(mat.shader.code==source.replace(Frame.Preview.PANEL_VERTEX,Frame.Preview.BOX_VERTEX),
				"unchanged surface "+frame.material_id)
		var data := Marshalls.base64_to_raw(blob).to_float32_array()
		check(Vector3(data[12],data[13],data[14]).is_equal_approx(Vector3(3,1.5,0.15)),"panel coordinates")
		check(view.receive(frame.stream.snapshot()),"full state")
		view.build_one()
		check(view.preview.visible and not view.visuals.values()[0][0].visible,"no partial model")
		view.build_one()
		check(not view.preview.visible and view.visuals.values()[0][0].visible,"atomic reveal")
		view.free()
	for peer in server._peer_to_player:
		server._update_tower_interest(peer,true)
		for frame in scene.towers.frames:
			server._send_house_frame(peer,frame.stream.snapshot())
	check(server.sent.size()==6,"join both peers")
	for item in server.sent:
		check(item[1].has("preview")==(item[0]=="f"),"independent join")
	server.sent.clear()
	server._service.positions.near = Vector3(18,0,32)
	server._range_interest()
	check(server.sent.is_empty(),"no switch across seam")
	server._service.positions.near = Vector3(32,0,68)
	server._range_interest()
	check(server.sent.size()==2 and server.sent[0][1].has("preview"),"per tower")
	server.sent.clear()
	server._service.positions.near = Vector3(32,0,59)
	server._range_interest()
	check(server.sent.is_empty(),"hysteresis")
	server._service.positions.near = Vector3(18,0,32)
	server._range_interest()
	check(server.sent.size()==2 and server.sent[0][1].get("base")==0,"restore stationary towers on A")
	server._peer_to_player.erase("f")
	server._range_interest()
	check(not server._distant.has("f") and not server._preview_due.has("f"),"disconnect")
	scene.free()
	server.free()
	if DisplayServer.get_name()!="headless":
		await compare_materials()
	print("TOWER_DISTANCE failures=",failures)
	quit(int(failures>0))


# Run with --resolution 640x360 and a graphical driver to exercise the GPU.
func compare_materials() -> void:
	var camera := Camera3D.new()
	camera.position = Vector3(3,1.5,5)
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 3.5
	root.add_child(camera)
	root.add_child(DirectionalLight3D.new())
	for id in Buildings.Row.IDS:
		var slab := Frame.Tower.Steel.new() if id=="steel" else Frame.Tower.Slab.new(int(id=="stone"))
		var piece := Frame.Piece.new(slab,slab.boxes)
		piece.compile_piece([],Vector3.ZERO,Color.WHITE,false)
		var node := Node3D.new()
		root.add_child(node)
		piece.trace.attach(node)
		var preview := Frame.Preview.new()
		preview.setup(id)
		var row := [Transform3D.IDENTITY,false,[Frame._encode(piece),piece.shapes]]
		check(preview.draw(Frame.Preview.encode({"w":row})),"GPU preview")
		root.add_child(preview)
		var images: Array[Image] = []
		for full in [true,false]:
			node.visible = full
			preview.visible = not full
			await RenderingServer.frame_post_draw
			await RenderingServer.frame_post_draw
			images.append(root.get_texture().get_image())
		var error := 0.0
		var bright := 0
		var size := images[0].get_size()
		for y in size.y:
			for x in size.x:
				var a := images[0].get_pixel(x,y)
				var b := images[1].get_pixel(x,y)
				error += absf(a.r-b.r)+absf(a.g-b.g)+absf(a.b-b.b)
				if a.v>0.25:
					bright += 1
		var mean := error*255.0/(3*size.x*size.y)
		print(id," mean RGB error=",mean)
		check(bright>size.x*size.y/4 and mean<1.0,"rendered material "+id)
		node.free()
		preview.free()
