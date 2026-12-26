extends "res://tests/characters/test_avatar_grip_graph.gd"

const Regional = preload("res://scripts/runtime/networked_gameplay/m4/earth_regional_graph.gd")
const Store = preload("res://scripts/world/earth/earth_regional_store.gd")
const Client = preload("res://scripts/runtime/networked_gameplay/m3/m3_graphical_client_runtime.gd")
const Utils = preload("res://scripts/network/contracts/network_contract_utils.gd")


class Outbox:
	var failed := false
	var messages := []
	func send(packet: Dictionary) -> void:
		messages.append(bytes_to_var(var_to_bytes(packet)))


class Host:
	var _outpost = null
	var _p1b_item_pending := {}
	var _r3c2_postcommit_pending := {}
	var _peer_to_player := {}
	var _peer_to_session := {"peer":"session"}
	var denied := 0
	var strikes := 0
	func _timber_busy(_peer):
		denied += 1
	func _earth_strike(_peer,_session,_packet):
		strikes += 1
	const RealtimeChannelPolicy := {"ITEM": "ITEM"}
	var views := []
	func _send_on_channel(_peer,kind,view,_channel,_delivery):
		if kind == "EARTH_GRAPH":
			views.append(view)


class Link:
	var role: String
	var host
	var items = preload("res://scripts/runtime/networked_gameplay/m4/earth_regional_items.gd").new()
	var graph := Regional.new()
	var generations := {"a":0,"b":1}
	var departing := {}
	var bindings := {}
	var wire := Outbox.new()
	func _match(actor, token):
		return bindings.get(actor,{}).get("token") == token
	func _live(_actor):
		return true
	func owns(actor):
		return (generations[actor]%2==0)==(role=="B")


class Boundary:
	var sent := {}
	func create_frame_for_peer(_id,_channel,_schema,payload,_delivery):
		sent = payload
		return {"success":Utils.canonicalize(payload).success}
	func send_to_peer(_id,_frame):
		return {"success":true}
	func flush_outbound(_limit,_peer):
		return {"success":true}


func _initialize() -> void:
	OS.set_environment("DWS_EARTH_MVP","1")
	_run.call_deferred()


func _run() -> void:
	_check(Regional.same_checkpoint_value({"slots":[1.0]}, {"slots":[1]}), "JSON integral slot")
	_check(not Regional.same_checkpoint_value({"slots":[1.5]}, {"slots":[1]}), "fractional mismatch")
	_check(not Regional.same_checkpoint_value({"slots":[2]}, {"slots":[1]}), "different slot")
	var client := Client.new()
	client.outside = Client.Outside.new()
	client._boundary = Boundary.new()
	client.outside._boundary = Boundary.new()
	for exterior in [false,true]:
		client.exterior = exterior
		client.owner_epoch = 1 if exterior else 2
		_check(client._send_on_channel("ITEM_COMMAND",{"ownership_epoch":1},"ITEM","RELIABLE_ORDERED",false),"canonical DTO")
		var selected = client.outside if exterior else client
		_check(selected._boundary.sent.get("m3_epoch")==client.owner_epoch,"correct connection")
	client.outside.free()
	client.outside = null
	client.free()
	_check(graph.setup("authority/border",1,{"playable_sandbox":true,"grip_fixtures":true}).success,"setup")
	for actor in ["a","b"]:
		graph.ensure_player(actor)
	_act("a","item.pickup",{"item_id":LAMP})
	var folder := OS.get_user_data_dir().path_join("region-test-"+str(OS.get_process_id())+"-"+str(Time.get_ticks_usec()))
	DirAccess.make_dir_recursive_absolute(folder)
	for role in ["A","B"]:
		var link := Link.new()
		link.role = role
		link.items.role = role
		link.items.space = link.items.Space.new()
		var shard = link.graph
		shard.link = link
		shard.role = role
		shard.graph = graph
		shard.root = folder
		_check(shard.save(true),"first save")
		var first := Store.latest(folder,role)
		var actor := "a" if role=="B" else "b"
		_check(first.inventories.keys()==[actor],"no peer inventory")
		_check(first.items.has(LAMP)==(role=="B"),"unique carried lamp")
		_check(shard.restore(first),"recover same revision")
		_check(shard.save(true) and Store.latest(folder,role).serial==2,"rotate")
		var file := FileAccess.open(folder.path_join("state-0.bin"),FileAccess.WRITE)
		file.store_32(Store.MAGIC)
		file.close()
		_check(Store.latest(folder,role)==first,"torn write")
		_check(Store.latest(folder,"B" if role=="A" else "A").is_empty(),"foreign role")
		for i in 2:
			DirAccess.remove_absolute(folder.path_join("state-%d.bin"%i))
		shard.close()
		link.items.space.free()
	_station_pair(folder,false)
	_station_pair(folder,true)
	_pair(folder)
	_ground(folder)
	DirAccess.remove_absolute(folder)
	print("REGIONAL_GRAPH failures=",failures)
	quit(int(failures>0))


func _ground(folder: String) -> void:
	const Terrain = preload("res://scripts/world/earth/earth_regional_terrain.gd")
	var a := Terrain.new()
	var b := Terrain.new()
	var client := Terrain.new()
	var path := folder.path_join("soil")
	_check(b.start(path,"B") and a.start(path,"A"),"two writable page stores")
	var stale := b.join_frames()
	var row := {"transport_session_id":"test","position":{"x":-6,"y":0,"z":24},"orientation_yaw":0}
	var first := a.dig("a",row,-1.2,1)
	_check(first.get("origin_region")=="A" and b.revision==0,"A edit before projection")
	_check(client.receive(first),"direct A edit")
	for packet in stale:
		_check(client.receive(packet),"stale window accepted")
	_check(client.revision==1 and client.checksum==a.checksum,"preserve outstanding edits")
	row.position.z = 16
	var second := b.dig("b",row,-1.2,1)
	_check(second.get("origin_region")=="B","independent B edit")
	_check(b.receive(first) and not b.receive(first),"deduplicate outside edit")
	_check(client.receive(second) and a.receive(second),"concurrent cuts")
	_check(client.revision==2 and a.checksum==b.checksum and a.checksum==client.checksum,"convergent mesh")
	var reload := Terrain.new()
	_check(reload.start(path,"B") and reload.revision==2,"load both page roots")
	_check(reload.focus([a.map.point(-6,0,20)])=="changed" and reload.checksum==client.checksum,"cold projection")
	for store in [a.store,b.store]:
		_check(DirAccess.get_files_at(store.root).size()==1,"only one owned page")
		for name in DirAccess.get_files_at(store.root):
			DirAccess.remove_absolute(store.root.path_join(name))
		DirAccess.remove_absolute(store.root)


func _node(role: String,folder: String) -> Link:
	var link := Link.new()
	link.role = role
	link.host = Host.new()
	link.items.role = role
	link.items.space = link.items.Space.new()
	link.items.regions = link
	var r = link.graph
	r.link = link
	r.host = link.host
	r.role = role
	r.other = "B" if role=="A" else "A"
	r.graph = Graph.new()
	r.root = folder.path_join(role)
	DirAccess.make_dir_recursive_absolute(r.root)
	_check(r.graph.setup("authority/border",1,{"playable_sandbox":true,"grip_fixtures":true}).success,"native setup")
	for actor in ["a","b"]:
		r.graph.ensure_player(actor)
	return link


func _mutation(link: Link,actor: String,op: String,kind: String,payload: Dictionary,cross := false) -> Dictionary:
	var r = link.graph
	r.pending = {"actor":actor,"op":op,"remote":cross}
	r.capture(r.pending)
	var answer: Dictionary = r.graph.execute(actor,1,op,kind,payload,CONTEXT)
	_check(answer.success,"accepted "+op+" "+answer.error_code)
	_check(r.committed(op),"write "+op)
	return link.wire.messages.pop_front()


# Only B connects to the spatial worker. Both regional publishers must
# nevertheless send the same complete station after an A-side command.
func _station_pair(folder: String, legacy: bool) -> void:
	const Service = preload("res://scripts/runtime/networked_gameplay/networked_gameplay_service_p2.gd")
	var a := _node("A",folder)
	var b := _node("B",folder)
	for link in [a,b]:
		OS.set_environment("DWS_M3_PAIR_ROLE",link.role)
		if link == b:
			OS.set_environment("DWS_SPATIAL_PORT","12345")
		else:
			OS.unset_environment("DWS_SPATIAL_PORT")
		if legacy and link == a:
			# Old A checkpoints had grip items but no station rows.
			OS.unset_environment("DWS_M3_PAIR_ROLE")
		var service := Service.new()
		_check(service.setup("authority/border",1,0,{"playable_sandbox":true,
			"grip_fixtures":true,"product_seam_enabled":true}).success,"regional service")
		link.graph.graph = service._canonical_multiplayer_items
		for actor in ["a","b"]:
			link.graph.graph.ensure_player(actor)
		link.host._peer_to_player = {"client":"a"}
		_check(link.graph.save(true),"save region")
		var image := Store.latest(link.graph.root,link.role)
		if legacy:
			image.erase("station_replica")
		_check(link.graph.restore(image),"recover region")
	OS.unset_environment("DWS_SPATIAL_PORT")
	OS.unset_environment("DWS_M3_PAIR_ROLE")
	var initial: Dictionary = b.graph.graph.create_snapshot()
	_check(initial.containers.size()==4,"all station chests present on B")
	var change := _mutation(a,"b","op/slot","inventory.select_hotbar",{"selected_hotbar_index":1})
	b.graph.accept(change)
	var views: Array = a.host.views + b.host.views
	_check(views.size()==1,"one full view per command")
	_check(a.host.views.is_empty()==legacy,"only historical A defers publication")
	var published: Dictionary = views[0].snapshot
	_check(published.containers==initial.containers,"A preserves chests and their slots")
	_check(published.items==initial.items,"A preserves every station and world item")
	_check(published==b.graph.graph.create_snapshot(),"same committed graph on both regions")
	for link in [a,b]:
		for name in DirAccess.get_files_at(link.graph.root):
			DirAccess.remove_absolute(link.graph.root.path_join(name))
		DirAccess.remove_absolute(link.graph.root)
		link.graph.close()
		link.items.close()
		link.items.space.free()


func _timber_reservation(a: Link, b: Link) -> void:
	var packet := {"m3_epoch":1,"tool":"gather"}
	for link in [a,b]:
		link.bindings["b"] = {"session":"session","token":"pair"}
	_check(not b.graph.may_harvest("b"), "mirror has no harvesting authority")
	_check(not b.graph.reserve_timber("peer","session","b",{"m3_epoch":0}), "reject old epoch")
	_check(b.graph.reserve_timber("peer","session","b",packet), "reserve wood")
	var request: Dictionary = b.wire.messages.pop_front()
	request.timber_token = "wrong"
	a.graph.accept(request)
	b.graph.accept(a.wire.messages.pop_front())
	a.graph.accept(b.wire.messages.pop_front())
	_check(b.host.denied==1 and b.host.strikes==0 and a.graph.loan.is_empty(), "reject mismatched pair")
	for expire in [true,false]:
		_check(b.graph.reserve_timber("peer","session","b",packet), "reserve on B")
		a.graph.accept(b.wire.messages.pop_front())
		_check(a.graph.pinned("b"), "pin on A before mutation")
		var grant: Dictionary = a.wire.messages.pop_front()
		if expire:
			b.graph.pending.until = -1
		b.graph.accept(grant)
		b.graph.accept(grant)
		a.graph.accept(b.wire.messages.pop_front())
		_check(not a.graph.pinned("b") and not b.graph.may_harvest("b"), "release after callback")
		_check(b.host.strikes == (0 if expire else 1), "late or duplicate grant ignored")
	for link in [a,b]:
		link.bindings.clear()


func _pair(folder: String) -> void:
	var a := _node("A",folder)
	var b := _node("B",folder)
	_timber_reservation(a,b)
	var first := _mutation(b,"a","op/1","item.pickup",{"item_id":LAMP})
	var second := _mutation(a,"b","op/2","inventory.select_hotbar",{"selected_hotbar_index":8})
	a.graph.accept(first)
	a.graph.accept(first)
	b.graph.accept(second)
	_check(a.graph.clock=={"A":1,"B":1} and b.graph.clock==a.graph.clock,"concurrent clocks and duplicate")
	_check(a.graph.graph.create_snapshot()==b.graph.graph.create_snapshot(),"concurrent disjoint inventories")
	var request := {"kind":"reserve","operation":"op/3","actor":"b","item":"","target_epoch":0}
	a.graph.accept(request)
	_check(not a.wire.messages.pop_front().ok,"stale recipient")
	request.target_epoch = 1
	a.graph.accept(request)
	_check(a.wire.messages.pop_front().ok and a.graph.pinned("b"),"reserved recipient")
	var third := _mutation(b,"a","op/3","grip.give",GIVE,true)
	a.graph.accept(third)
	a.graph.accept(third)
	_check(not a.graph.pinned("b") and a.graph.graph.earth_hand_ids("b")==[LAMP],"single handoff")
	_check(a.graph.graph.create_snapshot()==b.graph.graph.create_snapshot(),"equal graphs after handoff")
	for link in [a,b]:
		var shard = link.graph
		var image := Store.latest(shard.root,link.role)
		_check(image.items.has(LAMP)==(link.role=="A"),"one durable owner after handoff")
		_check(shard.graph.validate_durable_state(shard.graph.export_durable_state()).success,"M6 replay")
		for name in DirAccess.get_files_at(shard.root):
			DirAccess.remove_absolute(shard.root.path_join(name))
		DirAccess.remove_absolute(shard.root)
		shard.close()
		link.items.close()
		link.items.space.free()
