extends RefCounted

# Planet Duo's ordered, loopback-only link. V2 supplies session identity,
# physical channel binding, envelope validation and disconnect events.
const Port = preload("res://scripts/network/transports/v2/enet_multi_peer_transport_port.gd")
const Frame = preload("res://scripts/network/transports/v2/protocol_frame_v2.gd")
const SCHEMA := "planet_simulator.planet_duo.variant.v1"
const SERVER := "peer/duo/gateway"

var _port
var _sessions := {}
var _outgoing := {}
var _incoming := {}


func open(is_gateway: bool, port: int, capacity: int) -> bool:
	if _port != null or port < 1 or port > 65535:
		return false
	var endpoint := {
		"transport": "ENET", "host": "127.0.0.1", "port": port,
		"channel": "CONTROL", "secure": false,
	}
	var link := Port.new()
	if is_gateway:
		if not link.configure_server_capacity(capacity).success:
			return false
		if not link.start_server(endpoint).success:
			return false
	else:
		var session := "transport-session/duo/%d-%d" % [OS.get_process_id(), get_instance_id()]
		if not link.connect_client(endpoint, SERVER, session, "route/duo/gateway", 1).success:
			return false
	_port = link
	return true


func send(peer: String, data: Dictionary) -> bool:
	if not _sessions.has(peer):
		return false
	var seq: int = _outgoing[peer] + 1
	# A plain JSON round-trip changes int to float, drops Vector2 and can
	# reorder keys. Preserve the exact Variant bytes inside a JSON-safe DTO.
	var bytes := var_to_bytes(data)
	var body := {}
	if bytes.size() > 512:
		# A batch can contain many repetitive player records. Compress just
		# the body, leaving the V2 envelope and integrity checks untouched.
		body["size_bytes"] = bytes.size()
		bytes = bytes.compress(FileAccess.COMPRESSION_FASTLZ)
	body["body"] = Marshalls.raw_to_base64(bytes)
	var frame := Frame.create("frame/duo/%d" % seq, _sessions[peer], seq,
		"CONTROL", "RELIABLE_ORDERED", SCHEMA,
		body)
	var result: Dictionary = _port.send_to_peer(peer, frame)
	if not result.success:
		printerr("SEND_ERROR ", result.get("error_code"))
		return false
	_outgoing[peer] = seq
	return true


func poll() -> Array:
	var result := []
	if _port == null:
		return result
	for event in _port.poll_events(4096):
		var peer: String = event.peer_id
		match event.event_type:
			"LISTENER_STARTED":
				continue
			"PEER_CONNECTED":
				if _sessions.has(peer):
					result.append(_error(peer, "UNEXPECTED_SESSION_CHANGE"))
					continue
				_sessions[peer] = event.session_id
				_outgoing[peer] = 0
				_incoming[peer] = 0
				result.append({"type": "connected", "peer": peer, "data": {}})
			"PEER_DISCONNECTED":
				_sessions.erase(peer)
				_outgoing.erase(peer)
				_incoming.erase(peer)
				result.append({"type": "disconnected", "peer": peer, "data": {}})
			"MESSAGE_RECEIVED":
				result.append(_receive(peer, event.frame))
			_:
				result.append(_error(peer, event.error_code))
	return result


func _receive(peer: String, frame: Dictionary) -> Dictionary:
	if _sessions.get(peer) != frame.session_id or int(frame.sequence) != _incoming[peer] + 1:
		return _error(peer, "SESSION_OR_SEQUENCE_MISMATCH")
	if frame.payload_schema != SCHEMA or frame.channel != "CONTROL" or frame.delivery_mode != "RELIABLE_ORDERED":
		return _error(peer, "INVALID_DUO_FRAME")
	var body = frame.payload.get("body")
	if not body is String or body.is_empty():
		return _error(peer, "INVALID_DUO_BODY")
	# The object-enabling variant decoder is deliberately never used.
	var bytes := Marshalls.base64_to_raw(body)
	if frame.payload.has("size_bytes"):
		var size := int(frame.payload.size_bytes)
		if size <= 512 or size > Port.MAX_PACKET_BYTES:
			return _error(peer, "INVALID_BATCH_SIZE")
		bytes = bytes.decompress(size, FileAccess.COMPRESSION_FASTLZ)
		if bytes.size() != size:
			return _error(peer, "TRUNCATED_BATCH")
	var payload = bytes_to_var(bytes)
	if not payload is Dictionary:
		return _error(peer, "INVALID_DUO_PAYLOAD")
	_incoming[peer] = int(frame.sequence)
	return {"type": "data", "peer": peer, "data": payload}


func _error(peer: String, code: String) -> Dictionary:
	return {"type": "error", "peer": peer, "data": {"error_code": code}}


func close() -> void:
	if _port != null:
		_port.stop()
		_port = null
	_sessions.clear()
	_outgoing.clear()
	_incoming.clear()
