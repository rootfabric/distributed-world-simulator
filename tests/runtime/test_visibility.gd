extends SceneTree

const Index = preload("res://scripts/runtime/networked_gameplay/planet_duo/visibility_index.gd")
const Stream = preload("res://scripts/runtime/networked_gameplay/planet_duo/visibility_stream.gd")
const Routes = preload("res://scripts/runtime/networked_gameplay/planet_duo/visibility_routes.gd")
const Replica = preload("res://scripts/runtime/networked_gameplay/planet_duo/replica.gd")
var assertions := 0
var failures := 0


func check(ok: bool, label: String) -> void:
	assertions += 1
	if not ok:
		failures += 1
		printerr("[FAIL] ", label)


func actor(id: String, x: float) -> Dictionary:
	return {"id":id, "owner":"A" if x < 0 or x > 100 else "B", "epoch":1, "seq":1,
		"layout":0, "pos":Vector2(x,0), "ids":[1], "inventory":{"secret":true}, "scrap":99}


func _init() -> void:
	var index := Index.new()
	# A sequence of 10 cm steps can round the last coordinate across the
	# inclusive boundary. Reproduce the real floor withdrawal at tick 148.
	var floor_id := "item/81"
	index.upsert({"id":floor_id,"owner":"gateway","epoch":1,"seq":1,
		"pos":Vector2(-5,-1),"model":"floor"},"building",5.5)
	var edge := Vector2(0.50000000000001,-1)
	check(index.query(edge,"P1").has(floor_id),"building at accumulated boundary")
	check(index.query(Vector2(0.50000001,-1),"P1").is_empty(),"building past radius")
	check(index.query(edge,"P1",5.5).is_empty(),"explicit observer cap remains strict")
	index.remove(floor_id)
	var p := actor("P1", -1)
	var q := actor("P2", 1)
	index.upsert(p, "player")
	index.upsert(q, "player")
	var rows := index.query(p.pos, p.id)
	check(rows.size() == 1 and rows.has(q.id), "exclude self")
	check(not rows.P2.has("inventory") and not rows.P2.has("ids") and not rows.P2.has("scrap"), "allowlist")
	check(index.query(p.pos, p.id, 1.99).is_empty(), "observer cap")
	check(index.query(p.pos, p.id, 2.0).size() == 1, "closed interval")
	check(index.query(p.pos, p.id, 2.0, func(_a,_b): return false).is_empty(), "opaque")
	check(index.query(p.pos, p.id, 2.0, func(_a,_b): return true).size() == 1, "transparent")
	index.upsert(q, "player", 1.5)
	check(index.query(p.pos, p.id).is_empty(), "override withdraws previous cell")
	index.upsert(q, "player", 0.0)
	check(index.query(q.pos,"").size() == 1, "zero radius private")
	index.upsert(q, "unknown")
	check(not index.locations.has(q.id), "unknown profile closed")
	index.upsert(q, "player")
	_protocol(index, p, q)
	_randomized_index()
	print("Visibility: %d assertions, %d failures" % [assertions,failures])
	quit(int(failures > 0))


func _protocol(index: RefCounted, p: Dictionary, q: Dictionary) -> void:
	var tx := Stream.new()
	var rx := Stream.new()
	var first := tx.publish(index.query(p.pos, p.id))
	var leak := first.duplicate(true)
	leak.events[0].state.inventory = {"private":1}
	check(rx.receive(leak) != "" and rx.visible.is_empty(), "reject private payload atomically")
	check(rx.receive(first) == "" and first.events[0].op == "ENTER", "enter")
	check(rx.receive(first) != "", "duplicate frame")
	var same := tx.publish(index.query(p.pos, p.id))
	check(same.events.is_empty() and rx.receive(same) == "", "unchanged")
	var mid := tx.publish(index.query(Vector2(-80,0), p.id))
	check(mid.events[0].op == "LOD_CHANGE" and rx.receive(mid) == "", "lod")
	var removal := tx.publish({})
	check(removal.events[0].size() == 3 and not removal.events[0].has("state"), "minimal leave")
	check(rx.receive(removal) == "" and rx.visible.is_empty(), "evict")
	var stale := mid.duplicate(true)
	stale.sequence = removal.sequence + 1
	check(rx.receive(stale) != "" and rx.visible.is_empty(), "late before reentry")
	q.seq += 500
	index.upsert(q, "player")
	var again := tx.publish(index.query(p.pos,p.id))
	check(again.events[0].generation != first.events[0].generation and rx.receive(again) == "", "fresh baseline")
	stale.sequence = again.sequence + 1
	check(rx.receive(stale) != "" and rx.visible.P2.seq == q.seq, "previous generation")
	q.owner = "C"
	q.epoch += 1
	index.upsert(q, "player")
	var moved := tx.publish(index.query(p.pos,p.id))
	check(moved.events[0].op == "REBIND" and rx.receive(moved) == "" and rx.visible.size() == 1, "handoff")
	var obsolete := moved.duplicate(true)
	obsolete.sequence += 1
	obsolete.events[0].state.epoch = 1
	check(rx.receive(obsolete) != "" and rx.visible.P2.epoch == 2, "old epoch")
	var late_group := Routes.collect(index, {p.id:p.pos})
	check(Routes.distribute(late_group, {}, "C").has("error"), "withdrawn subscription")
	check(Routes.distribute(late_group, {p.id:p.pos}, "A").has("error"), "wrong source")
	var replica := Replica.new()
	var session := Stream.new()
	var view := session.publish({})
	var raw := {"own":p, "view":view}
	check(replica.unpack(raw, p.id).size() == 1, "zero other entities")
	check(replica.unpack({p.id:p,q.id:q},p.id).is_empty(), "no legacy downgrade")
	index.upsert(actor("P2",1), "player")
	index.upsert(actor("P3",-1), "player")
	view = session.publish(index.query(p.pos,p.id))
	var states := replica.unpack({"own":p,"view":view}, p.id)
	check(states.size() == 3 and replica.accept(states, 10) == "", "many neighbours")
	states = replica.unpack({"own":p,"view":session.publish({})},p.id)
	check(replica.accept(states, 20) == "" and replica.seen.size() == 1, "self only")
	var later := actor("P2",50)
	later.seq += 500
	index.upsert(later, "player")
	states = replica.unpack({"own":p,"view":session.publish(index.query(p.pos,p.id))},p.id)
	check(replica.accept(states, 30) == "" and replica.seen.P2.seq == 501, "valid sequence gap after leave")


func _randomized_index() -> void:
	# Brute-force reference, independent of the cell lookup and its range bands.
	var index := Index.new()
	var rng := RandomNumberGenerator.new()
	rng.seed = 137
	var reference := {}
	for i in 10000:
		var name := "obj-%d" % i
		var point := Vector2(rng.randf_range(-5000,5000), rng.randf_range(-5000,5000))
		var radius: float = [40.,250.,800.,1500.][i%4]
		reference[name] = [point,radius]
		index.upsert({"id":name,"owner":"C","pos":point,"epoch":1,"seq":0}, "crate", radius)
	for i in 40:
		var origin := Vector2(rng.randf_range(-5200,5200),rng.randf_range(-5200,5200))
		var cap := rng.randf_range(100, 2000)
		var actual := index.query(origin, "observer", cap)
		var expected := []
		for id in reference:
			var fixture: Array = reference[id]
			if origin.distance_to(fixture[0]) <= minf(cap,fixture[1]):
				expected.append(id)
		check(actual.size() == expected.size() and actual.has_all(expected), "index vs exhaustive %d" % i)
