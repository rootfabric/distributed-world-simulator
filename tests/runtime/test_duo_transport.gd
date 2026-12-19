extends SceneTree

const Link = preload("res://scripts/runtime/networked_gameplay/planet_duo/transport.gd")
const CLIENTS := 104
const BATCH := 3

var server := Link.new()
var clients := []
var assertions := 0
var failures := 0


func _init() -> void:
	var port := Link.Port.new()
	_check(port.get_descriptor().max_peers == 32, "V2 default")
	_check(not port.configure_server_capacity(0).success, "reject empty capacity")
	_check(not port.configure_server_capacity(129).success, "reject excess capacity")
	var probe := PacketPeerUDP.new()
	if probe.bind(0, "127.0.0.1") != OK:
		quit(1)
		return
	var number := probe.get_local_port()
	probe.close()
	_check(server.open(true, number, CLIENTS), "listener")
	_check(not server.open(true, number, CLIENTS), "reject duplicate bind")
	_check(not server.send("absent", {}), "reject unknown route")
	_check(not server._port.configure_server_capacity(1).success, "capacity frozen after bind")
	for i in CLIENTS:
		var client := Link.new()
		clients.append(client)
		_check(client.open(false, number, CLIENTS), "client open")
	var sent := {}
	var echoed := {}
	var received := {}
	var begin := Time.get_ticks_msec()
	while failures == 0 and Time.get_ticks_msec() - begin < 15000:
		for i in CLIENTS:
			var client = clients[i]
			for e in client.poll():
				match e.type:
					"connected":
						_check(not sent.has(i), "single client connect")
						for n in BATCH:
							_check(client.send(e.peer, _message(i, n)), "send")
						sent[i] = true
					"data":
						var n: int = received.get(i, 0)
						_check(n < BATCH and _equal(e.data, _message(i, n)), "ordered echo to correct client")
						received[i] = n + 1
					_:
						_check(false, "unexpected client event %s" % [e])
		for e in server.poll():
			match e.type:
				"connected":
					_check(not echoed.has(e.peer), "distinct server route")
					echoed[e.peer] = 0
				"data":
					var n: int = echoed.get(e.peer, -1)
					_check(n >= 0 and n < BATCH and _equal(e.data, _message(e.data.id, n)), "ordered server input")
					_check(server.send(e.peer, e.data), "echo")
					echoed[e.peer] = n + 1
				_:
					_check(false, "unexpected server event %s" % [e])
		if received.values().count(BATCH) == CLIENTS:
			break
		OS.delay_msec(1)
	_check(echoed.values().count(BATCH) == CLIENTS, "all inputs")
	_check(received.values().count(BATCH) == CLIENTS, "all echoes")
	print("Duo link %d clients x %d echoes in %d ms" % [CLIENTS, BATCH, Time.get_ticks_msec() - begin])
	clients[0].close()
	var disconnected := ""
	begin = Time.get_ticks_msec()
	while disconnected.is_empty() and Time.get_ticks_msec() - begin < 3000:
		for e in server.poll():
			if e.type == "disconnected":
				disconnected = e.peer
		OS.delay_msec(1)
	_check(echoed.has(disconnected) and not server.send(disconnected, {}), "disconnected route fenced")
	for client in clients:
		client.close()
	server.close()
	print("Duo transport: %d assertions, %d failures" % [assertions, failures])
	quit(0 if not failures else 1)


func _message(id: int, n: int) -> Dictionary:
	return {"id": id, "n": n, "states": [{"z": Vector2(1.0/3.0, -1.0e-14), "a": 9007199254740993}]}


func _equal(actual: Dictionary, expected: Dictionary) -> bool:
	return actual == expected and hash(actual) == hash(expected) and typeof(actual.states[0].a) == TYPE_INT


func _check(ok: bool, message: String) -> void:
	assertions += 1
	if not ok:
		print("FAIL ", message)
		failures += 1
