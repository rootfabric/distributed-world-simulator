extends RefCounted

# One instance per recipient and per transport session. The V2 port provides
# RELIABLE_ORDERED delivery and rejects frames from a previous session.
const Index = preload("res://scripts/runtime/networked_gameplay/planet_duo/visibility_index.gd")
const SCHEMA := "planet_duo.visibility.v2"
var sequence := 0
var visible := {}
var generations := {}


func publish(rows: Dictionary) -> Dictionary:
	sequence += 1
	var events := []
	for id in visible:
		if not rows.has(id):
			events.append({"op":"LEAVE", "id":id, "generation":generations[id]})
			generations.erase(id)
	for id in rows:
		var row: Dictionary = rows[id]
		var op := "ENTER"
		if visible.has(id):
			var old: Dictionary = visible[id]
			if old == row:
				continue
			op = "UPDATE"
			if old.epoch != row.epoch or old.owner != row.owner:
				op = "REBIND"
			elif old.lod != row.lod:
				op = "LOD_CHANGE"
		else:
			generations[id] = sequence
		events.append({"op":op, "id":id, "generation":generations[id], "state":row})
	visible = rows.duplicate(true)
	return {"schema":SCHEMA, "sequence":sequence, "events":events}


# Apply atomically. A late update cannot create a replica or revive an old
# generation. No tombstone table grows with the number of departed entities.
func receive(packet: Dictionary) -> String:
	if packet.get("schema") != SCHEMA or packet.get("sequence") != sequence + 1 or not packet.get("events") is Array:
		return "visibility frame"
	var next := visible.duplicate()
	var active := generations.duplicate()
	var touched := {}
	for event in packet.events:
		if not event is Dictionary or not event.get("id") is String or not event.get("generation") is int:
			return "visibility event"
		var id: String = event.id
		if touched.has(id) or id.is_empty():
			return "visibility duplicate"
		touched[id] = true
		var op: String = event.get("op", "")
		if op == "ENTER":
			if active.has(id) or event.generation != packet.sequence:
				return "visibility enter"
			active[id] = event.generation
		elif active.get(id) != event.generation:
			return "visibility stale"
		elif op == "LEAVE":
			if event.size() != 3:
				return "visibility removal payload"
			active.erase(id)
			next.erase(id)
			continue
		elif op not in ["UPDATE", "LOD_CHANGE", "REBIND"]:
			return "visibility op"
		if event.size() != 4 or not event.get("state") is Dictionary:
			return "visibility state"
		var s: Dictionary = event.state
		if not Index.LIMITS.has(s.get("kind")) or not _public_fields(s):
			return "visibility fields"
		if s.get("id") != id or not s.get("epoch") is int or not s.get("seq") is int or not s.get("owner") is String:
			return "visibility identity"
		if not s.get("pos") is Vector2 or not s.pos.is_finite() or s.get("lod") not in ["near","mid","far"]:
			return "visibility pose"
		if next.has(id):
			var old: Dictionary = next[id]
			if s.epoch < old.epoch or (s.epoch == old.epoch and (s.seq < old.seq or s.owner != old.owner)):
				return "visibility revision"
			if s.epoch == old.epoch and s.seq == old.seq and s.kind == "building":
				for field in ["depot","joint","chest","room","bricks","house"]:
					if s.get(field) != old.get(field):
						return "visibility revision"
			if (op == "REBIND") != (s.epoch != old.epoch):
				return "visibility binding"
			if op != "REBIND" and (op == "LOD_CHANGE") != (s.lod != old.lod):
				return "visibility lod"
		next[id] = s
	visible = next
	generations = active
	sequence = packet.sequence
	return ""


static func _public_fields(s: Dictionary) -> bool:
	if s.kind == "fixture":
		if s.get("owner") not in ["A","D","E","F"] or not s.get("value") is int: return false
		if s.get("id") == "plant/machine": return s.size() == 9 and s.get("running") is bool
		return s.size() == 8 and s.get("id") in ["plant/hall","plant/door","plant/generator","plant/lamp","plant/bin"]
	if s.kind in ["crate", "building", "ship", "container"]:
		var regional: bool = s.kind == "crate" and s.get("owner") in ["A","E"] and s.get("publisher") == s.owner
		if not s.get("id") is String or (not regional and (s.get("owner") != "gateway" or s.get("publisher") not in ["A","B","C"])):
			return false
		if s.kind == "ship":
			return s.id == "ferry" and s.publisher == "C" and s.size() == 8
		if not s.get("deck") is bool or (not regional and s.deck != (s.publisher == "C")):
			return false
		if s.kind == "container":
			return s.id.begins_with("container/") and s.size() == 9
		if not s.id.begins_with("item/") or not s.id.trim_prefix("item/").is_valid_int() or not s.get("order") is int:
			return false
		if s.kind == "crate":
			return s.get("model") in ["kit","scrap"] and s.size() == 11
		if not s.has("cell"):
			return s.get("model") == "wall" and s.size() == 11
		if s.get("model") not in ["floor","roof","wall","window","door"] or not s.cell is Vector2i:
			return false
		if not s.get("turn") is int or s.turn < 0 or s.turn > 3:
			return false
	for field in s:
		if field in ["kind", "id", "owner", "epoch", "seq", "lod", "pos"]:
			continue
		if s.kind == "player" and field == "towing" and s[field] is bool and s.has("chest_held"):
			continue
		if s.kind == "player" and field == "chest_held" and s[field] is int and s[field] >= 0:
			continue
		if s.kind == "player" and field in Index.PUBLIC_POSE:
			continue
		if s.kind == "building" and field in ["depot","joint","chest","room","bricks","house"] and Index.valid_extra(field, s):
			continue
		if s.kind in ["crate", "building", "ship", "container"] and field in Index.PUBLIC_OBJECT:
			continue
		if s.kind == "beacon" and field == "lit":
			continue
		return false
	return true
