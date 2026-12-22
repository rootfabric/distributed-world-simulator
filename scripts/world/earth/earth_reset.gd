extends RefCounted
## A request is valid for a single connection, counter and named reset.
const Operator = preload("earth_probe.gd")
const SCOPES := ["buildings","voxels","all"]
const HELP := "reset buildings   —   восстановить строения\nreset voxels   —   восстановить рельеф всей Земли\nreset all   —   восстановить строения и рельеф"
var _session := ""
var _serial := 0
var _last_ms := -1000


static func proof(actor: String, session: String, serial: int, scope: String) -> String:
	var key := OS.get_environment(Operator.KEY)
	if actor != Operator.ADMIN or key.length() != 64 or scope not in SCOPES:
		return ""
	var data := "earth.reset/v1/%s/%s/%d/%s" % [session,actor,serial,scope]
	return Crypto.new().hmac_digest(HashingContext.HASH_SHA256,key.to_utf8_buffer(),data.to_utf8_buffer()).hex_encode()


func authorize(actor: String, session: String, payload: Dictionary) -> String:
	var scope = payload.get("scope")
	var serial = payload.get("serial")
	if typeof(scope) != TYPE_STRING or typeof(serial) not in [TYPE_INT,TYPE_FLOAT]:
		return "INVALID"
	if not is_finite(serial) or serial < 1 or serial > 2147483647 or serial != int(serial):
		return "INVALID"
	var expected := proof(actor,session,int(serial),scope)
	if expected.is_empty() or payload.get("proof") != expected:
		return "DENIED"
	if session == _session and serial <= _serial:
		return "STALE"
	_session = session
	_serial = int(serial)
	var now := Time.get_ticks_msec()
	if now - _last_ms < 700:
		return "BUSY"
	_last_ms = now
	return ""


static func describe(packet: Dictionary) -> String:
	match packet.get("error",""):
		"BUSY": return "Сервер занят. Повторите сброс через секунду."
		"STORE": return "Не удалось сохранить резервную копию. Сброс отменён."
		"": pass
		_: return "Сервер отклонил запрос сброса."
	match packet.scope:
		"voxels": return "Рельеф Земли восстановлен. Повреждения зданий сохранены."
		"buildings": return "Строения восстановлены. Существующие подкопы влияют на опору."
	return "Строения и рельеф восстановлены. Инвентарь сохранён."
