extends Node
## Read-only flight stream hosted by the Earth MVP authority. Only loopback
## peers holding this launch's capability may request landscape data.
const Authority = preload("surface_authority.gd")
const Link = preload("surface_link.gd")
var surface: Authority
var active_key := ""
var listener := TCPServer.new()
var peers := {}
var sequence := 0
var token: String
var forest := preload("forest_stream.gd").new()


func _exit_tree() -> void:
	forest.stop()


func _ready() -> void:
	var settings := OS.get_environment("DWS_PLANET_HOST").split(",")
	token = settings[1]
	if listener.listen(int(settings[0]), "127.0.0.1") != OK:
		push_error("Planet preview startup failed")
		set_process(false)


func _configure(key: String) -> bool:
	var profile := Authority.Worker.Layers.earth_overlay(key)
	if surface != null:
		forest.stop()
		forest = preload("forest_stream.gd").new()
		surface.free()
	surface = Authority.new()
	add_child(surface)
	if not surface.setup(profile, "res://artifacts/planet-cache"):
		return false
	get_parent()._logging.planet_source = nearby_trunks
	active_key = key
	print("PLANET_HOST_READY ", key)
	return true


func nearby_trunks(world: Vector3) -> Array:
	return surface.nearby_trunks(world, Time.get_ticks_msec())


func _process(_delta: float) -> void:
	var key: String = get_parent()._earth_soil.map.relief.key
	if active_key != key and not _configure(key):
		push_error("Planet preview profile failed")
		set_process(false)
		return
	var now := Time.get_ticks_msec()
	if listener.is_connection_available() and peers.size() < 4:
		sequence += 1
		peers[str(sequence)] = {"link": Link.new(listener.take_connection()), "until": now + 5000, "ok": false}
	for id in peers.keys():
		var peer: Dictionary = peers[id]
		var link: Link = peer.link
		link.flush()
		for i in 6:
			var msg := link.read()
			if msg.is_empty():
				break
			if not peer.ok:
				peer.ok = msg.get("hello") == token
				if not peer.ok:
					link.failed = true
					break
			elif msg.get("eye") is Vector3 and msg.get("velocity") is Vector3:
				if msg.get("canopy_only",false):
					surface.release(id)
				else:
					surface.landscape(id, msg.eye, msg.velocity, now)
				forest.observe(id,msg.eye,surface)
			elif msg.has("leave"):
				forest.views.erase(id)
				surface.release(id)
			else:
				if surface.acknowledge(id, msg) and peer.has("since"):
					var view: Dictionary = surface.views[id]
					if view.ack.size() == view.wanted.size():
						print("PLANET_ACK ", id, " elapsed_ms=", now - peer.since, " ", surface.stats)
						peer.erase("since")
			peer.until = now + 10000
		if link.failed or now > peer.until:
			surface.release(id)
			peers.erase(id)
			forest.views.erase(id)
	surface.tick(now)
	forest.tick(surface)
	for id in peers:
		var peer: Dictionary = peers[id]
		if peer.ok:
			for i in 3:
				if not peer.link.flush():
					break
				var frame := forest.pull(id) if i == 2 else surface.pull(id)
				if frame.is_empty():
					frame = surface.pull(id) if i == 2 else forest.pull(id)
				if frame.is_empty():
					break
				peer.link.send(frame)
				if frame.has("keys"):
					peer.since = now
					print("PLANET_HOST ", id, " pages=", frame.keys.size(), " ", surface.stats)
