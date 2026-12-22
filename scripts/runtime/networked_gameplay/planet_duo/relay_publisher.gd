extends RefCounted

# Regional projection publisher. No workshop, actor commands or write authority.
const Index = preload("res://scripts/runtime/networked_gameplay/planet_duo/visibility_index.gd")
const Map = preload("res://scripts/runtime/networked_gameplay/planet_duo/relay_space.gd")
const Routes = preload("res://scripts/runtime/networked_gameplay/planet_duo/visibility_routes.gd")
var index := Index.new()
var attached := {}
var previous := {}
var last_tick := 0
var last_x := INF


func _place(row: Dictionary, x: float, tick: int, ranges: Dictionary) -> void:
	var state := row.duplicate()
	state.owner = "gateway"
	state.epoch = 1
	state.seq = tick
	state.pos = row.anchor + Vector2(x if row.deck else 0.0, 0)
	index.upsert(state, row.kind, ranges.get(row.kind, -1.0))


func sample(region: String, request: Dictionary, ranges: Dictionary) -> Dictionary:
	var tick: int = request.tick
	if tick <= last_tick:
		return {"error":"old publication"}
	last_tick = tick
	var x := Map.ship(request.layout)
	for id in request.changes:
		var row = request.changes[id]
		if row == null:
			attached.erase(id)
			index.remove(id)
			continue
		if row.id != id or row.publisher != region or row.deck != (region == "C"):
			return {"error":"wrong publisher"}
		if row.deck:
			attached[id] = row
		_place(row, x, tick, ranges)
	if region == "C" and x != last_x:
		last_x = x
		for row in attached.values():
			_place(row, x, tick, ranges)
		index.upsert({"id":"ferry", "owner":"gateway", "publisher":"C", "epoch":1,
			"seq":tick, "pos":Vector2(x,0)}, "ship", ranges.get("ship",-1.0))
	# Membership and data can change independently. An empty reply confirms
	# the cut without resending stationary objects or the list of subscribers.
	var current := {}
	var changed := {}
	for group in Routes.collect(index, request.origins):
		var key: String = group.state.id + "/" + group.state.lod
		current[key] = group
		if group != previous.get(key):
			changed[key] = group
	for key in previous:
		if not current.has(key):
			changed[key] = null
	previous = current
	return {"tick":tick, "groups":changed}
