extends RefCounted
## Isolated owner adapter for the laboratory. Only Construction stores the structure.
const Store = preload("res://scripts/construction/authoritative/construction_construct_store.gd")
const Mutation = preload("res://scripts/construction/item_graph/construction_construct_mutation.gd")
const U = preload("res://scripts/research/fabric_bake0/fabric_bake_contract_utils_v1.gd")
const F = preload("res://scripts/research/fabric_bridge/structures.gd")
const Truss = preload("res://scripts/research/fabric_bridge/truss.gd")
const G := 9.81
const ID := "construct/truss"
var store = Store.new()
var data := {}
var truss
var receipts := {}
var epoch := 1
var active := true


func setup(input: Dictionary) -> Dictionary:
	if not data.is_empty():
		return U.failure("LAB_ALREADY_STARTED")
	var created: Dictionary = store.apply_mutation(Mutation.create(Mutation.OP_CREATE, ID, {}, input.snapshot))
	if not created.success:
		return created
	data = input.duplicate(true)
	return _rebuild()


func _rebuild() -> Dictionary:
	truss = null
	data.snapshot = store.get_snapshot(ID)
	var result := Truss.compile(data.snapshot, data.batch, G)
	if not result.success:
		# The pin-jointed rectangular panel loses its shear constraint when
		# all diagonals are gone. A numerical error alone cannot remove a floor.
		if result.error_code == "TRUSS_UNSTABLE" and _unbraced_panel():
			return U.success({"supported": false})
		return result
	truss = result.details.truss
	return U.success({"supported": true})


func panels() -> Array:
	# Group the diagonals of the laboratory's rectangular panels by geometry.
	# Bond names and endpoint order carry no mechanical information.
	var positions := {}
	for part in data.snapshot.parts:
		var p: Array = part.local_position_m
		positions[part.part_id] = Vector2(p[0], p[1])
	var groups := {}
	for b in data.snapshot.bonds:
		var a: Vector2 = positions[b.part_a_id]
		var z: Vector2 = positions[b.part_b_id]
		if a.x == z.x or a.y == z.y:
			continue
		var interval := Vector2(minf(a.x,z.x), maxf(a.x,z.x))
		if not groups.has(interval):
			groups[interval] = []
		groups[interval].append({"id": b.bond_id, "broken": b.state == "BROKEN",
			"rising": (z.y-a.y)*(z.x-a.x) > 0})
	var keys := groups.keys()
	keys.sort()
	var result := []
	for interval in keys:
		result.append(groups[interval])
	return result


func _unbraced_panel() -> bool:
	for panel in panels():
		if panel.all(func(brace): return brace.broken):
			return true
	return false


func edit(event: String, expected: String, lease: int, action: String, id: String) -> Dictionary:
	if not active or lease != epoch:
		return U.failure("LAB_EPOCH")
	var intent := [expected, lease, action, id]
	if event.is_empty():
		return U.failure("LAB_EVENT")
	if receipts.has(event):
		if receipts[event].intent != intent:
			return U.failure("LAB_EVENT_CONFLICT")
		return U.success({"replay": true, "checksum": receipts[event].checksum})
	if expected != data.snapshot.checksum:
		return U.failure("LAB_STALE")
	if action not in ["break", "repair", "upgrade"]:
		return U.failure("LAB_ACTION")
	var editable := false
	for panel in panels():
		for brace in panel:
			if brace.id == id:
				editable = true
	if not editable:
		return U.failure("LAB_DIAGONAL_REQUIRED")
	var bonds: Array = data.snapshot.bonds.duplicate(true)
	var found := false
	var damaged := false
	for b in bonds:
		if b.bond_id == id:
			found = true
			var previous: Dictionary = b.duplicate(true)
			b.state = "BROKEN" if action == "break" else "INTACT"
			if action == "upgrade":
				# Replacement kit includes a stronger connector. Area alone
				# must not silently increase the strength of an existing joint.
				b.metadata.area_m2 = 200.0e-6
				b.strength_n = 2400.0
			if previous == b:
				return U.failure("LAB_NO_CHANGE")
		damaged = damaged or b.state == "BROKEN"
	if not found:
		return U.failure("LAB_UNKNOWN_BOND")
	var after := F.Snapshot.create(ID, data.snapshot.root_item_instance_id,
		data.snapshot.state_revision + 1, "DAMAGED" if damaged else "OPERATIONAL",
		data.snapshot.parts, bonds, data.snapshot.compiled_facets)
	var updated: Dictionary = store.apply_mutation(Mutation.create(Mutation.OP_UPDATE, ID, data.snapshot, after))
	if not updated.success:
		return updated
	receipts[event] = {"intent": intent, "checksum": after.checksum}
	var rebuilt := _rebuild()
	if not rebuilt.success:
		return rebuilt
	return U.success({"replay": false, "checksum": after.checksum})


func loads(players: Array) -> Dictionary:
	var result := {}
	for player in players:
		if not U.is_non_negative_number(player.kg) or not U.is_finite_number(player.x):
			return U.failure("LAB_LOAD")
		if player.x < 0 or player.x > 2.0 * (data.deck.size() - 1):
			continue
		var split := F.vertical_load(data.deck, player.x, player.kg, G)
		for id in split:
			result[id] = result.get(id, Vector2.ZERO) + split[id]
	return U.success(result)


func settle(players: Array, budget := 8) -> Dictionary:
	if not active:
		return U.failure("LAB_EPOCH")
	var applied := loads(players)
	if not applied.success:
		return applied
	var events := []
	while truss != null:
		var answer: Dictionary = truss.evaluate(data.snapshot.checksum, applied.details)
		if not answer.success:
			return answer
		var d: Dictionary = answer.details
		if d.proposal.is_empty():
			return U.success({"events": events, "supported": true, "response": d})
		if events.size() >= budget:
			return U.failure("LAB_OVERLOAD", {"events": events})
		var result := edit("overload/" + d.source, d.source, epoch, "break", d.proposal)
		if not result.success:
			return result
		events.append({"id": d.proposal, "force_n": d.axial[d.proposal], "source": d.source})
	if not _unbraced_panel():
		return U.failure("LAB_UNAVAILABLE")
	return U.success({"events": events, "supported": false})


func save() -> Dictionary:
	var payload := {"store": store.to_dict(), "batch": data.batch, "deck": data.deck,
		"epoch": epoch, "receipts": receipts}
	return {"payload": payload.duplicate(true), "digest": _digest(payload)}


static func _digest(value: Dictionary) -> String:
	var hash := HashingContext.new()
	hash.start(HashingContext.HASH_SHA256)
	hash.update(var_to_bytes(value))
	return hash.finish().hex_encode()


static func restore(record: Dictionary) -> Dictionary:
	var payload: Dictionary = record.get("payload", {})
	if payload.is_empty() or _digest(payload) != record.get("digest"):
		return U.failure("LAB_CORRUPT")
	var owner = new()
	var loaded: Dictionary = owner.store.load_dict(payload.store)
	if not loaded.success:
		return loaded
	owner.data = {"deck": payload.deck.duplicate(), "batch": payload.batch.duplicate(true)}
	owner.epoch = payload.epoch
	owner.receipts = payload.receipts.duplicate(true)
	var rebuilt: Dictionary = owner._rebuild()
	if not rebuilt.success:
		return rebuilt
	return U.success({"owner": owner})


# Local transfer test only. No claims about distributed fencing.
func transfer() -> Dictionary:
	if not active:
		return U.failure("LAB_EPOCH")
	var next := restore(save())
	if next.success:
		active = false
		next.details.owner.epoch += 1
	return next
