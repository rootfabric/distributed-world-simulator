extends "res://tests/runtime/planet_duo_bots.gd"

const Spaces = preload("res://scripts/runtime/networked_gameplay/planet_duo/nested_space.gd")
var turns := int(OS.get_environment("DWS_NESTED_TURNS"))
var space := Spaces.new()
var items := int(OS.get_environment("DWS_NESTED_ITEMS"))


func _initialize() -> void:
	super._initialize()
	timeout_ms = maxi(timeout_ms, turns * 8000 + 10000)
	for name in bots:
		var b: Dictionary = bots[name]
		b.replica.space = space
		var index := int(name.substr(1)) - 1
		b.next = "P%d" % ((index ^ 1) + 1)
		b.sent = false
		b.rev = -1
		b.turns = 0
		b.inbound = b.direction > 0


func _apply(name: String, b: Dictionary, states: Dictionary, now: int) -> void:
	if not b.ready or not states.has(name) or states.size() > 2:
		return fail("neighbourhood")
	var s: Dictionary = states[name]
	var prev: Dictionary = b.replica.seen.get(name, s)
	var error: String = b.replica.accept(states, now, true)
	if not error.is_empty():
		return fail(error)
	if b.last > 0:
		b.gap = maxi(b.gap, now - b.last)
	b.last = now
	b.messages += 1
	b.motion += prev.pos.distance_to(s.pos)
	if s.revision != b.rev:
		if not s.has("ids") or s.ids.size() != s.bag_count:
			return fail("private inventory")
		print("BAG ", name, " ", s.revision, " ", Marshalls.raw_to_base64(s.ids.to_byte_array()))
		b.rev = s.revision
	if states.get(b.next, {}).has("ids"):
		return fail("foreign inventory")
	var axis := Vector2.ZERO
	var msg := {}
	if s.bag_count == items:
		var target := -0.8 if b.inbound else 0.8
		axis.x = clampf((target - s.pos.x) / 1.35, -1, 1)
		if b.inbound and states.has(b.next) and not b.sent and absf(s.pos.x - target) < 0.15 and absf(states[b.next].pos.x + target) < 0.15:
			msg.action = "give"
			msg.op = "gift"
			b.sent = true
	else:
		if s.bag_count != items + (-1 if b.inbound else 1):
			return fail("inventory drift")
		if (b.direction > 0 and s.pos.x >= 3) or (b.direction < 0 and s.pos.x <= -7.5):
			b.direction *= -1
			b.turns += 1
		axis.x = b.direction
	msg.axis = axis
	if not b.link.send(b.peer, msg):
		return fail("send")
	if not b.done and b.turns >= turns and s.epoch >= 2 * turns + 1 and b.motion >= 25:
		print("BOT ", name, " ", s.seq, " ", s.epoch, " ", b.messages, " ", b.gap, " ", b.motion, " ", now - started)
		b.done = true
