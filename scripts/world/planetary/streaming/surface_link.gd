extends RefCounted
## Ordered, length-prefixed Godot Double frames over an established TCP stream.
## The caller owns session authentication and must use a trusted server.
const LIMIT := 24576
var socket: StreamPeerTCP
var incoming := PackedByteArray()
var outgoing := PackedByteArray()
var failed := false


func _init(peer: StreamPeerTCP) -> void:
	socket = peer
	socket.set_no_delay(true)


func flush() -> bool:
	socket.poll()
	if socket.get_status() != StreamPeerTCP.STATUS_CONNECTED:
		failed = true
		return false
	if not outgoing.is_empty():
		var result := socket.put_partial_data(outgoing)
		if result[0] != OK:
			failed = true
			return false
		outgoing = outgoing.slice(result[1])
	return outgoing.is_empty()


func send(frame: Dictionary) -> void:
	if frame.is_empty():
		return
	var bytes := var_to_bytes(frame)
	if not outgoing.is_empty() or bytes.size() > LIMIT:
		failed = true
		return
	outgoing.resize(4)
	outgoing.encode_u32(0, bytes.size())
	outgoing.append_array(bytes)
	flush()


func read() -> Dictionary:
	if failed:
		return {}
	var available := mini(socket.get_available_bytes(), LIMIT + 4 - incoming.size())
	if available > 0:
		var result := socket.get_partial_data(available)
		if result[0] != OK:
			failed = true
			return {}
		incoming.append_array(result[1])
	if incoming.size() < 4:
		return {}
	var length := incoming.decode_u32(0)
	if length < 1 or length > LIMIT:
		failed = true
		return {}
	if incoming.size() < length + 4:
		return {}
	var frame = bytes_to_var(incoming.slice(4, length + 4))
	incoming = incoming.slice(4 + length)
	if not frame is Dictionary:
		failed = true
		return {}
	return frame


# Pump at most one downstream fragment and one receipt per call.
func server_step(server, id: String) -> void:
	var writable := flush()
	var receipt := read()
	if not receipt.is_empty():
		server.acknowledge(id, receipt)
	if writable:
		send(server.pull(id))


func client_step(replica) -> void:
	if not flush():
		return
	var frame := read()
	if not frame.is_empty():
		send(replica.receive(frame))
