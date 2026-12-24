extends Node3D

# A single drawing is shared by picking, collision and both client projections.
const Sight = preload("earth_sight.gd")
const Plan = preload("res://scripts/world/earth/earth_building_plan.gd")
const MeshBatch = preload("res://scripts/research/fabric_planet/house_mesh.gd")
const Home = preload("res://scripts/world/earth/earth_fabric_house.gd")
const Movement = preload("res://scripts/runtime/networked_gameplay/services/player_movement_service.gd")
const SITES := [Vector3(-6.6, 0, -10), Vector3(6.6, 0, -12), Vector3(18, 0, -18)]
const TITLES := ["Кирпичный дом", "Бетонный дом", "Башня", "Каменная пятиэтажка", "Бетонная пятиэтажка", "Стальная пятиэтажка"]
const Row = preload("earth_tower_row.gd")
var towers := Row.new()
const REACH := 3.3
const INTERVAL_MS := 580
const STRIDE := 18
const CRUSHED := 255 # HP 1..100 attached, 0 loose with pose, 255 gone.
const Ground = preload("res://scripts/world/earth/earth_terrain_collider.gd")
const Excavation = preload("res://scripts/world/earth/earth_excavation.gd")
var _ground: Ground
var _soil: Excavation
var objects = null
var probes = null
var _undermined := [0,0,0]
signal changed(packet: Dictionary)
signal mounts_changed(site: int)
var workshop_sites := []
var _wall_obstacles := {}
var _fallen_boxes := {}
var workshop_pick: Callable
var workshop_strike: Callable
var mount_masks: Array[PackedByteArray] = []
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
const BuildingLink = preload("earth_building_link.gd")
var region: BuildingLink


func setup(authority: bool,continuous_floor := false) -> void:
	set_physics_process(authority)
	if authority:
		changed.connect(func(packet: Dictionary): mounts_changed.emit(int(packet.stats.site)))
		_ground = Ground.new()
		add_child(_ground)
		_ground.set_meta("ground",true)
		_ground.setup(continuous_floor)
	for index in SITES.size():
		var plan := Plan.new(index)
		plans.append(plan)
		reports.append({"site":index, "name":TITLES[index], "count":plan.count, "hits":0,
			"removed":0, "moving":0, "lost":0, "phase":0, "digest":"intact"})
		_frames.append({})
		var hp := PackedByteArray()
		hp.resize(plan.count)
		hp.fill(100)
		mount_masks.append(hp)
		if region!=null:
			region.home(self,index,hp,PackedVector3Array(),PackedInt32Array())
		elif authority:
			houses.append(_new_house(index))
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
	for i in Row.SITES.size():
		reports.append({})
	add_child(towers)
	towers.setup(authority and region==null)
	if region!=null:
		towers.set_process(false)
	elif authority:
		towers.flush()
	_active = true


func _new_house(index: int) -> Home:
	var home := Home.new()
	home.position = SITES[index]
	add_child(home)
	home.setup(plans[index],false)
	home.shell.set_meta("earth_wall",true)
	home.shell.physics_material_override = preload("earth_item_materials.gd").surface("stone")
	home.pile.physics_material_override = home.shell.physics_material_override
	home.pile.set_meta("earth_pile",true)
	if objects != null:
		objects.watch_supports(home.pile)
		objects.watch_supports(home.shell)
	return home


# A replacement is represented once by the workshop on both peers. Keep the
# FABRIC model dormant for undo, including late join and range reinitialisation.
func set_workshop_sites(ids: Array) -> void:
	var previous := workshop_sites
	workshop_sites = ids.duplicate()
	if region != null and previous != ids:
		region.command({"op":"workshop_sites","ids":workshop_sites})
		for site in region.supports:
			for body in region.supports[site].values():
				body.process_mode = Node.PROCESS_MODE_DISABLED if (-1-site) in ids else Node.PROCESS_MODE_INHERIT
	for i in SITES.size():
		var replaced := (-1-i) in ids
		if not replaced and (-1-i) not in previous:
			continue
		if not views.is_empty():
			views[i].visible = not replaced
		if not houses.is_empty():
			houses[i].process_mode = Node.PROCESS_MODE_DISABLED if replaced else Node.PROCESS_MODE_INHERIT
		_sync_walls(i)
	for i in towers.frames.size():
		var id := -1-Row.FIRST-i
		if id in ids or id in previous:
			towers.frames[i].set_replaced(id in ids)
			if not towers.models.is_empty():
				towers.models[i].process_mode = Node.PROCESS_MODE_DISABLED if id in ids else Node.PROCESS_MODE_INHERIT


func reset_range(scope: String, replica := false) -> bool:
	if scope not in ["voxels","buildings","all"]:
		return false
	var previous: Dictionary = _soil.field.cuts
	var ground := scope != "buildings"
	var rebuild := scope != "voxels"
	if ground:
		if replica:
			_soil._replace({},0)
		elif not _soil.reset_terrain():
			return false
	if probes != null:
		probes.active.clear()
	if rebuild:
		towers.rebuild()
		for i in houses.size():
			houses[i].free()
			houses[i] = _new_house(i)
			_undermined[i] = 0
		if not workshop_sites.is_empty():
			set_workshop_sites(workshop_sites)
		# A rebuilt wall still needs a real bearing when the operator
		# explicitly chose to leave the excavation in place.
		_rebuild_ground({})
	else:
		towers.lift_buried(previous)
		for i in houses.size():
			if (-1-i) not in workshop_sites and houses[i].lift_buried_debris(previous):
				_activate(i)
	towers.flush()
	for i in houses.size():
		_publish(i)
	if objects != null:
		objects.restore_contacts(scope,previous)
	return true


func bind_terrain(soil: Excavation) -> void:
	_soil = soil
	soil.rebuilt.connect(_rebuild_ground)
	soil.excavated.connect(_wake_debris)
	_rebuild_ground(soil.tiles)


func enable_objects() -> void:
	probes = preload("res://scripts/world/earth/earth_probe.gd").new()
	objects = preload("res://scripts/world/earth/earth_fabric_space.gd").new()
	add_child(objects)
	objects.setup(_soil,_ground)
	if region!=null:
		for live in region.supports.values():
			for body in live.values():
				objects.watch_supports(body)
	else:
		towers.watch_items(objects)
	objects.support_removed.connect(_wake_debris)
	for home: Home in houses:
		objects.watch_supports(home.pile)
		objects.watch_supports(home.shell)


func add_focus(points: Array) -> void:
	# Keep support data loaded even when the player leaves a falling section.
	points.append_array(SITES)
	points.append_array(Row.SITES)
	var chunks := {}
	for home: Home in houses:
		for group in home.moving:
			var p: Vector3 = group.body.global_position
			chunks[Excavation.Field.chunk_of(p)] = p
		for id in home.clusters:
			var cluster: Dictionary = home.clusters[id]
			if id == cluster.ids[0]:
				var p: Vector3 = home.position + cluster.at.origin
				chunks[Excavation.Field.chunk_of(p)] = p
	points.append_array(chunks.values())


func _bearing(at: Transform3D, dims: Vector3) -> bool:
	# Require ground under at least a quarter of the footprint. A small
	# nick at one edge should not bring down an entire concrete pier.
	var solid := 0
	var nx := maxi(3,ceili(dims.x/0.15))
	var nz := maxi(3,ceili(dims.z/0.15))
	for z in nz:
		for x in nx:
			var probe := Vector3(((x+0.5)/nx-0.5)*dims.x,-dims.y*0.5-0.025,
				((z+0.5)/nz-0.5)*dims.z)
			if _soil.distance(at*probe) <= 0:
				solid += 1
				if solid*4 >= nx*nz:
					return true
	return false


func _rebuild_ground(updated: Dictionary) -> void:
	_ground.rebuild(updated,_soil.tiles)
	towers.foundations()
	for i in houses.size():
		if (-1-i) in workshop_sites:
			continue
		var home: Home = houses[i]
		var plan: Plan = plans[i]
		var changed_base := false
		for id in plan.count:
			if not home.hp[id] or not plan.seats[id].is_empty():
				continue
			var at := home.transform*plan.pose[id]
			var dims := plan.size[id]
			if at.origin.y - dims.y*0.5 > 0.03 or _bearing(at,dims):
				continue
			home._remove(id,Vector3.ZERO,"support")
			_undermined[i] += 1
			changed_base = true
		if changed_base:
			_activate(i)


func _activate(i: int) -> void:
	var home: Home = houses[i]
	home.age = 0
	home.quiet = 0
	home.revision += 1
	home.phase = Home.BREAK
	home._compile()
	_dirty[i] = true


func _wake_debris(center: Vector3, radius: float) -> void:
	if region!=null:
		region.command({"op":"wake","center":center,"radius":radius})
		return
	towers.disturb(center,radius)
	# Only new edits wake piles. Streaming a previously visited page is
	# not a second impact. Recheck the load graph if a pile was a prop.
	for i in houses.size():
		if (-1-i) in workshop_sites:
			continue
		var home: Home = houses[i]
		var point := center - home.position
		var disturbed := false
		for id in home.clusters.keys():
			if not home.clusters.has(id):
				continue
			var c: Dictionary = home.clusters[id]
			if id != c.ids[0]:
				continue
			var bounds: AABB = c.at*AABB(-c.dims*0.5,c.dims)
			if point.distance_to(point.clamp(bounds.position,bounds.end)) <= radius+0.08:
				home._unpack(c,-1,Vector3.ZERO,false)
				home._wake_above(bounds,true)
				disturbed = true
		for group in home.moving:
			var body: RigidBody3D = group.body
			var box: AABB = body.transform*AABB(-group.dims*0.5,group.dims)
			if point.distance_to(point.clamp(box.position,box.end)) <= radius+0.08:
				body.sleeping = false
				body.linear_damp = 0.55
				body.angular_damp = 1.9
				home.quiet = 0
				home.age = 0
		if disturbed:
			_activate(i)


func _exit_tree() -> void:
	if _active:
		Movement.earth_walls.clear()
		Movement.earth_floor = null


func update_walls(index: int, hp: PackedByteArray, rest := PackedVector3Array(), taken := PackedInt32Array()) -> void:
	var plan: Plan = plans[index]
	var obstacles: Array[AABB] = []
	var fallen: Array[AABB] = []
	var cursor := 0
	for id in plan.count:
		var at := plan.pose[id]
		if not hp[id]:
			if rest.is_empty() or id in taken:
				continue
			# Match the decoded frame on both prediction and authority.
			var angles := (rest[cursor+1]*10000).round()/10000
			at = Transform3D(Basis.from_euler(angles),(rest[cursor]*100).round()/100)
			cursor += 2
		var dims := plan.size[id]
		var box := at * AABB(-dims * 0.5, dims)
		if not hp[id]:
			fallen.append(AABB(box.position+SITES[index],box.size))
		if box.position.y > 4.0:
			continue
		box.position += SITES[index]
		obstacles.append(AABB(box.position - Vector3(0.25, 0, 0.25), box.size + Vector3(0.5, 0, 0.5)))
	_wall_obstacles[index] = obstacles
	_fallen_boxes[index] = fallen
	_sync_walls(index)


# Keep the full last frame, including settled debris, even if the workshop
# replacement arrives before the building state on a joining client.
func _sync_walls(index: int) -> void:
	var key := Vector2(SITES[index].x,SITES[index].z)
	if (-1-index) in workshop_sites:
		Movement.earth_walls.erase(key)
	else:
		Movement.earth_walls[key] = _wall_obstacles[index]


func workshop_rubble(id: int) -> Array:
	var index := -1-id
	if index<SITES.size():
		return _fallen_boxes[index]
	var frame = towers.frames[index-Row.FIRST]
	var result := []
	for key in frame.stream.rows:
		var row: Array = frame.stream.rows[key]
		if key.begins_with("p") and row[1]:
			var pose: Transform3D = row[0]
			pose.origin += frame.position
			for box in row[2][1]:
				result.append(pose*box)
	return result


# Only the server picks a wall. The request supplies pitch and bounded eye offset.
func strike(actor: String, row: Dictionary, pitch: float, serial: int, sight := []) -> Dictionary:
	var now := Time.get_ticks_msec()
	var session: String = row.transport_session_id
	if serial <= int(_sequence.get(session, 0)):
		return {}
	_sequence[session] = serial
	if now - int(_last_ms.get(actor, -1000)) < INTERVAL_MS - 50:
		return {}
	_last_ms[actor] = now
	var aim := Sight.cast(row,pitch,sight,_soil,REACH)
	var eye: Vector3 = aim.eye
	var ray: Vector3 = aim.ray
	var reach: float = aim.limit
	var swing := {"actor":actor, "site":-1, "serial":serial}
	# Keep the existing session, serial, cooldown, sight and terrain gates.
	var mount := {}
	if workshop_pick.is_valid() and workshop_strike.is_valid():
		mount = workshop_pick.call(eye,ray,reach)
		if not mount.is_empty():
			reach = eye.distance_to(mount.at)
	if objects != null:
		var object_id: String = objects.hit(eye,ray,reach)
		if not object_id.is_empty():
			swing["item"] = object_id
			return swing
	if not mount.is_empty():
		if _soil==null or not _soil.trace(eye,ray,reach).is_finite():
			swing["workshop"] = workshop_strike.call(mount,Row.TOOL_J)
		return swing

	if region!=null:
		region.command({"op":"pick","until":Time.get_unix_time_from_system()+0.58,"swing":swing,"eye":eye,"ray":ray,"reach":reach})
		return {}
	return strike_segment(swing,eye,ray,reach)


func strike_segment(swing: Dictionary, eye: Vector3, ray: Vector3, reach: float) -> Dictionary:
	for i in houses.size():
		if (-1-i) in workshop_sites:
			continue
		var from: Vector3 = eye - SITES[i]
		if (absf(from.x) > 8.0 or absf(from.z) > 8.0) and houses[i].moving.is_empty() and houses[i].rest.is_empty():
			continue
		var house: Home = houses[i]
		var hit := house.plan.intersect(from, from + ray * reach, house.hp, 0.035, house.debris())
		if hit.x < 0:
			continue
		if _soil != null and _soil.trace(eye,ray,reach*hit.y).is_finite():
			continue
		var target := int(hit.x)
		house.shots += 1
		house.age = 0
		house.quiet = 0
		house.revision += 1
		house.preset = 2
		house.last_hit = -1
		house.crossed.clear()
		house.velocity = ray * (12.0 if i == 0 else 10.5)
		if house.hp[target]:
			house._impact(target)
		else:
			house.crush(target)
		house.phase = Home.BREAK
		swing.site = i
		swing["target"] = target
		_dirty[i] = true
		print("[earth_house] ", JSON.stringify(swing))
		break
	if swing.site<0:
		var contact := towers.intersect(eye,eye+ray*reach)
		if not contact.is_empty() and (_soil==null or not _soil.trace(eye,ray,eye.distance_to(contact.at)).is_finite()):
			swing.site = towers.impact(contact,ray,Row.TOOL_J)
			swing["target"] = contact.key
	return swing


func _physics_process(delta: float) -> void:
	if region!=null:
		region.process_frame(self)
	if probes != null:
		probes.step(self,delta)
	if region!=null:
		return
	towers.step(delta)
	_clock += 1
	for i in houses.size():
		if (-1-i) in workshop_sites:
			continue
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
		_publish(i)


func _publish(i: int) -> void:
	var home: Home = houses[i]
	_dirty.erase(i)
	var snapshot := home.snapshot()
	mount_masks[i] = snapshot.hp
	if home.phase == Home.SLEEP:
		update_walls(i,snapshot.hp,snapshot.poses,snapshot.taken)
	elif reports[i].phase == Home.SLEEP or reports[i].removed != snapshot.poses.size() / 2:
		update_walls(i,snapshot.hp)
	var packet := pack_state(i, snapshot)
	_frames[i] = packet
	reports[i] = packet.stats
	changed.emit(packet)


func join_frames() -> Array:
	var result := _frames.filter(func(packet): return not packet.is_empty())
	for frame in towers.frames:
		if frame.stream.revision>0:
			result.append(frame.stream.snapshot())
	return result


# Full frames per active house, centimetres and 1/10000 radians. A final
# reliable frame is retained for new clients. No serialized Godot objects.
func pack_state(index: int, state: Dictionary) -> Dictionary:
	var raw: PackedByteArray = state.hp.duplicate()
	for id in state.taken:
		raw[id] = CRUSHED
	var n := raw.size()
	var poses: PackedVector3Array = state.poses
	var removed := poses.size() / 2
	raw.resize(n + removed * STRIDE)
	var lowest := 0.0
	for j in removed:
		lowest = minf(lowest,roundi(poses[2*j].y*100)/100.0)
		for k in 3:
			raw.encode_s32(n+j*STRIDE+k*4,roundi(poses[2*j][k]*100))
			raw.encode_s16(n+j*STRIDE+12+k*2,roundi(poses[2*j+1][k]*10000))
	var blob := Marshalls.raw_to_base64(raw.compress(FileAccess.COMPRESSION_FASTLZ))
	var stats := {"site":index, "name":TITLES[index], "count":n, "hits":state.hits,
		"removed":removed, "crushed_parts":state.taken.size(), "moving":state.moving, "phase":state.phase, "lost":state.lost,
		"decks":state.decks, "roofs":state.roofs, "bakes":state.bakes, "packed":state.packed,
		"broken_joints":houses[index].broken_joints,
		"undermined":_undermined[index],"reactivated":state.wake,"lowest_m":lowest,
		"digest":blob.sha256_text()}
	return {"stats":stats, "blob":blob}


func receive(packet: Dictionary) -> void:
	var stats: Dictionary = packet.stats.duplicate()
	var index := int(stats.site)
	if index>=Row.FIRST and index<reports.size():
		if towers.frames[index-Row.FIRST].receive(packet):
			reports[index] = stats
			mounts_changed.emit(index)
		return
	if index < 0 or index >= plans.size():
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
	var taken := PackedInt32Array()
	for id in n:
		if hp[id] == CRUSHED:
			hp[id] = 0
			taken.append(id)
		elif hp[id] > 100:
			return
	if taken.size() != int(stats.get("crushed_parts",0)):
		return
	var poses := PackedVector3Array()
	poses.resize(removed*2)
	var lowest := 0.0
	for j in removed:
		var p := n + j*STRIDE
		poses[j*2] = Vector3(raw.decode_s32(p),raw.decode_s32(p+4),raw.decode_s32(p+8)) / 100.0
		poses[j*2+1] = Vector3(raw.decode_s16(p+12),raw.decode_s16(p+14),raw.decode_s16(p+16)) / 10000.0
		lowest = minf(lowest,poses[j*2].y)
	stats["lowest_m"] = lowest
	if stats.phase == Home.SLEEP:
		update_walls(index,hp,poses,taken)
	elif reports[index].phase == Home.SLEEP or reports[index].removed != removed:
		update_walls(index,hp)
	if region!=null:
		if stats.phase==Home.SLEEP or reports[index].removed!=removed or reports[index].phase==Home.SLEEP:
			region.home(self,index,hp,poses if stats.phase==Home.SLEEP else PackedVector3Array(),taken)
	else:
		views[index].draw({"hp":hp, "poses":poses, "taken":taken})
	reports[index] = stats
	mount_masks[index] = hp
	mounts_changed.emit(index)
