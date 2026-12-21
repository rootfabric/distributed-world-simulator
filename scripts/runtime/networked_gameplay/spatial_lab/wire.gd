extends RefCounted

# Loopback only. Length framing also permits a complete packed cell snapshot.
var socket := StreamPeerTCP.new()

func connect_local() -> bool:
	socket.big_endian = true
	if socket.connect_to_host("127.0.0.1", int(OS.get_environment("LAB_PORT"))) != OK:
		return false
	var limit := Time.get_ticks_msec() + 5000
	while socket.get_status() == StreamPeerTCP.STATUS_CONNECTING and Time.get_ticks_msec() < limit:
		socket.poll()
		OS.delay_msec(1)
	if socket.get_status() != StreamPeerTCP.STATUS_CONNECTED:
		return false
	socket.set_no_delay(true)
	return send({"token": OS.get_environment("LAB_TOKEN"), "pid": OS.get_process_id(),
		"role": OS.get_environment("LAB_ROLE"), "build": Engine.get_version_info().get("hash", "")})

func send(value: Dictionary) -> bool:
	var data := JSON.stringify(value).to_utf8_buffer()
	socket.put_32(data.size())
	return socket.put_data(data) == OK

func receive() -> Dictionary:
	var size := socket.get_32()
	if size <= 0 or size > 16777216:
		return {}
	var data := socket.get_data(size)
	if int(data[0]) != OK:
		return {}
	var value: Variant = JSON.parse_string(data[1].get_string_from_utf8())
	return value if value is Dictionary else {}
