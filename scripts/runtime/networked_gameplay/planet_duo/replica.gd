extends RefCounted

const Regions = preload("res://scripts/runtime/networked_gameplay/planet_duo/regions.gd")
const Stream = preload("res://scripts/runtime/networked_gameplay/planet_duo/visibility_stream.gd")
var inbound := Stream.new()
var space = Regions
var seen := {}
var progress_ms := {}
var reported_epoch := {}


func unpack(packet: Dictionary, player: String) -> Dictionary:
	if packet.size() != 2 or not packet.get("own") is Dictionary or packet.own.get("id") != player:
		return {}
	if not packet.get("view") is Dictionary or inbound.receive(packet.view) != "" or inbound.visible.has(player):
		return {}
	var states := inbound.visible.duplicate()
	states[player] = packet.own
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
