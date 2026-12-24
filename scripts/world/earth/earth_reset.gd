extends RefCounted
## A request is valid for a single connection, counter and named reset.
const Operator = preload("earth_probe.gd")
const GRAVITY := {"hill earth":9.81,"hill moon":1.62,"hill asteroid":0.001,"hill zero":0.0}
const SCOPES := ["buildings","voxels","all","hill","hill 1","hill 2","hill 3","hill 4","hill 5","hill 6","hill earth","hill moon","hill asteroid","hill zero"]
const HELP := "reset hill [1–6]   —   восстановить холм или зал\nreset buildings   —   восстановить строения\nreset voxels   —   восстановить рельеф Земли, кроме холма\nreset all   —   восстановить строения и рельеф, кроме холма"
var _session := ""
var _serial := 0
var _last_ms := -1000


static func is_surface(scope: String) -> bool:
	return scope.begins_with("surface ") and preload("earth_relief.gd").valid(scope.trim_prefix("surface "))


static func proof(actor: String, session: String, serial: int, scope: String, load_test := false, pitch_mrad := 0) -> String:
	var key := OS.get_environment(Operator.KEY)
	var allowed := scope in ["drop","throw","clear"] if load_test else (scope in SCOPES or is_surface(scope))
	if actor != Operator.ADMIN or key.length() != 64 or not allowed:
		return ""
	var domain := "earth.load" if load_test else "earth.reset"
	var data := "%s/v1/%s/%s/%d/%s" % [domain,session,actor,serial,scope]
	if load_test:
		data += "/%d" % pitch_mrad
	return Crypto.new().hmac_digest(HashingContext.HASH_SHA256,key.to_utf8_buffer(),data.to_utf8_buffer()).hex_encode()


func authorize(actor: String, session: String, payload: Dictionary, load_test := false) -> String:
	var scope = payload.get("scope")
	var serial = payload.get("serial")
	if typeof(scope) != TYPE_STRING or typeof(serial) not in [TYPE_INT,TYPE_FLOAT]:
		return "INVALID"
	if not is_finite(serial) or serial < 1 or serial > 2147483647 or serial != int(serial):
		return "INVALID"
	var angle = payload.get("pitch_mrad",0) if load_test else 0
	if typeof(angle) not in [TYPE_FLOAT,TYPE_INT] or not is_finite(angle) or absf(angle)>1550 or angle!=int(angle):
		return "INVALID"
	var expected := proof(actor,session,int(serial),scope,load_test,int(angle))
	if expected.is_empty() or payload.get("proof") != expected:
		return "DENIED"
	if session == _session and serial <= _serial:
		return "STALE"
	_session = session
	_serial = int(serial)
	var now := Time.get_ticks_msec()
	if now - _last_ms < 700 and not (load_test and scope=="clear"):
		return "BUSY"
	_last_ms = now
	return ""


static func describe(packet: Dictionary) -> String:
	match packet.get("error",""):
		"PAD_EDITED": return "На площадке есть раскопки. Выберите мир при запуске."
		"SURFACE_BUSY": return "Верните игроков и объекты на площадку. Для обзора включите F3."
		"OCCUPIED": return "Сброс отменён. Выведите игроков из зоны восстановления."
		"BUSY": return "Сервер занят. Повторите сброс через секунду."
		"STORE": return "Не удалось сохранить резервную копию. Сброс отменён."
		"": pass
		_: return "Сервер отклонил запрос сброса."
	if is_surface(packet.scope):
		return "Новая поверхность  ·  " + packet.scope.trim_prefix("surface ")
	if GRAVITY.has(packet.scope):
		return "Гравитация пород   %.3f м/с²" % GRAVITY[packet.scope]
	if String(packet.scope).begins_with("hill"):
		return "Испытательный участок восстановлен"
	match packet.scope:
		"voxels": return "Рельеф Земли восстановлен. Повреждения зданий сохранены."
		"buildings": return "Строения восстановлены. Существующие подкопы влияют на опору."
	return "Строения и рельеф восстановлены. Инвентарь сохранён."
