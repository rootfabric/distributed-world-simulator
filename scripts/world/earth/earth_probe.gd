extends RefCounted
## Server-side test rounds. Only the loopback playtest host issues a capability.
const TestRange = preload("res://scripts/research/fabric_planet/breach_range.gd")
const Salvo = preload("res://scripts/research/fabric_planet/salvo_flights.gd")
const KEY := "DWS_EARTH_PROBE_KEY"
const REACH := 45.0
const ADMIN := "a"
signal event(packet: Dictionary)
var mode := -1
var session := ""
var active := []
var kart = null
var _serial := 0
var _last := -1000
var _next := 0


static func proof(actor: String, serial: int, setting: int, fire: bool, connection: String, pitch: float) -> String:
	var key := OS.get_environment(KEY)
	if key.length() != 64:
		return ""
	var data := "%s/%s/%d/%d/%d/%d" % [connection,actor,serial,setting,int(fire),roundi(pitch*100000)]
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
	var expected := proof(actor,serial,int(index),fire,row.transport_session_id,pitch)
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
	var p: Dictionary = row.position
	var from: Vector3 = soil.map.point(p.x,p.y+1.65,p.z)
	var basis: Basis = soil.map.basis(p.x,p.z)*Basis(Vector3.UP,row.orientation_yaw)*Basis(Vector3.RIGHT,pitch)
	var ray := -basis.z
	_next += 1
	active.append({"id":_next,"at":from,"ray":ray,"mode":mode,"left":REACH})
	event.emit({"kind":"launch","id":_next,"mode":mode,"actor":actor,
		"at":[from.x,from.y,from.z],"ray":[ray.x,ray.y,ray.z]})
	return true


func step(buildings, delta: float) -> void:
	# Like Salvo.step, sweep the entire tick and query the current geometry
	# again for each round. No target ID is retained between frames.
	for shot: Dictionary in active.duplicate():
		var length := minf(shot.left,TestRange.SPEED[shot.mode]*delta)
		var result := _contact(buildings,shot,length)
		shot.left -= length
		if result.is_empty() and shot.left > 0:
			shot.at += shot.ray*length
			continue
		active.erase(shot)
		var at: Vector3 = result.get("point",shot.at+shot.ray*length)
		event.emit({"kind":"impact","actor":ADMIN,"id":shot.id,"mode":shot.mode,
			"at":[at.x,at.y,at.z],"target":result.get("target","miss"),
			"site":result.get("site",-1),"part":result.get("part",-1),"joules":energy(shot.mode)})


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
	var item: RigidBody3D
	var query := PhysicsRayQueryParameters3D.create(start,end)
	query.hit_from_inside = true
	var contact: Dictionary = buildings.get_world_3d().direct_space_state.intersect_ray(query)
	if contact and contact.collider.has_meta("earth_item") and start.distance_to(contact.position) < best:
		item = contact.collider
		best = start.distance_to(contact.position)
		result = {"target":"item","point":contact.position}
	for i in buildings.houses.size():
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
		house._impact_round(result.part,mass,(diameter(index)*0.5+0.11)*spread)
		house.phase = house.BREAK
		buildings._dirty[result.site] = true
	elif item != null:
		item.sleeping = false
		var transfer := mass/(mass+item.mass)
		item.apply_impulse(ray*item.mass*minf(transfer*speed,12.0),contact.position-item.position)
	return result
