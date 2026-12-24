extends RefCounted
## Server-side test rounds. Only the loopback playtest host issues a capability.
const TestRange = preload("res://scripts/research/fabric_planet/breach_range.gd")
const Salvo = preload("res://scripts/research/fabric_planet/salvo_flights.gd")
const Sight = preload("earth_sight.gd")
const KEY := "DWS_EARTH_PROBE_KEY"
const REACH := 45.0
const ADMIN := "a"
signal event(packet: Dictionary)
var mode := -1
var session := ""
var active := []
# Only M3 binds these callbacks. Standalone physics labs have no M4 owner.
var authorize: Callable
var commit_hit: Callable
var kart = null
var _serial := 0
var _last := -1000
var _next := 0


static func proof(actor: String, serial: int, setting: int, fire: bool, connection: String, pitch: float, sight := []) -> String:
	var key := OS.get_environment(KEY)
	if key.length() != 64:
		return ""
	var data := "%s/%s/%d/%d/%d/%d" % [connection,actor,serial,setting,int(fire),roundi(pitch*100000)]
	if not sight.is_empty():
		data += "/%d/%d/%d" % sight
	return Crypto.new().hmac_digest(HashingContext.HASH_SHA256,key.to_utf8_buffer(),data.to_utf8_buffer()).hex_encode()


static func energy(index: int) -> float:
	return TestRange.WEIGHT[index]*TestRange.SPEED[index]*TestRange.SPEED[index]*0.5


static func diameter(index: int) -> float:
	# FABRIC Salvo.launch uses a unit-diameter SphereMesh.
	return 0.08 if index == 3 else 0.13+sqrt(TestRange.WEIGHT[index])*0.021


func state() -> Dictionary:
	return {"kind":"mode","actor":ADMIN,"mode":mode}


func stow() -> void:
	if mode >= 0:
		mode = -1
		event.emit(state())


func request(actor: String, row: Dictionary, pitch: float, serial: int, payload: Dictionary, soil) -> bool:
	var index = payload.get("mode")
	var fire = payload.get("fire")
	if actor != ADMIN or typeof(fire) != TYPE_BOOL or typeof(index) not in [TYPE_FLOAT,TYPE_INT]:
		return false
	if not is_finite(index) or index < -1 or index >= TestRange.WEIGHT.size() or index != int(index):
		return false
	var sight = payload.get("sight",[])
	if not Sight.valid(sight):
		return false
	var expected := proof(actor,serial,int(index),fire,row.transport_session_id,pitch,sight)
	if expected.is_empty() or payload.get("proof") != expected:
		return false
	if session != row.transport_session_id:
		stow()
		session = row.transport_session_id
		_serial = 0
	if serial <= _serial:
		return false
	_serial = serial
	if not fire:
		mode = int(index)
		event.emit(state())
		return true
	var now := Time.get_ticks_msec()
	if mode < 0 or index != mode or now-_last < roundi(TestRange.INTERVAL*1000) or active.size() >= Salvo.MAX_ACTIVE:
		return false
	_last = now
	var aim := Sight.cast(row,pitch,sight,soil,REACH)
	var from: Vector3 = aim.eye
	var ray: Vector3 = aim.ray
	_next += 1
	active.append({"id":_next,"at":from,"ray":ray,"mode":mode,"left":aim.limit,
		"session":session,"epoch":row.get("ownership_epoch",0),"serial":serial})
	event.emit({"kind":"launch","id":_next,"mode":mode,"actor":actor,
		"at":[from.x,from.y,from.z],"ray":[ray.x,ray.y,ray.z]})
	return true


func step(buildings, delta: float) -> void:
	# Like Salvo.step, sweep the entire tick and query the current geometry
	# again for each round. No target ID is retained between frames.
	for shot: Dictionary in active.duplicate():
		var length := minf(shot.left,TestRange.SPEED[shot.mode]*delta)
		if buildings.region!=null:
			# Retain the queried segment while the remote test is in flight.
			# Accumulate elapsed travel for the following swept segment.
			shot["travel"] = minf(shot.left,shot.get("travel",0.0)+length)
			length = shot.get("segment",shot.travel)
			shot["segment"] = length
		var allowed: bool = not authorize.is_valid() or authorize.call(shot)
		var result := _contact(buildings,shot,length) if allowed else {"target":"miss","point":shot.at}
		if result.has("wait"):
			# Recast the same segment while waiting for the writer. Never
			# keep a target ID or leave a suspended round in the world.
			shot["wait_s"] = float(shot.get("wait_s",0.0)) + delta
			if shot.wait_s < 2.0:
				continue
			result = {"target":"miss","point":shot.at}
		if buildings.region!=null:
			shot.travel = maxf(0,shot.travel-length)
			shot.erase("segment")
			shot.erase("wait_s")
		shot.left -= length
		if result.is_empty() and shot.left > 0:
			shot.at += shot.ray*length
			continue
		if buildings.region!=null:
			buildings.region.hits.erase(shot.id)
		active.erase(shot)
		var at: Vector3 = result.get("point",shot.at+shot.ray*length)
		event.emit({"kind":"impact","actor":ADMIN,"id":shot.id,"mode":shot.mode,
			"at":[at.x,at.y,at.z],"target":result.get("target","miss"),
			"site":result.get("site",-1),"part":result.get("part",-1),"object_id":result.get("id",""),
			"joules":energy(shot.mode)})


func _contact(buildings, shot: Dictionary, length: float) -> Dictionary:
	var start: Vector3 = shot.at
	var ray: Vector3 = shot.ray
	var end := start+ray*length
	var best := length
	var result := {}
	var ground: Vector3 = buildings._soil.trace(start,ray,length)
	if ground.is_finite():
		best = start.distance_to(ground)
		result = {"target":"soil","point":ground}
	var contact: Dictionary = buildings.objects.trace_object(start,end) if buildings.objects!=null and not buildings.objects.solver_only else {}
	if not contact.is_empty() and (result.is_empty() or start.distance_to(contact.point)<best):
		best = start.distance_to(contact.point)
		result = contact
	if buildings.region!=null:
		var link = buildings.region
		if not link.ready:
			return {"target":"miss","point":start}
		if not link.hits.has(shot.id):
			var limit := best
			if kart!=null:
				var vehicle: Dictionary = kart.trace(start,ray,best)
				if vehicle:
					limit = vehicle.distance
			if limit>0.00001:
				link.hits[shot.id] = null
				link.command({"op":"probe","until":Time.get_unix_time_from_system()+2.0,"shot":{"at":start,"ray":ray,"mode":shot.mode,"id":shot.id},"length":limit})
				return {"wait":true}
		elif link.hits[shot.id]==null:
			return {"wait":true}
		else:
			var remote: Dictionary = link.hits[shot.id]
			link.hits.erase(shot.id)
			if remote.has("site") or remote.get("target")=="miss":
				return remote
	for i in buildings.houses.size():
		if (-1-i) in buildings.workshop_sites:
			continue
		var home = buildings.houses[i]
		var local := start - Vector3(home.position)
		if local.length_squared() > 32*32 and home.moving.is_empty() and home.rest.is_empty():
			continue
		var hit: Vector2 = home.plan.intersect(local,end-home.position,home.hp,0.0,home.debris())
		if hit.x < 0 or hit.y*length > best:
			continue
		best = hit.y*length
		result = {"target":"house" if home.hp[int(hit.x)] else "debris",
			"point":start+ray*best,"site":i,"part":int(hit.x)}
	var index: int = shot.mode
	var panel: Dictionary = buildings.towers.intersect(start,end)
	if kart!=null:
		var reach := minf(best,start.distance_to(panel.at)) if not panel.is_empty() else best
		var impact: Dictionary = kart.hit(start,ray,reach,energy(index))
		if impact:
			return impact
	if not panel.is_empty() and start.distance_to(panel.at)<best:
		var site: int = buildings.towers.impact(panel,ray,energy(index))
		return {"target":"debris" if panel.kind in ["active","parked"] else "house",
			"point":panel.at,"site":site,"part":panel.key}
	var mass: float = TestRange.WEIGHT[index]
	var speed: float = TestRange.SPEED[index]
	if result.has("site"):
		var house = buildings.houses[result.site]
		house.shots += 1
		house.age = 0
		house.quiet = 0
		house.revision += 1
		house.last_hit = -1
		house.crossed.clear()
		house.velocity = ray*speed
		var spread := 0.21 if index == 3 else 1.0
		if house.hp[result.part]:
			house._impact_round(result.part,mass,(diameter(index)*0.5+0.11)*spread)
		else:
			house.crush(result.part)
		house.phase = house.BREAK
		buildings._dirty[result.site] = true
	elif result.has("id"):
		# The two high-energy rounds break any portable material. The
		# lighter rounds share the pick's single damage step.
		var amount := 3 if index in [2,3] else 1
		if result.target in ["item","chest"] and commit_hit.is_valid():
			if not commit_hit.call(shot,result.id,amount):
				return {"wait":true}
		buildings.objects.apply_hit(result,ray,amount,mass,speed)
	return result
