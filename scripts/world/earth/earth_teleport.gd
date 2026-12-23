extends RefCounted
## Earth playtest only. Each authenticated player controls their own camera.
const Movement = preload("res://scripts/runtime/networked_gameplay/services/player_movement_service.gd")
const MoonSite = preload("res://scripts/world/moon_range/site.gd")
const LIMIT_MM := 100000000000
var objects = null
var pending := {}
var _last := {}


static func valid_integer(value, low: int, high: int) -> bool:
	return typeof(value) in [TYPE_INT, TYPE_FLOAT] and is_finite(value) and value >= low and value <= high and value == int(value)


func queue(peer: String, session: String, actor: String, packet: Dictionary) -> String:
	var serial = packet.get("serial")
	var mm = packet.get("mm")
	if not valid_integer(serial, 1, 2147483647) or not mm is Array or mm.size() != 3:
		return "INVALID"
	for component in mm:
		if not valid_integer(component, -LIMIT_MM, LIMIT_MM):
			return "INVALID"
	var body = packet.get("body","earth")
	if body not in ["earth","moon"] or (body == "moon" and Movement.moon_floor == null):
		return "INVALID"
	var now := Time.get_ticks_msec()
	var previous: Dictionary = _last.get(actor, {})
	if previous.get("session") == session and serial <= previous.serial:
		return "STALE"
	if pending.has(actor) or now - previous.get("time", -500) < 500:
		return "BUSY"
	_last[actor] = {"session":session, "serial":serial, "time":now}
	pending[actor] = {"peer":peer, "session":session, "serial":serial,
		"body":body,"feet":Vector3(mm[0], mm[1], mm[2]) * 0.001}
	return ""


# Called after the server has paged in both the old and new voxel windows.
func destination(feet: Vector3) -> Dictionary:
	var soil = Movement.earth_floor
	if soil.distance(feet) < -Movement.CONTACT_M:
		return {"error":"TERRAIN"}
	var p: Vector3 = soil.map.inverse(feet)
	var up: Vector3 = soil.map.basis(p.x, p.z).y
	if not Movement.new()._body_fits(feet, up):
		return {"error":"TERRAIN"}
	# Movement boxes already include the player's radius. Above the lower
	# storeys only the FABRIC physics space has the full building geometry.
	if Movement.clear_of_walls(p, Movement.HEAD_M) != p or _overlaps_solid(feet, up):
		return {"error":"WALL"}
	return {"position":{"x":p.x, "y":p.y, "z":p.z}}


func _overlaps_solid(feet: Vector3, up: Vector3) -> bool:
	if objects == null:
		return false
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.24
	capsule.height = Movement.HEAD_M
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = capsule
	query.transform = Transform3D(Basis(Quaternion(Vector3.UP, up)), feet + up * capsule.height * 0.5)
	# Terrain was tested against authoritative voxels, including unloaded mesh tiles.
	query.exclude = [objects.ground.get_rid()]
	return not objects.get_world_3d().direct_space_state.intersect_shape(query, 1).is_empty()


# A write on the source alone is insufficient if the authority handoff
# fails. Inside the hysteresis band either current owner is valid.
static func confirmed_region(seam: Dictionary, distance: float, margin: float) -> String:
	if seam.get("transfer_state") != "ACTIVE":
		return ""
	match seam.get("region_id"):
		"region/user1/a":
			return seam.region_id if distance < margin else ""
		"region/user1/b":
			return seam.region_id if distance >= -margin else ""
	return ""


func apply(actor: String, record: Dictionary, next: Dictionary) -> void:
	var job: Dictionary = pending.get(actor, {})
	if job.get("session") != record.get("transport_session_id") or job.is_empty() or job.has("result"):
		return
	if job.body == "moon":
		var p: Vector3 = job.feet
		var check := Movement.new()
		check._floor_override = Movement.moon_floor
		var coords: Vector3 = Movement.moon_floor.map.inverse(p).snapped(Vector3.ONE*.000001)
		var up: Vector3 = Movement.moon_floor.map.basis(coords.x,coords.z).y
		if coords.y > 5000. or (p-Movement.moon_floor.map.center).length() < 1. \
				or Movement.moon_floor.distance(p) < -Movement.CONTACT_M or not check._body_fits(p,up) \
				or Movement.moon_floor.hill.clearance(p) < .32:
			job.result = {"error":"TERRAIN"}
		else:
			job.result = {"position":{"x":coords.x,"y":coords.y,"z":coords.z}}
	else:
		job.result = destination(job.feet)
	job.result["body"] = job.body
	if job.result.has("position"):
		next.position = job.result.position.duplicate()
		next.velocity = {"x":0.0, "y":0.0, "z":0.0}
