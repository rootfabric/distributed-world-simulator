extends RefCounted
## Session-scoped lighting clock. Values are milliseconds or thousandths of 1x.
const Operator = preload("earth_probe.gd")
var anchor := {"tick": 0, "elapsed": 0.0, "scale": 600.0 if OS.get_environment("DWS_EARTH_DAY_CYCLE") == "1" else 1.0, "revision": 0}
var delivered := {}
var _session := ""
var _serial := 0


static func elapsed(state: Dictionary, tick: int) -> float:
	return float(state.elapsed) + float(maxi(0, tick - int(state.tick))) * float(state.scale) / 60.0


static func proof(actor: String, session: String, serial: int, op: String, value: int) -> String:
	var key := OS.get_environment(Operator.KEY)
	if actor != Operator.ADMIN or key.length() != 64 or session.is_empty():
		return ""
	var data := "earth.sky/v1/%s/%s/%d/%s/%d" % [session, actor, serial, op, value]
	return Crypto.new().hmac_digest(HashingContext.HASH_SHA256, key.to_utf8_buffer(), data.to_utf8_buffer()).hex_encode()


func apply_request(actor: String, session: String, packet: Dictionary, tick: int) -> bool:
	var op = packet.get("op")
	if op not in ["time", "speed"]:
		return false
	for field in ["serial", "value"]:
		var n = packet.get(field)
		if typeof(n) not in [TYPE_INT, TYPE_FLOAT] or not is_finite(n) or absf(n) > 1e14 or n != int(n):
			return false
	var serial := int(packet.serial)
	var value := int(packet.value)
	if serial < 1 or (session == _session and serial <= _serial):
		return false
	if op == "speed" and (value < 0 or value > 18000000):
		return false
	var expected := proof(actor, session, serial, op, value)
	if expected.is_empty() or packet.get("proof") != expected:
		return false
	_session = session
	_serial = serial
	anchor.elapsed = value / 1000.0 if op == "time" else elapsed(anchor, tick)
	anchor.tick = tick
	if op == "speed":
		anchor.scale = value / 1000.0
	anchor.revision += 1
	delivered.clear()
	return true
