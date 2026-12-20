extends RefCounted
## Laboratory transport, local computer only. No product ports or account data.
var listener := TCPServer.new()
var peers := {}
var connection
var directions := [0, 0]


static func _packet(stream: StreamPeerTCP) -> PacketPeerStream:
	var peer := PacketPeerStream.new()
	peer.stream_peer = stream
	return peer


func listen(port: int) -> int:
	return listener.listen(port, "127.0.0.1")


func accept(slot: int) -> bool:
	if peers.has(slot) or not listener.is_connection_available():
		return false
	var stream := listener.take_connection()
	stream.set_no_delay(true)
	peers[slot] = _packet(stream)
	return true


func connect_local(port: int) -> int:
	var stream := StreamPeerTCP.new()
	var error := stream.connect_to_host("127.0.0.1", port)
	connection = _packet(stream)
	return error


static func poll(peer: PacketPeerStream) -> bool:
	var stream: StreamPeerTCP = peer.stream_peer
	stream.poll()
	return stream.get_status() in [StreamPeerTCP.STATUS_CONNECTED, StreamPeerTCP.STATUS_CONNECTING]


static func read(peer: PacketPeerStream) -> Dictionary:
	if peer.get_available_packet_count() < 1:
		return {}
	var message = peer.get_var(false)
	return message if message is Dictionary else {}


static func apply_input(game, message: Dictionary, slot: int, direction: Array) -> bool:
	var value = message.get("direction")
	if not value is int or value < -1 or value > 1:
		return false
	direction[slot] = value
	var command = message.get("command", "")
	if command == "":
		return true
	if command not in ["cut", "upgrade", "repair", "bank", "cargo"]:
		return false
	if message.get("revision") != game.last_revision or message.get("epoch") != game.last_lease:
		return false
	return game.command(command, slot).success
