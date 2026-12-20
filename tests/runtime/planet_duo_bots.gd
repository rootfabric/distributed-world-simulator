extends SceneTree

# One process hosts several independent ENet clients. Each link has its
# own session, private replica and input. No access to gateway state.
const Link = preload("res://scripts/runtime/networked_gameplay/planet_duo/transport.gd")
const Replica = preload("res://scripts/runtime/networked_gameplay/planet_duo/replica.gd")
var bots := {}
var failed := false
var started := 0
var timeout_ms := 90000


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var count := int(OS.get_environment("DWS_DUO_BOTS"))
	if DisplayServer.get_name() != "headless":
		return fail("headless required")
	Engine.max_fps = 90
	started = Time.get_ticks_msec()
	for i in range(int(args[2]), int(args[3])):
		var link := Link.new()
		if not link.open(false, int(args[1]), 1):
			return fail("open")
		var name := "P%d" % (i + 1)
		bots[name] = {"link": link, "peer": "", "replica": Replica.new(), "ready": false,
			"next": "P%d" % ((i + 1) % count + 1), "direction": 1 if i % 2 == 0 else -1,
			"messages": 0, "last": 0, "gap": 0, "done": false, "motion": 0.0}


func fail(reason: String) -> void:
	failed = true
	printerr("DUO_FAIL bot ", reason)
	quit(1)


func _process(_delta: float) -> bool:
	var now := Time.get_ticks_msec()
	if now - started > timeout_ms:
		fail("timeout")
		return false
	for name in bots:
		var b: Dictionary = bots[name]
		for event in b.link.poll():
			if failed:
				return false
			match event.type:
				"connected":
					b.peer = event.peer
					if not b.link.send(b.peer, {"hello": name, "key": OS.get_environment("DWS_DUO_KEY")}):
						fail("registration")
				"data":
					if event.data.has("start"):
						b.ready = true
					else:
						var states: Dictionary = b.replica.unpack(event.data, name)
						if states.is_empty():
							fail("visibility packet")
							return false
						_apply(name, b, states, now)
				_:
					fail(str(event))
	return false


func _apply(name: String, b: Dictionary, states: Dictionary, now: int) -> void:
	if not b.ready or states.size() != 2 or not states.has(name) or not states.has(b.next):
		return fail("incomplete replicated neighbourhood")
	var s: Dictionary = states[name]
	var prev: Dictionary = b.replica.seen.get(name, s)
	var error: String = b.replica.accept(states, now, true)
	if error != "":
		return fail(error)
	if b.last > 0:
		b.gap = maxi(b.gap, now - b.last)
	b.last = now
	b.messages += 1
	b.motion += prev.pos.distance_to(s.pos)
	var axis := Vector2.ZERO
	# Stay still through the first map change. Then cross the moving
	# boundaries under continuous input, alternating east and west.
	if s.layout >= 2:
		if s.pos.x * b.direction >= 4.0:
			b.direction *= -1
		axis.x = b.direction
	if not b.link.send(b.peer, {"axis": axis}):
		return fail("input")
	if not b.done and s.layout >= 4 and s.seq >= 185 and s.epoch >= 3 and b.motion >= 5:
		print("BOT ", name, " ", s.seq, " ", s.epoch, " ", b.messages, " ", b.gap, " ", b.motion, " ", now - started)
		b.done = true


func _finalize() -> void:
	for b in bots.values():
		b.link.close()
