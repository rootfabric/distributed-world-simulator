extends "projection.gd"

const Utils = preload("res://scripts/network/contracts/network_contract_utils.gd")
var model := Model.new()
var seen := {}
var store := preload("workshop_store.gd").new()
var failed := false
signal storage_failed


func start(buildings: Node = null, folder := "") -> bool:
	model.library.directory = OS.get_environment("DWS_WORKSHOP_LIBRARY")
	if buildings!=null:
		model.surfaces.bind(buildings)
		buildings.workshop_pick = _pick
		buildings.workshop_strike = _strike
	if not store.open(folder,model):
		return false
	if buildings!=null:
		model.surfaces.replaced.connect(_site_changed)
	apply(model,true)
	return true


func _commit() -> bool:
	if not store.save(model):
		failed = true
		storage_failed.emit()
		return false
	apply(model,true)
	return true


func _site_changed(_site: int) -> void:
	if failed or not model.reconcile_mounts():
		return
	_broadcast()


func _pick(eye: Vector3,ray: Vector3,reach: float) -> Dictionary:
	var hit := model.ray(eye,ray,reach)
	return hit if hit.id>0 else {}


func _strike(hit: Dictionary,joules: float) -> Dictionary:
	if failed:
		return {}
	var event := model.impact(hit,joules,_players(get_parent()))
	_broadcast()
	return event


func _broadcast() -> void:
	if not _commit():
		return
	var host := get_parent()
	for peer in host._peer_to_player:
		publish(host,peer)


func publish(host, peer: String, reason := "", ack := 0, joined := false) -> void:
	if failed:
		return
	var actor: String = host._peer_to_player[peer]
	var frame := model.snapshot()
	frame["note"] = reason
	frame["ack"] = ack
	frame["joined"] = joined
	frame["book"] = model.books.get(actor,[])
	frame["held"] = model.held.get(actor,[])
	frame["plans"] = model.library.list_for(actor).keys()
	frame["library_error"] = model.library.broken.has(actor)
	for packet in preload("snapshot_stream.gd").pages(frame):
		host._send(peer,"WORKSHOP_STATE",packet)


func receive(host, peer: String, session: String, packet: Dictionary) -> void:
	if failed or not host._is_peer_compatible(peer,session) or host._peer_to_session.get(peer)!=session or not host._peer_to_player.has(peer):
		return
	var actor: String = host._peer_to_player[peer]
	var user: Dictionary = host._service.get_player(actor)
	if not user.get("connected",false) or user.get("transport_session_id")!=session:
		return
	var seq = packet.get("client_message_sequence")
	var args = packet.get("args")
	var rev = packet.get("rev")
	if not Utils.is_json_integer(seq) or not Utils.is_json_integer(rev) or not args is Array or not Model.valid(args):
		return
	if seen.get(actor,{}).get("session")==session and seq<=seen[actor].seq:
		return
	seen[actor] = {"session":session,"seq":seq}
	if not host._service.product_mutation_allowed(actor) or (host._kart_server!=null and host._kart_server.driving(session)):
		publish(host,peer,"Сейчас строительство недоступно",seq)
		return
	var players := _players(host)
	var at: Dictionary = user.position
	var before := model.revision
	var note := model.execute(actor,rev,args,Vector3(at.x,at.y,at.z),players)
	if model.revision!=before:
		if not _commit():
			return
		for other in host._peer_to_player:
			if other!=peer:
				publish(host,other)
	publish(host,peer,note,seq)


func _players(host) -> Array:
	var players := []
	for who in host._peer_to_player.values():
		var p: Dictionary = host._service.get_player(who).position
		players.append(Vector3(p.x,p.y,p.z))
	return players
