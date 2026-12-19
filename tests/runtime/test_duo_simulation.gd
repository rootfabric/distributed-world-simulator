extends SceneTree

# Only the command-line test harness uses SceneTree. No sockets, wall clock,
# rendering resources or frame callbacks participate in the simulation.
const Gateway = preload("res://scripts/runtime/networked_gameplay/planet_duo/gateway.gd")
const Authority = preload("res://scripts/runtime/networked_gameplay/planet_duo/authority.gd")
const World = preload("res://scripts/runtime/networked_gameplay/planet_duo/world.gd")
const Replica = preload("res://scripts/runtime/networked_gameplay/planet_duo/replica.gd")

var gateway := Gateway.new()
var workers := {"A": Authority.new("A"), "D": Authority.new("D")}
var checks := 0
var failures := 0


func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("[FAIL] ", label)


func deliver(region: String, op: String) -> void:
	var request: Dictionary = gateway.outbox[region].pop_front()
	check(request.op == op, "expected " + op)
	var reply: Dictionary = workers[region].execute(request)
	check(not reply.has("error"), "worker " + op)
	gateway.reply(region, reply, gateway.now + 1)
	check(gateway.error == "", "gateway " + op)


func _initialize() -> void:
	gateway.world = World.new()
	check(gateway.world.setup(["P1", "P2"]), "world")
	gateway.layout = 1
	var origin := Vector2.ONE
	gateway.spawn("P1", origin)
	deliver("D", "spawn")
	var replica := Replica.new()
	check(replica.accept(gateway.published.duplicate(true), 1) == "", "first frame")
	gateway.layout = 2
	gateway.tick(33)
	deliver("D", "step")
	var stale := {"op": "step", "p": "P1", "seq": 2, "axis": Vector2.RIGHT, "layout": 2, "epoch": 1}
	check(workers.D.execute(stale).has("error"), "frozen writer")
	deliver("A", "warm")
	check(workers.A.execute(stale).has("error"), "shadow writer")
	for op in ["first", "first", "second"]:
		gateway.input("P1", Vector2.RIGHT, op)
	gateway.tick(66)
	check(gateway.published.P1.seq == 0, "no half-published pivot")
	deliver("D", "retire")
	check(workers.D.execute(stale).has("error"), "retired writer")
	deliver("A", "activate")
	var state: Dictionary = gateway.published.P1
	check(state.owner == "A" and state.epoch == 2 and state.pos == origin, "stationary rezone")
	check(replica.accept(gateway.published.duplicate(true), 70) == "", "migration frame")
	check(workers.A.execute(stale).has("error"), "stale epoch")
	stale.epoch = 2
	stale.layout = 1
	check(workers.A.execute(stale).has("error"), "old map")
	gateway.tick(99)
	deliver("A", "step")
	check(gateway.published.P1.inventory.count == 1, "first build")
	var pos: Vector2 = gateway.published.P1.pos
	check(pos.x > origin.x, "movement")
	gateway.tick(500)
	deliver("A", "step")
	check(gateway.published.P1.pos == pos, "expired input")
	check(gateway.published.P1.inventory.parts == 2, "second queued build")
	check(replica.accept(gateway.published.duplicate(true), 501) == "snapshot sequence", "full rate gap")
	check(replica.accept(gateway.published.duplicate(true), 501, true) == "", "sampled frame")
	gateway.tick(533)
	var cmd: Dictionary = gateway.outbox.A.pop_front()
	var bad: Dictionary = workers.A.execute(cmd)
	bad.state.pos.x += 0.01
	gateway.reply("A", bad, 534)
	check(gateway.error == "wrong layout or movement" and gateway.routes.P1.state.pos == pos, "reject drift")
	print("Duo simulation: %d assertions, %d failures" % [checks, failures])
	quit(int(failures > 0))
