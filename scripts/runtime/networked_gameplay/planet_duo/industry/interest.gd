extends RefCounted

const Plant = preload("res://scripts/runtime/networked_gameplay/planet_duo/industry/plant.gd")
const Space = preload("res://scripts/runtime/networked_gameplay/planet_duo/industry/space.gd")
const Index = preload("res://scripts/runtime/networked_gameplay/planet_duo/visibility_index.gd")
const Stream = preload("res://scripts/runtime/networked_gameplay/planet_duo/visibility_stream.gd")
const Routes = preload("res://scripts/runtime/networked_gameplay/planet_duo/visibility_routes.gd")
var copies := {}
var counts := {}
var observations := 0


static func _device(index: RefCounted, d: Dictionary, key: String, pos: Vector2, value: int) -> void:
	index.upsert({"id":"plant/"+key,"pos":pos,"owner":d.published,"epoch":d.generation,
		"seq":d.rev,"value":value},"fixture",14.0)


func publish(game) -> void:
	var r = game.router
	var tick: int = r.ticks
	var ds: Dictionary = game.director.domains
	var hall: Dictionary = ds.hall.state
	var grid: Dictionary = ds.grid.state
	var shop: Dictionary = ds.shop.state
	# A batch may still be in flight to C. The ship and all items on it
	# advance only with the confirmed frame shared by its passengers.
	var leg := Space.leg(r.published.P1.layout)
	var x := Space.ship(leg)
	var index := Index.new()
	var frames := {}
	for p in game.players:
		var s: Dictionary = r.published[p].duplicate()
		s.cargo = "SOURCE"
		s.online = game.peers.has(p)
		s.erase("ship_x")
		frames[p] = s
		if s.online: index.upsert(s,"player",game.player_radius)
	index.upsert({"id":"ferry","pos":Vector2(x,0),"owner":"gateway","publisher":"C",
		"epoch":1,"seq":leg},"ship",40)
	if hall.built:
		_device(index,ds.hall,"hall",Space.ENTRY,1)
		_device(index,ds.hall,"door",Space.ENTRY,int(hall.closed))
	if grid.generator: _device(index,ds.grid,"generator",Space.GEN,grid.watts)
	if grid.lamp: _device(index,ds.grid,"lamp",Space.LAMP,int(grid.light))
	if shop.machine:
		index.upsert({"id":"plant/machine","pos":Space.MILL,"owner":ds.shop.published,
			"epoch":ds.shop.generation,"seq":ds.shop.rev,"value":shop.output,
			"running":shop.energized and shop.input >= 2 and shop.output < Plant.CAPACITY},"fixture",14.0)
		_device(index,ds.shop,"bin",Vector2(24.5,-8.5),shop.input)
	for key in shop.loose:
		var row: Dictionary = shop.loose[key]
		index.upsert({"id":key,"owner":ds.shop.published,"publisher":ds.shop.published,
			"epoch":ds.shop.generation,"seq":row.order+ (leg if row.deck else 0),"deck":row.deck,
			"order":row.order,"model":row.model,"pos":row.pos+Vector2(x if row.deck else 0,0)},"crate",8)
	var shared := {}
	for region in game.servers: shared[region] = {}
	for p in frames:
		var s: Dictionary = frames[p]
		if not s.online: continue
		var rows: Dictionary = index.query(s.pos,p)
		for key in rows.keys():
			var row: Dictionary = rows[key]
			if key not in ["plant/hall","plant/door"] and not Space.sight(s.pos,row.pos,r.layout):
				rows.erase(key)
				continue
			var source: String = row.get("publisher",row.owner)
			if source != s.owner: shared[s.owner][key] = row
		var mine := s.duplicate()
		mine.merge({"tick":tick,"phase":"FLIGHT" if game.sailing else "LOAD","arrived":game.arrived,
			"ready_to_sail":game.can_sail(),"scrap":shop.bags[p].raw,"kits":shop.bags[p].kits,
			"ack":game.director.results.get(p,{}),"partner_online":frames.values().all(func(a): return a.online),
			"free_away":true,"target":Vector2.ZERO,"notice":"","direction":1,"interact":false})
		game.send_visible(p,mine,rows)
		observations += 1
	for region in shared:
		if not game.peers.has(region): continue
		if not copies.has(region): copies[region] = Stream.new()
		var stream: RefCounted = copies[region]
		if shared[region].is_empty() and stream.visible.is_empty(): continue
		var packet: Dictionary = stream.publish(shared[region])
		game.send_to(region,{"ghosts":packet,"tick":tick})
		counts[region] = shared[region].size()
