extends SceneTree

const Server = preload("res://scripts/construction/workshop/server.gd")
const Model = Server.Model
const Stream = preload("res://scripts/construction/workshop/snapshot_stream.gd")
var server: Server
var host := Host.new()
var failures := 0
var checks := 0
var seq := 0
var folder := "user://workshop-test-%s-%s"%[OS.get_process_id(),Time.get_ticks_usec()]


class Host:
	extends Node
	var _peer_to_player := {"p":"a","q":"b"}
	var _peer_to_session := {"p":"s","q":"t"}
	var _service = self
	var _kart_server = null
	var frames := {}
	var streams := {"p":Stream.new(),"q":Stream.new()}

	func _is_peer_compatible(_peer,_session):
		return true

	func product_mutation_allowed(_actor):
		return true

	func get_player(actor):
		return {"connected":true,"transport_session_id":_peer_to_session["p" if actor=="a" else "q"],
			"position":{"x":12 if actor=="a" else 14,"y":0,"z":3}}

	func _send(peer,_kind,frame):
		var wire := Server.Utils.json_round_trip(frame)
		var complete: Dictionary = streams[peer].accept(wire.value)
		if not complete.is_empty():
			frames[peer] = Server.Utils.canonicalize(complete).value


func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(message)


func boot() -> bool:
	if is_instance_valid(server):
		server.free()
	server = Server.new()
	if not host.is_inside_tree():
		root.add_child(host)
	host.add_child(server)
	return server.start(null,folder)


func edit(peer: String, line: String, accepted := true) -> void:
	seq += 1
	var before := server.model.snapshot()
	server.receive(host,peer,host._peer_to_session[peer],
		{"client_message_sequence":seq,"rev":before.rev,"args":Array(line.split(" ")),"grid_owner":"forged"})
	check(host.frames[peer].ack==seq,"ack "+line)
	check(host.frames[peer].note.is_empty()==accepted,line+" "+str(host.frames[peer].note))
	if not accepted:
		check(server.model.snapshot()==before,"atomic denial "+line)
	elif not line.begins_with("copy"):
		check(host.frames.p.rows==host.frames.q.rows,"two replicas "+line)


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	check(boot(),"first boot")
	check(server.model.grid_info(1).members.size()==28,"one seed assembly")
	edit("p","put cube 1200 0 0 0 0")
	var id: int = server.model.serial
	var key: String = server.model.grid_info(id).id
	check(server.model.grid_info(id).owner=="a","server-owned identity")
	edit("q","put cube 1250 0 0 0 0")
	check(server.model.grid_info(id+1).id!=key,"touching blocks stay separate")
	edit("q","grid_name %d Stolen"%id,false)
	edit("q","grid_enabled %d false"%id,false)
	edit("p","grid_name %d Garage"%id)
	edit("p","grid_enabled %d false"%id)
	edit("q","take %d"%id,false)
	edit("q","remove %d"%id,false)
	edit("q","put cube 1200 50 0 0 %d"%id,false)
	edit("p","put cube 1200 50 0 0 %d"%id)
	check(server.model.grid_info(id+2).id==key,"explicit attachment")
	check(server.model.grid_info(id+2).grid_name=="Garage" and not server.model.grid_info(id+2).enabled,"new parts inherit settings")
	edit("q","copy %d"%id)
	edit("q","put copy 1400 0 0 0 0")
	check(server.model.grid_info(id+3).owner=="b" and server.model.grid_info(id+3).id!=key,"copy isolates owner and id")
	check(server.model.grid_info(id+3).grid_name=="" and server.model.grid_info(id+3).enabled,"copy gets fresh settings")
	var replica := Model.new()
	replica.load_frame(host.frames.q)
	check(replica.grid_info(id)==server.model.grid_info(id),"network frame")
	edit("p","take %d"%id)
	check(host.frames.q.held.is_empty(),"held rows private")
	var old := server.model.snapshot()
	if not boot():
		check(false,"restart failed")
	else:
		check(server.model.snapshot()==old,"world survives restart")
		host._peer_to_session.p = "reconnected"
		server.publish(host,"p","",0,true)
		check(host.frames.p.held.size()==2,"held survives restart and reconnect")
		edit("p","put held 1100 0 0 0 0")
		check(server.model.grid_info(id).id==key,"move keeps id")
		edit("p","take %d"%(id+2))
		edit("p","put held 1000 0 0 0 0")
		check(server.model.grid_info(id+2).id!=key,"subtree gets independent grid")
		edit("p","undo")
		check(server.model.grid_info(id).id==key,"undo preserves root")
		edit("p","put held 1100 50 0 0 %d"%id)
		check(server.model.grid_info(id+2).id==key,"reattach inherits grid")
		check(boot(),"reboot after reattach")
		check(server.model.grid_info(id).owner=="a","durable owner")
		check(server.model.grid_info(id).grid_name=="Garage" and not server.model.grid_info(id).enabled,"durable grid settings")
		edit("q","remove %d"%(id+2),false)
		# Replacing a static site adopts the complete attached subtree.
		var site_root := server.model.get_part(id+1).duplicate()
		var attachment := server.model.get_part(id).duplicate()
		attachment.parent = site_root.id
		var adopted := [site_root,attachment,server.model.get_part(id+2)]
		server.model._rebind_site(adopted,site_root,"b")
		check(not adopted[2].has("grid_name") and not adopted[2].has("grid_enabled"),"adopt defaults")
		check(server.model.get_part(id+2).grid_name=="Garage","undo source retained")
		var migrated := Model.new()
		migrated.serial = server.model.serial
		migrated.grid_serial = server.model.grid_serial
		migrated.rows = adopted
		var store := preload("res://scripts/construction/workshop/workshop_store.gd").new()
		var path := folder.path_join("rebind")
		check(store.open(path,Model.new()) and store.save(migrated),"save rebound site")
		var reopened := Model.new()
		check(store.open(path,reopened) and reopened.grid_info(id+2).enabled,"restart after adoption")
		DirAccess.remove_absolute(store.filename)
		DirAccess.remove_absolute(path)
		var prior := server.model.snapshot()
		var ack: int = host.frames.p.ack
		server.store.filename = folder.path_join("missing/denied")
		server.receive(host,"p","reconnected",{"client_message_sequence":seq+1,
			"rev":prior.rev,"args":["remove",str(id+2)]})
		server.publish(host,"p")
		check(server.failed and host.frames.p.ack==ack,"no ack or replica after failed persistence")
		check(boot() and server.model.snapshot()==prior,"restart restores last committed world")
		var file := FileAccess.open(server.store.filename,FileAccess.WRITE)
		file.store_string("corrupt")
		file.close()
		check(not boot(),"corruption never reseeds")
	finish()


func finish(label := "GRID1_WORKSHOP") -> void:
	DirAccess.remove_absolute(server.store.filename)
	DirAccess.remove_absolute(folder)
	server.free()
	host._service = null
	host.free()
	print(label," ",checks," checks, ",failures," failures")
	quit(int(failures>0))
