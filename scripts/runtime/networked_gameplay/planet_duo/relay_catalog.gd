extends RefCounted

# Canonical writes remain in the workshop. Publish only committed changes,
# expressed in the stationary shore frame or in the ferry's local frame.
const Map = preload("res://scripts/runtime/networked_gameplay/planet_duo/relay_space.gd")
var version := -1
var records := {}


func changes(stock: RefCounted, players: Array, round_id: int, space: RefCounted) -> Dictionary:
	var delta := {"A":{}, "B":{}, "C":{}}
	if version == stock.public_revision:
		return delta
	version = stock.public_revision
	var current := {}
	for store in [stock.loose, stock.walls]:
		for row in stock.projections(store, 0.0):
			var id := "item/%d" % row.id
			# Resolve stationary objects with both berths clear.
			var publisher: String = "C" if row.deck else space.owner(row.pos, Map.TRAVEL / 2)
			var item := {"id":id, "publisher":publisher, "anchor":row.pos, "deck":row.deck,
				"kind":"building" if is_same(store, stock.walls) else "crate",
				"model":row.kind, "order":store[row.id].order}
			if row.has("plan"):
				item.cell = row.plan.cell
				item.turn = row.plan.turn
			for extra in ["depot","joint","chest","room","bricks","house"]:
				if row.has(extra):
					item[extra] = row[extra].duplicate()
			current[id] = item
	# The two lanes have one visible container shell per occupied socket.
	# Neither player identity nor item manifests belong to these shared rows.
	for player in players:
		var stage: String = stock.cargo_for(player)
		if stage == "HELD":
			continue
		var lane := Map.lane(player)
		var deck := stage == "SECURED"
		var west := (stage == "SOURCE") == (round_id % 2 == 1)
		var socket := "rack" if deck else ("west" if west else "east")
		var id := "container/%s/%d" % [socket, int(lane)]
		var x := 0.79 * (1 if round_id % 2 else -1) if deck else (-9.78 if west else 27.78)
		current[id] = {"id":id, "publisher":"C" if deck else "A", "anchor":Vector2(x,lane),
			"deck":deck, "kind":"container"}
	for id in records:
		var old: Dictionary = records[id]
		if not current.has(id) or current[id].publisher != old.publisher:
			delta[old.publisher][id] = null
	for id in current:
		if current[id] != records.get(id):
			delta[current[id].publisher][id] = current[id]
	records = current
	return delta
