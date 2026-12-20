extends SceneTree

const Workshop = preload("res://scripts/runtime/networked_gameplay/planet_duo/relay_workshop.gd")
const Catalog = preload("res://scripts/runtime/networked_gameplay/planet_duo/relay_catalog.gd")
const Publisher = preload("res://scripts/runtime/networked_gameplay/planet_duo/relay_publisher.gd")
const Map = preload("res://scripts/runtime/networked_gameplay/planet_duo/relay_space.gd")
const Stream = preload("res://scripts/runtime/networked_gameplay/planet_duo/visibility_stream.gd")
const Replica = preload("res://scripts/runtime/networked_gameplay/planet_duo/replica.gd")
const PLAYERS := ["P1","P2"]
const POS := Vector2(1,1)
var stock := Workshop.new()
var catalog := Catalog.new()
var space := Map.new()
var assertions := 0
var failures := 0


func check(ok: bool, label: String) -> void:
	assertions += 1
	if not ok:
		failures += 1
		printerr("[FAIL] ", label)


func delta() -> Dictionary:
	return catalog.changes(stock, PLAYERS, 1, space)


func _init() -> void:
	check(stock.setup(PLAYERS, 5), "workshop")
	var initial := delta()
	check(initial.A.size() == 6 and initial.B.size() == 4 and initial.C.is_empty(), "shore publishers")
	var rev := stock.public_revision
	check(stock.act("P1","craft","craft1",POS,true,0).ok, "craft")
	check(stock.act("P1","craft","craft1",POS,true,0).replay, "craft retry")
	check(not stock.act("P1","give","give1",POS,true,0,"P2",10).ok, "rejected transfer")
	check(stock.act("P1","give","give2",POS,true,0,"P2",2).ok, "private transfer")
	check(stock.public_revision == rev and delta() == {"A":{},"B":{},"C":{}}, "no public change")
	var drop := stock.act("P2","handle","drop1",POS,true,0)
	var id := "item/%d" % drop.id
	var updates: Dictionary = delta().C
	check(drop.ok and updates.size() == 1 and updates[id].model == "kit", "drop kit")
	check(stock.act("P2","handle","drop1",POS,true,0).replay, "drop retry")
	check(stock.public_revision == rev + 1 and delta().C.is_empty(), "single drop")
	var region := Publisher.new()
	var sample := {"tick":1, "layout":0, "changes":updates, "origins":{"P1":POS,"P2":POS}}
	var reply := region.sample("C",sample,{})
	var key := id + "/near"
	check(reply.groups.size() == 2 and reply.groups[key].recipients == PLAYERS, "one shared kit and ferry")
	var row: Dictionary = reply.groups[key].state
	check(row.pos == POS and not row.has("parts") and row.deck, "detached public model")
	_protocol(row)
	sample.merge({"tick":2, "changes":{}},true)
	check(region.sample("C",sample,{}).groups.is_empty(), "stationary silence")
	sample.merge({"tick":3, "layout":10},true)
	check(region.sample("C",sample,{}).groups[key].state.pos == POS + Vector2.RIGHT, "on deck")
	check(stock.act("P1","handle","take1",POS + Vector2.RIGHT,true,1).id == drop.id, "pick moving kit")
	sample.merge({"tick":4, "changes":delta().C},true)
	check(region.sample("C",sample,{}).groups == {key:null}, "withdraw once")
	check(region.sample("C",sample,{}).has("error"), "late sample")
	check(stock.advance("P1","SOURCE","cell1").ok, "pick cell")
	check(delta().A == {"container/west/-1":null}, "empty socket")
	check(stock.advance("P1","HELD","cell2").ok, "secure cell")
	var rack: Dictionary = delta().C["container/rack/-1"]
	check(rack.kind == "container" and rack.size() == 5 and rack.deck, "opaque occupied socket")
	check(stock.advance("P1","HELD","cell2").replay and delta().C.is_empty(), "no duplicate socket")
	check(stock.audit(), "conserved")
	print("Relay visibility: %d assertions, %d failures" % [assertions,failures])
	quit(int(failures != 0))


func _protocol(row: Dictionary) -> void:
	var actors := {"P1":{"pos":POS}, "P3":{"pos":POS+Vector2.UP}, "P2":{"pos":POS+Vector2.RIGHT}}
	check(Replica.nearest(actors,"P1") == "P2", "stable partner for equal distances")
	actors.P2.online = false
	check(Replica.nearest(actors,"P1") == "P3", "ignore disconnected partner")
	var frame := Stream.new().publish({row.id:row})
	var stream := Stream.new()
	for field in ["parts","inventory","ids","cell_id"]:
		var invalid := frame.duplicate(true)
		invalid.events[0].state[field] = [1]
		check(stream.receive(invalid) != "" and stream.sequence == 0 and stream.visible.is_empty(), field)
	check(stream.receive(frame) == "", "valid stream after rejection")
	var replica := Replica.new()
	var own := {"id":"P1","cargo":"SOURCE"}
	for field in ["placed","loose","containers","ship_x","ship_visible"]:
		var injected := own.duplicate()
		injected[field] = []
		check(replica.unpack({"own":injected,"view":frame},"P1").is_empty(), "reject bulk " + field)
	var local := replica.unpack({"own":own,"view":frame},"P1")
	check(local.P1.loose.size() == 1 and not local.P1.ship_visible, "object independent of hull")
