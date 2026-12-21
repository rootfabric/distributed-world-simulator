extends RefCounted

const Field = preload("res://scripts/research/surface_cave/earth_field.gd")
const Adaptive = preload("res://scripts/research/surface_cave/adaptive_mesh.gd")
const Buildings = preload("res://scripts/world/earth/earth_buildings.gd")
const INTERVAL := 650
const LIMIT := 127.0
const STRIDE := 7
signal rebuilt(tiles: Dictionary)
var field := Field.new()
var revision := 0
var tiles := {}
var _bins := {}
var _digests := {}
var _last_serial := {}
var _last_ms := {}
var _log := []
var last := {}
var checksum := ""


func _mesh(tile: Vector2i) -> Dictionary:
	var mesh := Adaptive.new(field)
	var first := tile * 4
	for z in range(first.y, first.y + 4):
		for x in range(first.x, first.x + 4):
			var column := Vector2i(x,z)
			var triangles := PackedVector3Array()
			for y in range(0, -13, -1):
				var cell := Vector3i(x,y,z)
				var refined := field.cells.has(cell)
				if y != 0 and not refined:
					continue
				var begin := mesh.indices.size()
				mesh.cube(cell, refined)
				for i in range(begin, mesh.indices.size()):
					triangles.append(mesh.vertices[mesh.indices[i]])
			_bins[column] = triangles
	mesh.release_scratch()
	var hash := HashingContext.new()
	hash.start(HashingContext.HASH_SHA256)
	hash.update(mesh.vertices.to_byte_array())
	hash.update(mesh.indices.to_byte_array())
	hash.update(mesh.colors.to_byte_array())
	_digests[tile] = hash.finish().hex_encode()
	return {"vertices":mesh.vertices, "indices":mesh.indices, "normals":mesh.normals, "colors":mesh.colors}


func height(x: float, z: float) -> float:
	# Movement probes the very same triangles shown by the client.
	# The bias moves a ray off a shared edge. Select the column *after*
	# applying it, including for positions just below a negative boundary.
	var ray := Vector3(x + 1e-8, 0.5, z + 2e-8)
	var key := Vector2i(floori(ray.x*2), floori(ray.z*2))
	if not _bins.has(key):
		return 0.0
	var faces: PackedVector3Array = _bins[key]
	for j in range(0, faces.size(), 3):
		var hit = Geometry3D.ray_intersects_triangle(ray, Vector3.DOWN, faces[j], faces[j+1], faces[j+2])
		if hit != null:
			return snappedf(hit.y, 0.001)
	return 0.0


func _aim(row: Dictionary, pitch: float) -> Vector3:
	var feet := Vector3(row.position.x, row.position.y, row.position.z)
	if pitch <= -1.03:
		return Vector3(feet.x, height(feet.x, feet.z), feet.z)
	var origin := feet + Vector3.UP * 1.55
	var forward := Basis(Vector3.UP, row.orientation_yaw) * Basis(Vector3.RIGHT, pitch) * Vector3.FORWARD
	for i in range(1, 34):
		var p := origin + forward * (0.1 * i)
		var ground := height(p.x, p.z)
		if p.y <= ground:
			return Vector3(p.x, ground, p.z)
	return Vector3.INF


func _encode(delta: Dictionary) -> String:
	var bytes := PackedByteArray()
	bytes.resize(STRIDE * delta.size())
	var offset := 0
	for q: Vector3i in delta:
		bytes.encode_s16(offset, q.x)
		bytes.encode_s16(offset + 2, q.z)
		bytes.encode_s8(offset + 4, q.y)
		bytes.encode_s16(offset + 5, delta[q])
		offset += STRIDE
	return Marshalls.raw_to_base64(bytes)


func dig(actor: String, row: Dictionary, pitch: float, serial: int) -> Dictionary:
	var now := Time.get_ticks_msec()
	var session: String = row.transport_session_id
	if serial <= int(_last_serial.get(session, 0)):
		return {}
	_last_serial[session] = serial
	if now - int(_last_ms.get(actor, -1000)) < INTERVAL - 60:
		return {}
	_last_ms[actor] = now
	var hit := _aim(row, pitch)
	if not hit.is_finite():
		return {"reject":"AIM_DOWN"}
	if Vector2(hit.x, hit.z + 60).length() > LIMIT:
		return {"reject":"OUTSIDE_PAD"}
	if Vector3(row.position.x, row.position.y + 1.55, row.position.z).distance_to(hit) > 3.4:
		return {"reject":"TOO_FAR"}
	for i in Buildings.SITES.size():
		var offset: Vector3 = hit - Buildings.SITES[i]
		if absf(offset.x) < (4.0 if i == 0 else 5.6) and absf(offset.z) < (3.7 if i == 0 else 4.9):
			return {"reject":"FOUNDATION"}
	var edit := field.excavate(hit)
	if edit.removed.is_empty():
		return {"reject":"BEDROCK"}
	var packet := {"revision":revision + 1, "actor":actor, "serial":serial,
		"x_mm":roundi(hit.x*1000), "z_mm":roundi(hit.z*1000),
		"removed":edit.removed, "samples":_encode(edit.delta)}
	if not receive(packet):
		return {"reject":"INVALID_EDIT"}
	_log.append(packet)
	return packet


func join_frames() -> Array:
	return _log


func receive(packet: Dictionary) -> bool:
	if packet.get("revision") != revision + 1:
		return false
	var raw := Marshalls.base64_to_raw(packet.samples)
	if not raw.size() or raw.size() % STRIDE or raw.size() > 4096 * STRIDE:
		return false
	var delta := {}
	for i in range(0, raw.size(), STRIDE):
		var q := Vector3i(raw.decode_s16(i),raw.decode_s8(i+4),raw.decode_s16(i+2))
		var mm := raw.decode_s16(i+5)
		if abs(q.x) > 1024 or abs(q.z) > 1024 or q.y < -24 or q.y > 1 or absi(mm) > 500 or q in delta:
			return false
		delta[q] = mm * 0.001
	var touched := {}
	for q in delta:
		field.changes[q] = delta[q]
		field.mark(q, touched)
	var updated := {}
	for key in touched:
		tiles[key] = _mesh(key)
		updated[key] = tiles[key]
	revision += 1
	var keys := _digests.keys()
	keys.sort()
	var hashes := PackedStringArray()
	for key in keys:
		hashes.append(_digests[key])
	checksum = "".join(hashes).sha256_text()
	last = {"revision":revision, "actor":packet.actor, "removed":packet.removed,
		"x":packet.x_mm * 0.001, "z":packet.z_mm * 0.001}
	last["depth_m"] = -height(last.x, last.z)
	rebuilt.emit(updated)
	return true
