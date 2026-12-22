extends RefCounted

const Space = preload("res://scripts/runtime/networked_gameplay/planet_duo/industry/space.gd")
const ACTIONS := {"build":"hall","door":"hall","generator":"grid","lamp":"grid",
	"switch":"grid","machine":"shop","load":"shop","collect":"shop",
	"drop":"shop","craft":"shop","give":"shop"}
const INTERVAL := 24
const RAW := 48
const CAPACITY := 24


static func initial(id: String, players: Array) -> Dictionary:
	match id:
		"hall": return {"built":false,"closed":false}
		"grid": return {"generator":false,"lamp":false,"on":false,"watts":0,"light":false}
	var bags := {}
	for p in players:
		bags[p] = {"raw":RAW,"kits":0}
	return {"machine":false,"bags":bags,"loose":{},"serial":0,"input":0,"output":0,
		"made":0,"progress":0,"clock":0,"energized":false,"heat":0}


# Analytic integration between input transitions. No backlog while stopped.
static func advance(s: Dictionary, tick: int) -> void:
	var dt: int = tick-s.clock
	if dt <= 0:
		return
	s.clock = tick
	if not s.energized or not s.machine or s.input < 2 or s.output >= CAPACITY:
		return
	var work: int = dt + s.progress
	var amount: int = mini(work / INTERVAL, mini(s.input / 2, CAPACITY-s.output))
	s.output += amount
	s.made += amount
	s.heat += amount * 3
	s.input -= 2 * amount
	s.progress = work % INTERVAL if s.input >= 2 and s.output < CAPACITY else 0


static func conserved(s: Dictionary) -> bool:
	var count: int = s.input + 2*s.output
	if s.input < 0 or s.output < 0 or s.output > CAPACITY or s.heat != s.made * 3:
		return false
	for b in s.bags.values():
		if b.raw < 0 or b.kits < 0:
			return false
		count += b.raw + 2*b.kits
	for thing in s.loose.values():
		count += 2 if thing.model == "kit" else 1
	return count == RAW * s.bags.size()


static func power(s: Dictionary, connected: bool) -> void:
	# A 120 W generator feeds a 20 W lamp and a 90 W mill across the wall.
	s.light = s.generator and s.on and s.lamp
	var available := 120 if s.generator and s.on else 0
	var lamp := 20 if s.light else 0
	s.watts = lamp + (90 if connected and available-lamp >= 90 else 0)


static func run(id: String, s: Dictionary, request: Dictionary) -> String:
	if id == "shop":
		advance(s,request.tick)
		s.energized = request.power
	var cmd: Dictionary = request.cmd
	if cmd.is_empty():
		if id == "grid":
			power(s,request.machine)
		return ""
	if ACTIONS.get(cmd.action) != id or not cmd.pos.is_finite():
		return "INVALID"
	var pos: Vector2 = cmd.pos
	var layout: int = request.layout
	if cmd.action == "build":
		if pos.distance_to(Space.ENTRY)>3 or s.built or request.obstructed:
			return "SITE"
		s.built = true
		return "OK"
	if cmd.action == "door":
		if not s.built or pos.distance_to(Space.ENTRY)>2.5 or request.obstructed:
			return "DOOR"
		s.closed = not s.closed
		return "OK"
	if id == "grid":
		if cmd.domain != "hall" or pos.distance_to(Space.GEN)>3.6:
			return "HALL"
		match cmd.action:
			"generator":
				if s.generator: return "EXISTS"
				s.generator = true
				s.on = true
			"lamp": s.lamp = true
			"switch":
				if not s.generator: return "GEN"
				s.on = not s.on
		power(s,request.machine)
		return "OK"
	var bag: Dictionary = s.bags[cmd.p]
	match cmd.action:
		"machine","load","collect":
			if cmd.domain != "shop" or pos.distance_to(Space.MILL)>3.15:
				return "SHOP"
			if cmd.action == "machine":
				s.machine = true
			elif not s.machine:
				return "MILL"
			elif cmd.action == "load":
				var count := mini(32,mini(bag.raw,64-s.input))
				if count < 2: return "EMPTY"
				bag.raw -= count
				s.input += count
			else:
				if not s.output: return "EMPTY"
				bag.kits += s.output
				s.output = 0
		"craft":
			if bag.raw < 2: return "EMPTY"
			bag.raw -= 2
			bag.kits += 1
		"give":
			if not s.bags.has(cmd.other) or cmd.p == cmd.other or not cmd.allowed:
				return "REACH"
			if bag.kits > 0:
				bag.kits -= 1
				s.bags[cmd.other].kits += 1
			elif bag.raw > 0:
				bag.raw -= 1
				s.bags[cmd.other].raw += 1
			else:
				return "EMPTY"
		"drop":
			if cmd.target != "":
				if not s.loose.has(cmd.target): return "GONE"
				var row: Dictionary = s.loose[cmd.target]
				var at: Vector2 = row.pos + Vector2(cmd.ship_x if row.deck else 0,0)
				if pos.distance_to(at)>1.55 or not Space.sight(pos,at,layout,false):
					return "REACH"
				bag.kits += int(row.model == "kit")
				bag.raw += int(row.model != "kit")
				s.loose.erase(cmd.target)
			else:
				if not (bag.kits or bag.raw): return "EMPTY"
				var kit: bool = bag.kits > 0
				bag.kits -= int(kit)
				bag.raw -= int(not kit)
				s.serial += 1
				var deck: bool = cmd.domain == "ship"
				s.loose["item/%d" % s.serial] = {"pos":pos-Vector2(cmd.ship_x if deck else 0,0),
					"deck":deck,"model":"kit" if kit else "scrap","order":s.serial}
	return "OK"
