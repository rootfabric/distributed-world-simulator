extends SceneTree

# Deterministic metre-scale process fixture, using the game's actual ordered
# transport. Only the observer's authority knows the movement track, and only
# C owns, advances and publishes the light. One barrier per simulated tick.
const Transport = preload("res://scripts/runtime/networked_gameplay/planet_duo/transport.gd")
const Index = preload("res://scripts/runtime/networked_gameplay/planet_duo/visibility_index.gd")
const Stream = preload("res://scripts/runtime/networked_gameplay/planet_duo/visibility_stream.gd")
const Routes = preload("res://scripts/runtime/networked_gameplay/planet_duo/visibility_routes.gd")
const World = preload("res://scripts/network/gateway/world_descriptor.gd")
const Relation = preload("res://scripts/network/gateway/world_relation.gd")
const Graph = preload("res://scripts/network/gateway/gateway_world_graph_snapshot.gd")
const PLAYERS := ["P1", "P2", "P3"]
const COAST := "world/visibility/coast"
const LIGHT := "world/visibility/light"
const FRAME := "reference-frame/visibility/ground"
const WIDTH := 1500.0
const TRACK := [[1000,5000], [1000,5000], [1499,5000], [1500,5000], [1501,5000],
	[10000,5000], [1000,1001], [1000,25], [1501,25], [5000,1501], [250,5000],
	[50,5000], [51,5000], [251,5000], [1500,1499], [2000,3000], [10000,5000]]
var role: String
var split: bool
var home: String
var link := Transport.new()
var peers := {}
var names := {}
var graph := {}
var routes := Routes.new()
var inbound := Stream.new()
var outbound := {}
var pending := {}
var tick := 0
var bodies := {}
var requested := {}
var beacon := Index.new()
var lit := false
var ghosts := {}
var completed := false
var phase := "join"


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	role = args[0]
	split = args[2] == "split"
	home = "A" if split else "C"
	Engine.max_fps = 240
	if not link.open(role == "gateway", int(args[1]), 8):
		return fail("transport")
	if role == "gateway":
		print("LISTEN")
		graph = _graph()
		var check := Graph.validate(graph)
		if not check.success:
			return fail(str(check))
		for player in PLAYERS:
			outbound[player] = Stream.new()
		if split:
			outbound.A = Stream.new()


func _finalize() -> void:
	link.close()


func fail(reason: String) -> void:
	printerr("LAB_FAIL ", role, " ", tick, " ", reason)
	quit(1)


func _send(dest: String, msg: Dictionary) -> void:
	if not link.send(peers[dest], msg):
		fail("send " + dest)


func _process(_delta: float) -> bool:
	if Time.get_ticks_msec() > 30000:
		fail("timeout " + phase)
		return false
	for e in link.poll():
		match e.type:
			"connected":
				if role != "gateway":
					peers.gateway = e.peer
					_send("gateway", {"hello":role, "key":OS.get_environment("DWS_DUO_KEY")})
			"data":
				if role == "gateway":
					_gateway(e.peer, e.data)
				else:
					_participant(e.data)
			"disconnected":
				if not completed:
					fail("unexpected disconnect")
			_:
				fail("transport event")
	return false


func _graph() -> Dictionary:
	var worlds := []
	var policy := {"read_only":true, "allows_mutation":false}
	for id in [COAST, LIGHT]:
		worlds.append(World.create(id, "region", FRAME, {"kind":"grid_partition", "partition":worlds.size()},
			{"kind":"sphere", "radius":20000.0}, "authority-subject/visibility/" + id.get_file(),
			["entity_states"], policy, ["near","mid","far"], {"neighbor_depth":1},
			{"max_projection_neighbors":1}, 1))
	var edge := Relation.create("world-relation/visibility/coast-light", COAST, LIGHT,
		"NEIGHBOR", {"kind":"seam"}, {"kind":"shared_reference_frame"}, policy, 1)
	return Graph.create("world-graph/visibility/stand", 1, 1, worlds, [edge])


func _step() -> void:
	if tick == TRACK.size():
		completed = true
		print("COMPLETE gateway ", tick)
		quit()
		return
	tick += 1
	phase = "positions"
	_send(home, {"op":"positions", "tick":tick})


func _gateway(peer: String, msg: Dictionary) -> void:
	if not names.has(peer):
		var id: String = msg.get("hello","")
		if phase != "join" or peers.has(id) or id not in PLAYERS + ["C",home] or msg.get("key") != OS.get_environment("DWS_DUO_KEY"):
			return fail("registration")
		names[peer] = id
		peers[id] = peer
		if peers.size() == PLAYERS.size() + 1 + int(split):
			_step()
		return
	var sender: String = names[peer]
	if msg.get("tick") != tick:
		return fail("wrong tick")
	if phase == "positions" and sender == home:
		bodies = msg.bodies
		var origins := {}
		for player in PLAYERS:
			origins[player] = bodies[player].pos
		if not split:
			requested = origins
			_publish(msg.groups)
			return
		# World bounds are conservative. C performs the exact closed-radius test.
		var demand := routes.subscribe(graph, COAST, FRAME, origins, LIGHT, "authority/visibility/light",
			Rect2(-1600, -1600, 3200, 3200))
		if demand.has("error"):
			return fail(demand.error)
		requested = demand.observers
		phase = "source"
		_send("C", {"op":"sample", "tick":tick, "observers":requested})
	elif phase == "source" and sender == "C":
		_publish(msg.groups)
	elif phase == "acks" and pending.has(sender) and msg.get("ack") == true:
		pending.erase(sender)
		if pending.is_empty():
			_step()
	else:
		fail("phase " + phase + " from " + sender)


func _publish(groups: Array) -> void:
	var result := Routes.distribute(groups, requested, "C")
	if result.has("error"):
		return fail(result.error)
	print("UPSTREAM ", tick, " ", JSON.stringify(groups))
	phase = "acks"
	if split:
		pending.A = true
		_send("A", {"op":"projection", "tick":tick, "view":outbound.A.publish(result.copies)})
	var actors := Index.new()
	for p in PLAYERS:
		actors.upsert(bodies[p], "player")
	for p in PLAYERS:
		var rows := actors.query(bodies[p].pos, p)
		rows.merge(result.clients.get(p, {}))
		pending[p] = true
		_send(p, {"tick":tick, "own":bodies[p], "view":outbound[p].publish(rows)})


func _sample(observers: Dictionary) -> Array:
	lit = not lit
	beacon.upsert({"id":"beacon", "pos":Vector2.ZERO, "owner":"C", "seq":tick, "epoch":1,
		"lit":lit, "inventory":"PRIVATE_C"}, "beacon", WIDTH)
	var groups := Routes.collect(beacon, observers)
	print("SOURCE ", tick, " ", int(lit), " ", groups.size())
	return groups


func _participant(msg: Dictionary) -> void:
	var op: String = msg.get("op","client")
	if op == "projection":
		if role != "A" or msg.tick != tick:
			return fail("projection order")
	else:
		if msg.tick != tick + 1:
			return fail("step order")
		tick += 1
	if op == "positions" and role == home:
		var pair: Array = TRACK[tick - 1]
		var origins := {"P1":Vector2(pair[0], 0), "P2":Vector2(pair[1], 0), "P3":Vector2(-10000, 0)}
		var own := {}
		for p in PLAYERS:
			own[p] = {"id":p, "owner":role, "pos":origins[p], "epoch":1, "seq":tick, "layout":0}
		var frame := {"tick":tick, "bodies":own}
		if not split:
			frame.groups = _sample(origins)
		_send("gateway", frame)
	elif op == "sample" and role == "C" and split:
		_send("gateway", {"tick":tick, "groups":_sample(msg.observers)})
	elif op == "projection" or (op == "client" and role in PLAYERS):
		var error := inbound.receive(msg.view)
		if error != "":
			return fail(error)
		if op == "projection":
			ghosts = Routes.replicas(inbound.visible, COAST, tick)
			if ghosts.has("error"):
				return fail(ghosts.error)
			print("GHOST ", tick, " ", JSON.stringify(ghosts))
		elif msg.own.id != role or inbound.visible.has(role):
			return fail("self")
		# Log the actual decoded application message, before any presentation.
		print("RX ", JSON.stringify(msg))
		print("VIEW ", tick, " ", JSON.stringify(inbound.visible))
		_send("gateway", {"tick":tick, "ack":true})
	else:
		return fail("invalid participant operation")
	if tick == TRACK.size() and (op != "positions" or not split):
		completed = true
		# Flush reliable acknowledgements before closing this endpoint.
		print("COMPLETE ", role, " ", tick)
		create_timer(0.3).timeout.connect(quit)
