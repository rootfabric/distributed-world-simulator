extends RefCounted

const Regions = preload("res://scripts/runtime/networked_gameplay/planet_duo/regions.gd")
const Stream = preload("res://scripts/runtime/networked_gameplay/planet_duo/visibility_stream.gd")
var inbound := Stream.new()
var space = Regions
var seen := {}
var progress_ms := {}
var reported_epoch := {}


static func nearest(states: Dictionary, player: String) -> String:
	var result := ""
	var distance := INF
	for id in states:
		if id == player or not states[id].get("online", true):
			continue
		var gap: float = states[player].pos.distance_squared_to(states[id].pos)
		if gap < distance or (gap == distance and id < result):
			distance = gap
			result = id
	return result


func unpack(packet: Dictionary, player: String) -> Dictionary:
	if packet.size() != 2 or not packet.get("own") is Dictionary or packet.own.get("id") != player:
		return {}
	var mine: Dictionary = packet.own.duplicate()
	var objects := mine.has("cargo")
	if objects and (mine.has("placed") or mine.has("loose") or mine.has("containers") or mine.has("fixtures") or mine.has("ship_x") or mine.has("ship_visible")):
		return {}
	if not packet.get("view") is Dictionary or inbound.receive(packet.view) != "" or inbound.visible.has(player):
		return {}
	var states := {}
	if objects:
		mine.placed = []
		mine.loose = []
		mine.containers = {}
		mine.fixtures = {}
		mine.ship_visible = inbound.visible.has("ferry")
		mine.ship_x = inbound.visible.ferry.pos.x if mine.ship_visible else 0.0
	for row in inbound.visible.values():
		if row.kind == "player":
			states[row.id] = row
		elif not objects:
			return {}
		elif row.kind == "fixture":
			mine.fixtures[row.id] = row
		elif row.kind == "container":
			mine.containers[row.id] = row
		elif row.kind in ["building", "crate"]:
			var item := {"id":int(row.id.get_file()), "kind":row.model, "pos":row.pos, "deck":row.deck,
				"order":row.order}
			if row.has("cell"):
				item.plan = {"cell":row.cell, "deck":row.deck, "piece":row.model, "turn":row.turn}
			if row.kind == "building":
				for extra in ["depot","joint","chest","room","bricks","house"]:
					if row.has(extra):
						item[extra] = row[extra].duplicate()
				mine.placed.append(item)
			else:
				mine.loose.append(item)
	if objects:
		mine.placed.sort_custom(func(a,b): return a.order < b.order)
		mine.loose.sort_custom(func(a,b): return a.order < b.order)
	states[player] = mine
	return states


# Full rate clients require every step. Sampled bot streams can skip steps,
# but never move faster than the intervening simulation ticks permit.
func accept(states: Dictionary, now: int, sampled: bool = false) -> String:
	for p in states:
		var s: Dictionary = states[p]
		var prev: Dictionary = seen.get(p, s)
		var gap: int = s.seq - prev.seq
		var epochs: int = s.epoch - prev.epoch
		if s.id != p or gap < 0 or (not sampled and gap > 1) or s.layout < prev.layout:
			return "snapshot sequence"
		if not s.pos.is_finite() or s.pos.distance_to(prev.pos) > gap * Regions.SPEED * Regions.STEP + 0.00001:
			return "snapshot jump"
		var frame: Dictionary = space.frame(s.pos, s.layout)
		for key in frame:
			if key == "ship_x" and s.has("cargo"):
				# The ferry has its own stream and may be outside this view.
				continue
			if s.get(key) != frame[key]:
				return "snapshot frame"
		if s.owner != space.owner(s.pos, s.layout) or epochs < 0 or epochs > gap:
			return "snapshot epoch"
		if epochs <= 1 and epochs != int(s.owner != prev.owner):
			return "snapshot route"
		if not sampled and reported_epoch.get(p) != s.epoch:
			reported_epoch[p] = s.epoch
			print("SEEN ", p, " ", s.owner, " ", s.epoch, " ", s.seq, " ", s.pos)
			if seen.has(p):
				print("GAP ", p, " ", s.epoch, " ", now - progress_ms[p])
		if not seen.has(p) or gap > 0:
			progress_ms[p] = now
	seen = states
	return ""
