extends "res://tests/runtime/planet_duo_bots.gd"

const Map = preload("res://scripts/runtime/networked_gameplay/planet_duo/relay_space.gd")
const Pilot = preload("res://scripts/runtime/networked_gameplay/planet_duo/relay_pilot.gd")
var space := Map.new()
var items := int(OS.get_environment("DWS_RELAY_ITEMS"))


func _initialize() -> void:
	super._initialize()
	for p in bots:
		var b: Dictionary = bots[p]
		b.replica.space = space
		b.next = "P%d" % (((int(p.substr(1))-1)^1)+1)
		b.last_action = -2
		b.rev = -1


func _apply(p: String, b: Dictionary, states: Dictionary, now: int) -> void:
	if not b.ready or not states.has(p) or not states.has(b.next):
		return fail("incomplete peer")
	var s: Dictionary = states[p]
	var err: String = b.replica.accept(states,now,true)
	if not err.is_empty():
		return fail(err)
	if b.last>0:
		b.gap=maxi(b.gap,now-b.last)
	b.last=now
	if s.has("ids"):
		if s.revision!=b.rev+1 or s.ids.size()!=items-1+int(s.cargo=="HELD") or s.ids.has(s.cell_id)!=(s.cargo=="HELD"):
			return fail("load manifest")
		b.rev=s.revision
	if s.phase=="WON" and not b.done:
		if s.epoch!=5 or s.owner!="A" or b.rev!=4 or s.scrap!=4 or s.kits!=1:
			return fail("load result")
		print("COMPLETE ",p," ",s.seq," ",s.epoch," ",s.cell_id," ",b.gap)
		b.done=true
	var msg := Pilot.controls(s,true)
	if s.change==0:
		msg={"axis":Vector2.ZERO,"action":"craft","op":"craft"}
	elif msg.has("use"):
		if b.last_action==s.revision:
			msg.erase("use")
		else:
			msg.op="cell-%d"%s.revision
			b.last_action=s.revision
	msg.round_id = s.round_id
	if not b.link.send(b.peer,msg):
		return fail("send")
