extends SceneTree

const Model = preload("res://scripts/construction/workshop/assembly.gd")
const View = preload("res://scripts/construction/workshop/client.gd")
const Parts = Model.Parts
const FEET := Vector3(12,0,3)
var model := Model.new()
var errors := 0
var total := 0


class CameraNet:
	signal workshop_changed
	var workshop_frame := {"book":[],"held":[]}
	var sent := []

	func workshop_edit(args,_version):
		sent.append(args)
		return true


class Host:
	var _peer_to_player := {"p":"a","q":"b"}
	var _peer_to_session := {"p":"s","q":"t"}
	var _service = self
	var _kart_server = null
	var frames := {}
	var valid_wire := true

	func _is_peer_compatible(_peer,_session):
		return true

	func product_mutation_allowed(_actor):
		return true

	func get_player(actor):
		return {"connected":true,"transport_session_id":"s" if actor=="a" else "t",
			"position":{"x":12 if actor=="a" else 14,"y":0,"z":3}}

	func _send(peer,_kind,frame):
		var wire := preload("res://scripts/network/contracts/network_contract_utils.gd").json_round_trip(frame)
		valid_wire = valid_wire and wire.success
		frames[peer] = wire.get("value",{})


func exercise_server() -> void:
	var host := Host.new()
	var server := preload("res://scripts/construction/workshop/server.gd").new()
	root.add_child(server)
	server.start()
	server.publish(host,"p")
	check(host.valid_wire and host.frames.p.rows.size()==28,"join frame on wire")
	var packet := {"client_message_sequence":5.0,"args":["put","cube","1200","0","0","0","0"],"rev":0.0}
	server.receive(host,"p","other",packet)
	check(server.model.revision==0,"wrong session")
	server.receive(host,"p","s",packet)
	check(server.model.revision==1 and host.frames.p.rows==host.frames.q.rows,"broadcast")
	server.receive(host,"p","s",packet)
	check(server.model.revision==1 and host.frames.p.note=="","duplicate")
	packet["client_message_sequence"] = 6
	server.receive(host,"q","t",packet)
	check(server.model.revision==1 and host.frames.q.note!="","concurrent")
	packet["rev"] = 1
	packet["args"] = ["take","29"]
	server.receive(host,"p","s",packet)
	check(host.valid_wire and host.frames.p.held.size()==1 and host.frames.q.held.is_empty(),"private selection")
	server.free()
	host._service = null


func check(ok: bool,label: String) -> void:
	total += 1
	if not ok:
		errors += 1
		print("FAIL ",label)


func act(line: String,ok := true,who := "a",bodies := [FEET]) -> void:
	var prev := model.snapshot()
	var reason := model.execute(who,model.revision,Array(line.split(" ")),FEET,bodies)
	check(reason.is_empty()==ok,line+" "+reason)
	if not ok:
		check(model.snapshot()==prev,"unchanged "+line)


func _initialize() -> void:
	call_deferred("test")


func test() -> void:
	exercise_server()
	for kind in Parts.LABELS:
		var box := Parts.bounds(kind)
		check(box.has_volume(),kind)
		for turn in 4:
			var group := Model.expand({"k":kind,"x":1200,"y":0,"z":0,"parent":0,"t":turn},0)
			for row in group:
				check(Parts.boxes(row).all(func(b): return b.has_volume()),kind+" rotated")
	for cmd in [[],["put"],["remove",1],["put","bad","0","0","0","0","0"],["put","cube","1200","0","0","4","0"]]:
		check(not Model.valid(cmd),"strict arguments")
	act("put floor 1200 0 -100 0 0")
	check(model.execute("b",0,["remove","1"],FEET,[])!="","stale")
	act("put door 1200 0 -200 0 0")
	act("put wall 1300 0 -100 1 0")
	act("put roof 1200 250 -100 0 2")
	act("remove 2",false)
	act("put wall 1200 0 -200 0 0",false)
	act("put cube 1200 0 300 0 0",false)
	act("put cube 2200 0 300 0 0",false)
	act("put cube 600 0 300 0 0",false)
	act("put cube 1200 50 0 0 0",false)
	act("put cube 1200 50 0 0 2",false)
	act("put cube 1200 0 0 0 0")
	act("put cube 1200 50 0 0 5")
	act("put cube 1200 0 0 0 0",false)
	act("remove 5",false)
	act("take 5")
	act("put held 1200 0 300 0 0",false)
	act("put held 1100 0 0 1 0")
	check(model.get_part(6).parent==5,"preserved child")
	act("undo",false,"b")
	act("undo")
	act("put held 1200 0 0 0 0")
	act("copy 5")
	act("put copy 1400 0 0 2 0")
	check(model.get_part(8).parent==7,"new child")
	act("put switch 1292 110 -100 3 3")
	act("put light 1000 0 0 1 0")
	act("copy 10")
	act("put copy 1000 0 150 3 0")
	act("remove 10",false)
	act("remove 12")
	act("remove 14",false)
	act("undo",false,"b")
	act("undo")
	check(not model.get_part(12).is_empty(),"recover exact battery")
	var view := View.new()
	root.add_child(view)
	view.model.seed_room()
	view.apply(view.model,false)
	check(view.ray(Vector3(10,1.6,2),Vector3.FORWARD).id!=17,"through door")
	check(view.ray(Vector3(10.8,1.6,2),Vector3.FORWARD).id==17,"door jamb")
	var world := View.Movement
	check(world.slide_walls(Vector3(10,0,-.5),Vector3(10,0,-1.2)).z< -1.1,"walk through door")
	check(world.slide_walls(Vector3(10.8,0,-.5),Vector3(10.8,0,-1.2)).z> -1,"stop at jamb")
	var camera := Camera3D.new()
	root.add_child(camera)
	var actor := Vector3(12,0,-2)
	camera.position = actor+Vector3.UP*1.68
	camera.look_at(Vector3(13,0,-3))
	view.net = CameraNet.new()
	view.selected = "board"
	view.aim(camera,actor)
	check(view.preview[3]=="0" and view.invalid=="","mount at tile seam")
	camera.look_at(Vector3(12,0,0))
	view.command(["select","cube"])
	check(view.invalid=="","green cube")
	view.command(["select","table"])
	check(view.command(["place"]).success and view.net.sent[0][1]=="table","same frame selection")
	view.pending = ""
	var event := InputEventKey.new()
	event.pressed = true
	event.keycode = KEY_B
	view.input(event)
	check(not view.command(["place"]).success and view.preview.is_empty(),"disabled preview")
	var floor_ghost := view.part(view.model.rows[0],false,"yes")
	check(floor_ghost.position.y>0,"floor ghost above ground")
	floor_ghost.free()
	camera.free()
	view.free()
	check(world.earth_walls.is_empty(),"clean bins")
	print("WORKSHOP ",total," checks, ",errors," failures")
	quit(1 if errors else 0)
