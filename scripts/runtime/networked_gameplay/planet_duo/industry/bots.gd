extends "res://tests/runtime/planet_duo_bots.gd"

const Campus = preload("res://scripts/runtime/networked_gameplay/planet_duo/industry/campus.gd")
var space := Campus.new()


func _initialize() -> void:
	super._initialize()
	for b in bots.values():
		b.replica.space = space
		b.visits = {}


func _apply(p: String, b: Dictionary, states: Dictionary, now: int) -> void:
	if not b.ready or not states.has(p): return fail("start")
	var problem: String = b.replica.accept(states,now,true)
	if problem != "": return fail(problem)
	var s: Dictionary = states[p]
	if b.last: b.gap = maxi(b.gap,now-b.last)
	b.last = now
	if s.domain.begins_with("room/"):
		var index := int(s.domain.get_file())
		var expected := index*1000 + clampi(int(s.local_pos.z*250),0,999)+1
		if s.scan != expected or index/10 != int(p.substr(1))-1:
			return fail("invalid page scan %s %s %s" % [p,expected,s.scan])
		b.visits[index] = true
	if not b.link.send(b.peer,{"axis":Vector2.DOWN if s.pos.y<41.55 else Vector2.ZERO}): return fail("send")
	if not b.done and s.drained:
		if s.owner!="A" or b.visits.size()!=10 or s.epoch<11: return fail("visit coverage")
		print("BOT_COMPLETE ",p," ",s.epoch," ",b.visits.size()," ",b.gap)
		b.done = true
