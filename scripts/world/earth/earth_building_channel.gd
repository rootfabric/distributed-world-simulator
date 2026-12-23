extends RefCounted
## Private ordered channel. No blocking read/write or unbounded input queue on
## either simulation thread. Only one projection can be in flight until ACK.
const LIMIT := 16 * 1024 * 1024
const SLICE := 128 * 1024
var socket: StreamPeerTCP
var failed := false
var _in := PackedByteArray()
var _out := PackedByteArray()
var _size := 0
var _offset := 0
var _queue: Array[PackedByteArray] = []
var _bytes := 0


func attach(peer: StreamPeerTCP) -> void:
	socket = peer
	socket.set_no_delay(true)


func send(message: Dictionary) -> void:
	if failed:
		return
	var data := var_to_bytes(message)
	if data.is_empty() or _bytes+data.size()>LIMIT or _queue.size()>=256:
		failed = true
		return
	var header := PackedByteArray()
	header.resize(4)
	header.encode_u32(0,data.size())
	header.append_array(data)
	_queue.append(header)
	_bytes += header.size()


func poll() -> void:
	if failed:
		return
	socket.poll()
	if socket.get_status()!=StreamPeerTCP.STATUS_CONNECTED:
		failed = true
		return
	var left := SLICE
	while left>0:
		if _out.is_empty():
			if _queue.is_empty():
				return
			_out = _queue.pop_front()
			_offset = 0
		var n := mini(left,_out.size()-_offset)
		var result := socket.put_partial_data(_out.slice(_offset,_offset+n))
		if result[0]!=OK:
			failed = true
			return
		var sent := int(result[1])
		_offset += sent
		_bytes -= sent
		left -= sent
		if _offset==_out.size():
			_out = PackedByteArray()
		if sent<n:
			return


func receive() -> Dictionary:
	if failed:
		return {}
	var available := mini(SLICE,socket.get_available_bytes())
	if available>0:
		var data := socket.get_partial_data(available)
		if data[0]!=OK:
			failed = true
			return {}
		_in.append_array(data[1])
	if _size==0 and _in.size()>=4:
		_size = _in.decode_u32(0)
		if _size<=0 or _size>LIMIT:
			failed = true
			return {}
	if not _size or _in.size()<4+_size:
		return {}
	var message = bytes_to_var(_in.slice(4,_size+4))
	_in = _in.slice(_size+4)
	_size = 0
	if not message is Dictionary or not message.has("op"):
		failed = true
		return {}
	return message
