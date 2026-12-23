extends "earth_physics_worker.gd"
## Each region steps its load test in a private physics world. Gameplay never
## waits for this clock. Only seam transfers carry exact transforms and spin.
const Seam = preload("res://scripts/runtime/networked_gameplay/user1/user1_product_seam_gameplay_service.gd")
var role := OS.get_environment("DWS_WORKER_REGION")
var loose := preload("earth_loose_bodies.gd").new()
var ground := preload("earth_terrain_collider.gd").new()
var space := Node3D.new()
var eyes := {}
var pages := []


func _setup_world() -> void:
	Engine.max_physics_steps_per_frame = 1
	root.add_child(space)
	root.add_child(ground)
	ground.setup(true)
	soil.rebuilt.connect(func(updated): ground.rebuild(updated,soil.tiles))
	print("EARTH_CUBE_OWNER ",role," pid=",OS.get_process_id())


func crosses(p: Vector3) -> bool:
	var distance := Seam.range_distance(p.x,p.z)
	return distance>.12 if role=="B" else distance<-.12


func send(kind: String,data: Dictionary) -> void:
	if kind=="loose":
		print("[cubes] ",role," outgoing=",data.rows.size())
	wire.send({"op":kind,"data":data})


func observers() -> Dictionary:
	return eyes


func page(peer: String,packet: Dictionary,reliable: bool) -> bool:
	pages.append([peer,packet.duplicate(),reliable])
	return true


func _command(msg: Dictionary) -> void:
	match msg.op:
		"context":
			eyes = msg.eyes
			for packet in msg.get("terrain",[]):
				if not soil.receive(packet):
					wire.failed = true
					return
			if msg.has("supports"):
				area.station.sync(msg.mask)
				_supports(msg.supports)
			wire.send({"op":"seen"})
		"launch":
			if msg.generation!=loose.generation or msg.first!=loose.next_batch*loose.COUNT:
				wire.failed = true
				return
			loose.next_batch += 1
			loose.launch(self,msg.first,msg.pos,msg.yaw,msg.mode,msg.pitch)
		"batch","clear","loose":
			loose.accept(self,msg.op,msg.data)
			if msg.op=="loose":
				print("[cubes] ",role," incoming=",msg.data.rows.size()," total received=",loose.received)
		"ack":
			loose.can_publish = true
		_:
			wire.failed = true


func _physics_process(_delta: float) -> bool:
	if not authenticated:
		_connect_peer()
		return false
	wire.poll()
	for n in 16:
		var msg := wire.receive()
		if msg.is_empty():
			break
		_command(msg)
		if msg.op=="launch" or wire.failed:
			break
	if wire.failed:
		return true
	var points := []
	loose.step(self,points)
	ground.focus_bodies(points,soil)
	if not pages.is_empty():
		wire.send({"op":"pages","pages":pages})
		pages.clear()
		loose.can_publish = false
	wire.poll()
	return wire.failed


func _process(_delta: float) -> bool:
	if authenticated and meter.tick(Time.get_ticks_usec(),Engine.get_physics_frames()):
		send("meter",{"solver":meter.sample,"loose":loose.bodies.size(),
			"batches":loose.publications,"packets":loose.packets,"publish_us":loose.publish_us})
	return false
