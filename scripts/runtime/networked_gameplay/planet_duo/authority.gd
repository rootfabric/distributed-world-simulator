extends RefCounted

# Deterministic region simulation. No transport, clocks, nodes or rendering.
const Regions = preload("res://scripts/runtime/networked_gameplay/planet_duo/regions.gd")
var space = Regions
var role: String
var slots := {}
var retired := {}


func _init(id: String) -> void:
	role = id


func execute(m: Dictionary) -> Dictionary:
	var p: String = m.p
	var slot: Dictionary = slots.get(p, {})
	var s: Dictionary = slot.get("state", {})
	var phase: String = slot.get("phase", "empty")
	var response := {"p": p, "event": m.op, "epoch": m.epoch}
	match m.op:
		"spawn", "warm":
			if phase != "empty" or space.owner(m.state.pos, m.state.layout) != role:
				return {"error": "occupied or outside region"}
			if m.state.id != p or m.epoch != m.state.epoch or m.epoch <= retired.get(p, 0):
				return {"error": "invalid incoming player"}
			var expected: Dictionary = space.frame(m.state.pos, m.state.layout)
			for key in expected:
				if m.state.get(key) != expected[key]:
					return {"error": "invalid local coordinates"}
			s = m.state.duplicate(true)
			phase = "active" if m.op == "spawn" else "shadow"
			response.checksum = hash(s)
		"step":
			if phase != "active" or s.epoch != m.epoch or m.seq != s.seq + 1:
				return {"error": "stale write"}
			if m.layout < s.layout or not m.axis.is_finite():
				return {"error": "stale map or invalid motion"}
			s.layout = m.layout
			s.seq = m.seq
			s.pos = space.integrate(s.pos, m.axis, m.layout)
			s.merge(space.frame(s.pos, s.layout), true)
			if m.has("inventory"):
				s.inventory = m.inventory.duplicate(true)
			if space.owner(s.pos, s.layout) != role:
				phase = "frozen"
			if m.get("compact", false) and phase == "active":
				# The full ordered item manifest still traverses every seam.
				response.state = s.duplicate()
				response.state.erase("inventory")
				response.inventory_hash = hash(s.inventory)
			else:
				response.state = s.duplicate(true)
		"retire":
			if phase != "frozen" or s.epoch != m.epoch:
				return {"error": "retire"}
			retired[p] = s.epoch
			slots.erase(p)
			return response
		"activate":
			if phase != "shadow" or s.epoch + 1 != m.epoch:
				return {"error": "activate"}
			s.epoch += 1
			phase = "active"
			response.state = s.duplicate(true)
		_:
			return {"error": "unknown command"}
	slots[p] = {"phase": phase, "state": s}
	return response
