extends "res://scripts/runtime/networked_gameplay/planet_duo/tour_client.gd"

# Both clients start on A. P2 initially cannot see P1's construction site.
# Only the input source and observations differ from the regular ferry game.
var issued := {}
var arrived := false


func _spawn_position(p: String) -> Vector2:
	return Vector2(-11.4, 1.9) if p == "P2" else super._spawn_position(p)


func _pilot_controls(s: Dictionary, mate: Dictionary, msg: Dictionary) -> Dictionary:
	if role == "P2" and s.seq < 70:
		return {"axis":Vector2.ZERO}
	if role == "P1" and s.change < 3:
		if issued.has(s.change):
			return {"axis":Vector2.ZERO}
		issued[s.change] = true
		return {"axis":Vector2.ZERO, "action":"craft" if s.change == 2 else "handle"}
	if role == "P2" and s.phase == "FLIGHT" and s.change < 2 and s.ship_x > (3 if s.change == 0 else 10):
		if not issued.has(s.change):
			issued[s.change] = true
			return {"axis":Vector2.ZERO, "action":"handle"}
	return super._pilot_controls(s, mate, msg)


func _publish() -> void:
	super._publish()
	var ship_x: float = router.published.P1.ship_x
	var objects := {}
	for store in [stock.loose,stock.walls]:
		for row in stock.projections(store,ship_x):
			objects["item/%d" % row.id] = [row.kind, row.pos.x, row.pos.y, row.deck]
	print("TRUTH ", JSON.stringify({"tick":router.ticks, "x":ship_x, "items":objects}))


func _receive(peer: String, msg: Dictionary) -> void:
	if role in PLAYERS and msg.has("own"):
		print("WIRE ", JSON.stringify(msg))
	super._receive(peer, msg)
	if role in servers and msg.has("replicas"):
		var copies := {}
		for id in projections:
			var ghost: Dictionary = projections[id]
			if not ghost.metadata.read_only or ghost.state.get("publisher") == role or worker.slots.has(id):
				return fail("invalid server copy")
			copies[id] = ghost.state
		print("READ ", JSON.stringify({"tick":msg.tick,"states":copies}))
	if role in PLAYERS and not arrived and seen.has(role):
		var s: Dictionary = seen[role]
		if s.free_away and s.pos.x >= 25.8:
			if s.change != (10 if role == "P1" else 2) or not s.placed.is_empty():
				return fail("construction or pickup result")
			arrived = true
			print("OBJECTS_DOCK ", role, " ", replica.inbound.sequence)
