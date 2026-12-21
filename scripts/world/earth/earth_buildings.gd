extends Node3D

# A single drawing is shared by picking, collision and both client projections.
const Plan = preload("res://scripts/world/earth/earth_building_plan.gd")
const MeshBatch = preload("res://scripts/research/fabric_planet/house_mesh.gd")
const Home = preload("res://scripts/research/fabric_planet/house.gd")
const Movement = preload("res://scripts/runtime/networked_gameplay/services/player_movement_service.gd")
const SITES := [Vector3(-6.6, 0, -10), Vector3(6.6, 0, -12), Vector3(18, 0, -18)]
const TITLES := ["Кирпичный дом", "Бетонный дом", "Башня"]
const REACH := 3.3
const INTERVAL_MS := 580
const STRIDE := 12
signal changed(packet: Dictionary)
var plans := []
var houses := []
var views := []
var reports := []
var _frames := []
var _dirty := {}
var _clock := 0
var _last_ms := {}
var _sequence := {}
var _active := false


func setup(authority: bool) -> void:
	set_physics_process(authority)
	for index in SITES.size():
		var plan := Plan.new(index)
		plans.append(plan)
		reports.append({"site":index, "name":TITLES[index], "count":plan.count, "hits":0,
			"removed":0, "moving":0, "lost":0, "phase":0, "digest":"intact"})
		_frames.append({})
		var hp := PackedByteArray()
		hp.resize(plan.count)
		hp.fill(100)
		if authority:
			var home := Home.new()
			# Isolated foundations prevent contacts between unrelated fragment IDs.
			home.position = Vector3(index * 512.0, 0, 0)
			add_child(home)
			home.setup(plan)
			houses.append(home)
		else:
			var model := MeshBatch.new()
			model.position = SITES[index]
			add_child(model)
			model.setup(plan)
			if index > 0:
				for id in plan.count:
					model.colors[id] = plan.color_for(id)
				model.restore()
			views.append(model)
		update_walls(index, hp)
	_active = true


func _exit_tree() -> void:
	if _active:
		Movement.earth_walls.clear()
		Movement.earth_floor = null


func update_walls(index: int, hp: PackedByteArray) -> void:
	var plan: Plan = plans[index]
	var obstacles: Array[AABB] = []
	for id in plan.count:
		if not hp[id]:
			continue
		var dims := plan.size[id]
		var box := plan.pose[id] * AABB(-dims * 0.5, dims)
		if box.end.y < 0.25 or box.position.y > 4.0:
			continue
		box.position += SITES[index]
		obstacles.append(AABB(box.position - Vector3(0.25, 0, 0.25), box.size + Vector3(0.5, 0, 0.5)))
	var site: Vector3 = SITES[index]
	Movement.earth_walls[Vector2(site.x, site.z)] = obstacles


# Only the server picks a wall. The request supplies pitch, never a target,
# position, damage amount, object transform or authority.
func strike(actor: String, row: Dictionary, pitch: float, serial: int) -> Dictionary:
	var now := Time.get_ticks_msec()
	var session: String = row.transport_session_id
	if serial <= int(_sequence.get(session, 0)):
		return {}
	_sequence[session] = serial
	if now - int(_last_ms.get(actor, -1000)) < INTERVAL_MS - 50:
		return {}
	_last_ms[actor] = now
	var eye := Vector3(row.position.x, row.position.y + 1.65, row.position.z)
	var look := Basis(Vector3.UP, float(row.orientation_yaw)) * Basis(Vector3.RIGHT, pitch)
	var swing := {"actor":actor, "site":-1, "serial":serial}
	for i in houses.size():
		var from: Vector3 = eye - SITES[i]
		if absf(from.x) > 8.0 or absf(from.z) > 8.0:
			continue
		var house: Home = houses[i]
		var hit := house.plan.intersect(from, from - look.z * REACH, house.hp, 0.035, house.debris())
		if hit.x < 0:
			continue
		var target := int(hit.x)
		house.shots += 1
		house.age = 0
		house.quiet = 0
		house.revision += 1
		house.preset = 2
		house.last_hit = -1
		house.crossed.clear()
		house.velocity = -look.z * (12.0 if i == 0 else 10.5)
		house._impact(target)
		house.phase = Home.BREAK
		swing.site = i
		swing["target"] = target
		_dirty[i] = true
		print("[earth_house] ", JSON.stringify(swing))
		break
	return swing


func _physics_process(_delta: float) -> void:
	_clock += 1
	for i in houses.size():
		var home: Home = houses[i]
		if home.phase != Home.SLEEP and _clock % 2 == 0:
			home.tick()
			# A floor can lose a second bearing while settling on another
			# slab. Restore free-fall damping when the support moves away.
			for group in home.moving:
				var body: RigidBody3D = group.body
				if body.position.y > 1.2 and body.linear_damp > 1.0 and body.linear_velocity.y < -0.5:
					body.linear_damp = 0.55
					body.angular_damp = 1.9
			if _clock % 4 == 0 or home.phase == Home.SLEEP:
				_dirty[i] = true
		if not _dirty.has(i):
			continue
		_dirty.erase(i)
		var snapshot := home.snapshot()
		if reports[i].removed != snapshot.poses.size() / 2:
			update_walls(i, snapshot.hp)
		var packet := pack_state(i, snapshot)
		_frames[i] = packet
		reports[i] = packet.stats
		changed.emit(packet)


func join_frames() -> Array:
	return _frames.filter(func(packet): return not packet.is_empty())


# Full frames per active house, centimetres and 1/10000 radians. A final
# reliable frame is retained for new clients. No serialized Godot objects.
func pack_state(index: int, state: Dictionary) -> Dictionary:
	var raw: PackedByteArray = state.hp.duplicate()
	var n := raw.size()
	var poses: PackedVector3Array = state.poses
	var removed := poses.size() / 2
	raw.resize(n + removed * STRIDE)
	for j in removed:
		for k in 6:
			var v := poses[2*j + k/3][k%3]
			raw.encode_s16(n + j*STRIDE + k*2, clampi(roundi(v * (100 if k < 3 else 10000)), -32768, 32767))
	var blob := Marshalls.raw_to_base64(raw.compress(FileAccess.COMPRESSION_FASTLZ))
	var stats := {"site":index, "name":TITLES[index], "count":n, "hits":state.hits,
		"removed":removed, "moving":state.moving, "phase":state.phase, "lost":state.lost,
		"decks":state.decks, "roofs":state.roofs, "bakes":state.bakes, "packed":state.packed,
		"digest":blob.sha256_text()}
	return {"stats":stats, "blob":blob}


func receive(packet: Dictionary) -> void:
	var stats: Dictionary = packet.stats
	var index := int(stats.site)
	if index < 0 or index >= views.size():
		return
	var n: int = plans[index].count
	var removed := int(stats.removed)
	var blob := String(packet.blob)
	if removed < 0 or removed > n or n != stats.count or blob.sha256_text() != stats.digest:
		return
	var size := n + removed * STRIDE
	var raw := Marshalls.base64_to_raw(blob).decompress(size, FileAccess.COMPRESSION_FASTLZ)
	if raw.size() != size:
		return
	var hp := raw.slice(0, n)
	if hp.count(0) != removed:
		return
	var poses := PackedVector3Array()
	poses.resize(removed*2)
	for j in removed:
		for k in 2:
			var p := n + j*STRIDE + k*6
			poses[j*2+k] = Vector3(raw.decode_s16(p),raw.decode_s16(p+2),raw.decode_s16(p+4)) / (100.0 if k == 0 else 10000.0)
	if reports[index].removed != removed:
		update_walls(index, hp)
	views[index].draw({"hp":hp, "poses":poses, "taken":[]})
	reports[index] = stats
