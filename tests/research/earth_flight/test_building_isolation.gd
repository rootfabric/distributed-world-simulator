extends SceneTree

const Preview = preload("res://scripts/world/earth/earth_building_preview.gd")
const Frame = preload("res://scripts/world/earth/earth_tower_frame.gd")
const Channel = preload("res://scripts/world/earth/earth_building_channel.gd")
var failures := 0


func check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL ",label)


func _initialize() -> void:
	call_deferred("run")


func run() -> void:
	var rows := {}
	var box := AABB(-Vector3.ONE/2,Vector3.ONE)
	var form := [[],Transform3D.IDENTITY,Vector3.ONE,false,Vector3.ZERO]
	for i in 1200:
		rows["p"+str(i)] = [Transform3D(Basis.IDENTITY,Vector3(i,2,0)),false,[form,[box,box]]]
	var wire := Preview.encode(rows)
	var frame := Frame.new("stone")
	root.add_child(frame)
	var message := {"stats":{"material":"stone"},"preview":wire}
	check(frame.receive(message),"preview accepted")
	check(frame.preview.multimesh.visible_instance_count==Preview.MAX_BOXES,"bounded geometry")
	check(frame.pending.is_empty() and frame.visuals.is_empty() and frame.stream.rows.is_empty(),
		"remote observer created no detailed work")
	check(frame._cells.is_empty(),"preview does not install remote collision bodies")
	check(not frame.preview.draw(wire+"AAAA"),"oversized snapshot")
	check(not frame.preview.draw("AAAA"),"incomplete transform")
	var invalid := PackedFloat32Array()
	invalid.resize(Preview.STRIDE)
	check(not frame.preview.draw(Marshalls.raw_to_base64(invalid.to_byte_array())),"zero depth scale")
	var stream := Frame.Stream.new()
	var full := stream.publish({},{"count":0,"material":"stone"},true)
	check(frame.receive(full) and not frame.preview.visible,"full stream resumes on return")
	frame.free()

	var listener := TCPServer.new()
	check(listener.listen(0,"127.0.0.1")==OK,"listen")
	var socket := StreamPeerTCP.new()
	check(socket.connect_to_host("127.0.0.1",listener.get_local_port())==OK,"connect")
	var deadline := Time.get_ticks_msec()+3000
	while not listener.is_connection_available() and Time.get_ticks_msec()<deadline:
		socket.poll()
		await process_frame
	socket.poll()
	var a := Channel.new()
	var b := Channel.new()
	a.attach(socket)
	b.attach(listener.take_connection())
	listener.stop()
	var data := PackedByteArray()
	data.resize(Channel.SLICE*3)
	a.send({"op":"state","data":data})
	a.send({"op":"done"})
	a.poll()
	b.poll()
	check(b.receive().is_empty() and not b.failed,"never wait for partial frame")
	var messages := []
	while messages.size()<2 and Time.get_ticks_msec()<deadline:
		a.poll()
		b.poll()
		var msg := b.receive()
		if msg:
			messages.append(msg)
		await process_frame
	check(messages.size()==2 and messages[0].data==data and messages[1].op=="done","ordered frames")
	for i in 257:
		a.send({"op":"overflow"})
	check(a.failed,"bounded queue")
	socket.disconnect_from_host()
	print("BUILDING_ISOLATION failures=",failures)
	quit(int(failures>0))
