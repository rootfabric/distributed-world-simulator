extends RefCounted

# Read-only telemetry runs alongside ENet. There is no injector, game peer or
# subscription state. Do not serialize arbitrary runtime objects or secrets.
const ROLE_GATEWAY := "gateway"
const LIMIT := 32
var peer: PacketPeerUDP
var prefix := ""
var next_poll := 0
var crossings := 0
var events := []
var durations := []
var owners := {}
var event_id := 0
var commands := 0
var received := 0
var pending := {}
var links := {}
var recent := []


func open(role: String) -> void:
	var token := OS.get_environment("DWS_MONITOR_TOKEN")
	if token.is_empty():
		return
	var socket := PacketPeerUDP.new()
	if socket.bind(0, "127.0.0.1") != OK:
		return
	var path := OS.get_environment("DWS_DUO_OUT").path_join(role + ".port")
	var marker := FileAccess.open(path, FileAccess.WRITE)
	if marker == null:
		socket.close()
		return
	marker.store_string(str(socket.get_local_port()))
	marker.close()
	prefix = "DWS1 " + token + " "
	peer = socket


func note(kind: String, who := "", detail := "", region := "", duration := 0) -> void:
	event_id += 1
	events.push_front([event_id, int(Time.get_unix_time_from_system()), kind, who, detail, region, duration])
	if events.size() > LIMIT:
		events.pop_back()


func _size(bag: Dictionary) -> int:
	return bag.count + bag.materials.size() + bag.bundles.size()


# Called only after the gateway has verified the warm reply. A shadow can
# exist for less than a polling interval, so keep a bounded transfer history.
func confirm_copy(player: String, route: Dictionary) -> void:
	var key: String = route.owner + route.target
	links[key] = links.get(key, 0) + 1
	pending[player] = {"id":player, "source":route.owner, "target":route.target,
		"bag":_size(route.state.inventory), "epoch":route.state.epoch,
		"ts":int(Time.get_unix_time_from_system())}


func record(line: String) -> void:
	if peer == null:
		return
	var words := line.split(" ")
	match words[0]:
		"PIVOT":
			crossings += 1
			var elapsed := int(words[5])
			durations.push_front(elapsed)
			if durations.size() > 100:
				durations.pop_back()
			var copy: Dictionary = pending.get(words[1], {})
			if not copy.is_empty():
				pending.erase(words[1])
				copy.ms = elapsed
				recent.push_front(copy)
				if recent.size() > LIMIT:
					recent.pop_back()
			note("move", words[1], copy.get("source", owners.get(words[1], "A")), words[2], elapsed)
			owners[words[1]] = words[2]
		"ASSEMBLY", "WORK":
			if words[5] == "true" and words[6] == "false":
				note(words[2], words[1], words[3], words[4])
		"LAUNCH", "DOCK", "WIN", "RESET":
			note(words[0].to_lower())
		"CELL":
			note("cell", words[1], words[3], words[5])


func poll(runtime, now: int) -> void:
	if peer == null or now < next_poll:
		return
	next_poll = now + 20
	for i in mini(4, peer.get_available_packet_count()):
		var request := peer.get_packet()
		if request.size() != prefix.length() + 16 or peer.get_packet_ip() != "127.0.0.1":
			continue
		var text := request.get_string_from_ascii()
		if not text.begins_with(prefix):
			continue
		var reply := {"nonce":text.right(16), "role":runtime.role, "ready":runtime.ready,
			"uptime":now, "pid":OS.get_process_id()}
		if runtime.ready:
			if runtime.role == ROLE_GATEWAY:
				if runtime.router.published.size() == runtime.players.size():
					reply.world = snapshot(runtime)
			else:
				reply.merge(region_snapshot(runtime.worker.slots))
				var remote := {}
				for copy in runtime.projections.values():
					var sender: String = copy.state.get("publisher", copy.state.owner)
					remote[sender] = remote.get(sender, 0) + 1
				reply.visibility = {"incoming":runtime.projections.size(), "sources":remote,
					"indexed":runtime.publisher.index.locations.size(), "tick":runtime.publisher.last_tick}
		var port := peer.get_packet_port()
		peer.set_dest_address("127.0.0.1",port)
		peer.put_packet(JSON.stringify(reply).to_utf8_buffer())


func region_snapshot(slots: Dictionary) -> Dictionary:
	var result := {"active":0, "shadow":0, "frozen":0, "carried":0,
		"commands":commands, "received":received, "actors":[]}
	for slot in slots.values():
		var state: Dictionary = slot.state
		var count := _size(state.inventory)
		result[slot.phase] += 1
		if slot.phase == "active":
			result.carried += count
		result.actors.append({"id":state.id, "phase":slot.phase, "epoch":state.epoch,
			"bag":count, "x":snappedf(state.pos.x,0.01), "z":snappedf(state.pos.y,0.01)})
	return result


func snapshot(game) -> Dictionary:
	# A single gateway cut counts disconnected bags once and ignores migration
	# shadows. Worker telemetry is a separate, asynchronous health check.
	var world: Dictionary = game.router.published
	var ship: float = world.P1.ship_x
	var stock = game.stock
	var regions := {}
	for id in game.servers:
		regions[id] = {"players":0, "bags":0, "loose":0, "cells":0, "parts":0}
	var roster := []
	for p in game.players:
		var state: Dictionary = world[p]
		var bag: Dictionary = stock.bags[p]
		var cargo: String = stock.cargo_for(p)
		var count: int = stock.bag_count(p)
		var connected: bool = game.peers.has(p)
		regions[state.owner].players += int(connected)
		regions[state.owner].bags += count
		if cargo != "HELD":
			regions["C" if cargo == "SECURED" else "A"].cells += 1
		roster.append({"id":p,"server":state.owner,"online":connected,
			"x":snappedf(state.pos.x,0.01),"z":snappedf(state.pos.y,0.01),
			"bag":count,"scrap":bag.scrap.size(),"kits":bag.kit.size(),"cargo":cargo,
			"moves":state.epoch-1})
	var objects := []
	for category in ["loose","parts"]:
		var store: Dictionary = stock.walls if category == "parts" else stock.loose
		for row in stock.projections(store,ship):
			var server: String = "C" if row.deck else game.space.owner(row.pos,world.P1.layout)
			regions[server][category] += 1
			objects.append([row.id,row.kind,snappedf(row.pos.x,0.01),snappedf(row.pos.y,0.01),
				server,row.get("plan",{}).get("turn",0)])
	var summary := {"regions":regions, "players":roster, "objects":objects, "phase":game.phase,
		"ship":snappedf(ship,0.01), "heading":game.Map.heading(world.P1.layout),
		"round":game.round_id,"tick":game.router.ticks,"moves":crossings,
		"durations":durations,"events":events,
		"projections":{"current":pending.values(),"recent":recent,"links":links}}
	if game.has_method("fabric_snapshot"):
		summary.fabric = game.fabric_snapshot()
	return summary
