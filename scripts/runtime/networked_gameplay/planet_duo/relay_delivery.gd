extends RefCounted

# The gateway keeps the confirmed observer cut until each region has returned
# its public delta. Bound the number of speculative publications in flight.
const Catalog = preload("res://scripts/runtime/networked_gameplay/planet_duo/relay_catalog.gd")
const Routes = preload("res://scripts/runtime/networked_gameplay/planet_duo/visibility_routes.gd")
const Stream = preload("res://scripts/runtime/networked_gameplay/planet_duo/visibility_stream.gd")
const MAX_PENDING := 3
var catalog := Catalog.new()
var cuts := {}
var groups := {}
var copies := {}


func begin(game, frames: Dictionary, recipients: Dictionary) -> void:
	var tick: int = game.router.ticks
	var origins := {}
	var sessions := {}
	for p in recipients:
		origins[p] = frames[p].pos
		sessions[p] = game.peers[p]
	var changes := catalog.changes(game.stock, game.players, game.round_id, game.space)
	cuts[tick] = {"sent":Time.get_ticks_msec(), "origins":origins, "sessions":sessions, "recipients":recipients, "answers":{}}
	for region in game.servers:
		game.send_to(region, {"sample":{"tick":tick, "layout":frames.P1.layout,
			"origins":origins, "changes":changes[region]}})


func reply(game, region: String, message: Dictionary) -> void:
	var tick: int = message.get("tick", -1)
	if region not in game.servers or not cuts.has(tick) or cuts[tick].answers.has(region):
		return game.fail("unexpected regional publication")
	var cut: Dictionary = cuts[tick]
	cut.answers[region] = message.groups
	if cut.answers.size() != game.servers.size():
		return
	# Every sender uses the same reliable ordered link. Never pair a new
	# item snapshot with an old inventory or with a different login.
	if cuts.keys().front() != tick:
		return game.fail("regional publication order")
	cuts.erase(tick)
	var shared := {}
	for dest in game.servers:
		shared[dest] = {}
	for source in game.servers:
		var current: Dictionary = groups.get_or_add(source, {})
		var delta: Dictionary = cut.answers[source]
		for key in delta:
			if delta[key] == null:
				current.erase(key)
			else:
				current[key] = delta[key]
		var routed := Routes.distribute(current.values(), cut.origins, source)
		if routed.has("error"):
			return game.fail(routed.error)
		for p in routed.clients:
			var visible: Dictionary = cut.recipients[p].visible
			for id in routed.clients[p]:
				if visible.has(id):
					return game.fail("duplicate regional object")
				visible[id] = routed.clients[p][id]
	for p in cut.recipients:
		if game.peers.get(p) != cut.sessions[p]:
			continue
		var packet: Dictionary = cut.recipients[p]
		var target: String = packet.own.owner
		for id in packet.visible:
			var row: Dictionary = packet.visible[id]
			if row.get("publisher",row.owner) == target:
				continue
			var previous: Dictionary = shared[target].get(id, {})
			if previous.is_empty() or _rank(row.lod) > _rank(previous.lod):
				shared[target][id] = row
		game.send_visible(p, packet.own, packet.visible)
	for dest in game.servers:
		if not copies.has(dest):
			copies[dest] = Stream.new()
		var packet: Dictionary = copies[dest].publish(shared[dest])
		game.send_to(dest, {"replicas":packet, "tick":tick})


static func _rank(lod: String) -> int:
	return ["far", "mid", "near"].find(lod)
