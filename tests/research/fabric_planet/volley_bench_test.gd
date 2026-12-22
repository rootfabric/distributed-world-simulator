extends SceneTree
## Independent ENet peers, one authority, one tick barrier per trial.
const RangeScene = preload("res://scripts/research/fabric_planet/layers_range.tscn")
const Pattern = preload("res://scripts/research/fabric_planet/volley_pattern.gd")
const MAX_PLAYERS := 16
var server := ENetMultiplayerPeer.new()
var clients: Array[ENetMultiplayerPeer] = []
var scene
var seq := 0
var errors := 0


func _initialize() -> void:
	call_deferred("run")


func check(ok: bool,label: String) -> void:
	if not ok:
		print("FAIL ",label)
		errors += 1


func connect_players() -> bool:
	server.set_bind_ip("127.0.0.1")
	if server.create_server(0,MAX_PLAYERS)!=OK:
		return false
	var port := server.host.get_local_port()
	for i in MAX_PLAYERS:
		var peer := ENetMultiplayerPeer.new()
		if peer.create_client("127.0.0.1",port)!=OK:
			return false
		clients.append(peer)
	for i in 3000:
		server.poll()
		var ready := 0
		for peer in clients:
			peer.poll()
			ready += int(peer.get_connection_status()==MultiplayerPeer.CONNECTION_CONNECTED)
		if ready==MAX_PLAYERS and server.host.get_peers().size()==MAX_PLAYERS:
			print("ENET connected ",ready," loopback 127.0.0.1")
			return true
		OS.delay_msec(1)
	return false


func collect(count: int,pattern: String,tool: int) -> Array:
	seq += 1
	var received := {}
	for i in range(count-1,-1,-1):
		var peer := clients[i]
		var aim := Pattern.aim(i,count,pattern)
		var packet := PackedInt32Array([seq,i,roundi(aim.x*1000),roundi(aim.y*1000),tool])
		peer.set_target_peer(1)
		if peer.put_packet(packet.to_byte_array())!=OK:
			return []
	for i in 3000:
		for peer in clients:
			peer.poll()
		server.poll()
		while server.get_available_packet_count():
			var sender := server.get_packet_peer()
			var data := server.get_packet().to_int32_array()
			if data.size()!=5 or data[0]!=seq or data[1]<0 or data[1]>=count or data[4]!=tool:
				return []
			var slot := data[1]
			if received.has(slot) or sender!=clients[slot].get_unique_id():
				return []
			received[slot] = Vector3(data[2]/1000.0,data[3]/1000.0,0.30)
		if received.size()==count:
			var commands := []
			for slot in count:
				commands.append(received[slot])
			return commands
		OS.delay_msec(1)
	return []


func trial(count: int,pattern: String,tool: int,warm := false) -> void:
	scene._reset()
	scene._select(tool)
	var rig = scene.world
	var initial: float = rig.total()
	var commands := collect(count,pattern,tool)
	check(commands.size()==count,"delivery")
	for point in commands:
		check(scene.flights.launch(point,Vector3.FORWARD,scene.WEIGHT[scene._ammo()],scene.speed,tool==6),"launch")
	var costs := []
	var events := []
	for i in 100:
		var prior: int = rig.shots
		var start := Time.get_ticks_usec()
		scene._physics_process(1.0/60)
		var us := Time.get_ticks_usec()-start
		if rig.shots!=prior:
			costs.append(us)
			events.append([i,rig.shots-prior])
		if not scene.flights.active:
			break
		await physics_frame
	check(rig.shots+scene.flights.misses==count,"complete")
	check(absf(rig.accounted()-initial)<0.00001,"mass")
	var state := []
	var bakes := 0
	var tiles := 0
	for panel in rig.panels:
		bakes += panel.bakes
		tiles += panel.rebuilt
		var geometry := []
		for p in panel.patches:
			geometry.append(hash(p.faces))
		state.append([panel.hits,panel.lost,roundi(panel.peak*1e6),roundi(panel.mass()*1e6),
			hash(geometry),hash(panel.work),hash(panel.fractures)])
	if not warm:
		print("VOLLEY ",JSON.stringify({"name":pattern+str(tool+1)+"x"+str(count),"clients":count,
			"us":costs,"events":events,"miss":scene.flights.misses,"bakes":bakes,"tiles":tiles,
			"state":state,"debris":rig.debris.active.size(),"transfer":rig.touched}))


func run() -> void:
	if not connect_players():
		print("FAIL ENET")
		quit(1)
		return
	scene = RangeScene.instantiate()
	root.add_child(scene)
	scene.set_physics_process(false)
	await physics_frame
	await trial(4,"near",1,true)
	for count in [1,2,4,8,16]:
		await trial(count,"center",1)
		await trial(count,"near",1)
	for tool in [1,2,6]:
		await trial(8,"spread",tool)
		if tool!=1:
			await trial(8,"center",tool)
	await trial(16,"spread",6)
	for peer in clients:
		peer.close()
	server.close()
	scene.queue_free()
	await process_frame
	await process_frame
	print("VOLLEY_BENCH errors ",errors)
	quit(int(errors>0))
