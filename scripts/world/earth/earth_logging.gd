extends "res://tools/treegen/trunk_space.gd"
## Authoritative Earth session. A resting log owns data, not a ticking body.
const Sight = preload("earth_sight.gd")
const Parts = Timber.Parts
const PANEL := Vector3(1,1,0.04)
const COST_L := 40.0
const Harvest = preload("earth_harvest.gd")
var inventory_graph
var outbox := {}
var remainder_ml := {}
var litres := {}
# Species -> kg. Legacy saves only retained litres at 0.5 kg/L.
var stock := {}
var logs := {}
var notches := {}
var colliders := {}
var serials := {}
var cooldown := {}
var gather_cooldown := {}
var next_id := 0
var changes := []
var sawdust := 0.0
var nearby := []
const PlanetTrees = preload("res://scripts/world/planetary/streaming/earth_trunks.gd")
var planet_source: Callable
var planet_roots := {}
var _saved_range := {}
var filename := ""
signal storage_failed


func _credit(actor: String, species: String, kg: float, delta: Dictionary) -> void:
	var key := Harvest.WOOD + species
	if not remainder_ml.has(actor):
		remainder_ml[actor] = {}
	var ml: float = kg * 1000000.0 / Harvest.density(species) + remainder_ml[actor].get(key,0.0)
	var units := floori(ml + 1e-8)
	remainder_ml[actor][key] = ml - units
	delta[key] = delta.get(key, 0) + units


func migrate_stock(actor: String) -> void:
	if not stock.has(actor):
		return
	var delta := {}
	for species in stock[actor]:
		_credit(actor, species, stock[actor][species], delta)
	Harvest.stage(outbox, actor, "timber", delta)
	stock.erase(actor)
	litres.erase(actor)
	save()


func _available_ml(actor: String) -> int:
	var units := 0
	for amount in Harvest.balance(inventory_graph, actor, Harvest.WOOD).values():
		units += int(amount)
	return units


func inventory(actor: String) -> Dictionary:
	var kg := 0.0
	for amount in stock.get(actor, {}).values():
		kg += float(amount)
	return {"litres":litres.get(actor, 0.0), "kg":kg}


func _consume_panel(actor: String) -> float:
	# Mix proportional quantities so volume and mass stay consistent.
	if inventory_graph != null:
		var owned := Harvest.balance(inventory_graph, actor, Harvest.WOOD)
		var delta := {}
		var left := roundi(COST_L * 1000)
		var mass := 0.0
		for key in owned:
			var units := mini(left, owned[key])
			left -= units
			delta[key] = -units
			mass += units * Harvest.density(key.trim_prefix(Harvest.WOOD)) / 1000000.0
		Harvest.stage(outbox, actor, "timber", delta)
		return mass
	var fraction: float = COST_L / litres[actor]
	var kg: float = inventory(actor).kg * fraction
	for species in stock[actor]:
		stock[actor][species] *= 1.0 - fraction
	litres[actor] -= COST_L
	if litres[actor] == 0.0:
		stock.erase(actor)
	return kg


func set_surface(profile: Grove.Soil.Relief) -> void:
	if builder._map.relief.key == profile.key:
		return
	for cell in active.keys():
		_remove(cell)
	_cache.clear()
	_last.clear()
	builder._map.relief = profile


func add_surface_contacts(points: Array) -> void:
	for cell in timber:
		points.append(tree_at(cell).pose.origin)
	for body in falling.values():
		points.append(body.position)
	for id in logs:
		points.append(colliders[id].position if colliders.has(id) else logs[id].at.origin)


# Timber is shared between terrain profiles. On restart preserve the
# distance above the source surface along the local planet radius.
func _rebase(p: Vector3, source: Grove.Map) -> Vector3:
	var up := (p - Grove.Map.CENTER).normalized()
	return p + up * (builder._map.surface(up) - source.surface(up))


func open(folder: String) -> bool:
	if DirAccess.make_dir_recursive_absolute(folder) != OK:
		return false
	filename = folder.path_join("earth-timber-v1.bin")
	if not FileAccess.file_exists(filename):
		return true
	var file := FileAccess.open(filename, FileAccess.READ)
	if not file:
		return false
	var state = file.get_var(false)
	if not state is Dictionary or not state.has_all(["version","trees","logs","next","waste"]) or state.version != 1:
		return false
	litres = state.get("litres",{})
	stock = state.get("stock", {})
	outbox = state.get("outbox", {})
	remainder_ml = state.get("remainder_ml", {})
	for actor in litres:
		if not stock.has(actor) and litres[actor] > 0.0:
			stock[actor] = {"legacy":litres[actor] * 0.5}
	logs = state.logs
	next_id = state.next
	sawdust = state.waste
	# Saves from before relief used the unmodified elevation map.
	var key = state.get("surface","base 0")
	if not key is String or not Grove.Soil.Relief.valid(key):
		return false
	var source: Grove.Map
	if key != builder._map.relief.key:
		source = Grove.Map.new()
		source.relief = Grove.Soil.Relief.new(key)
		for row in logs.values():
			row.at.origin = _rebase(row.at.origin,source)
	for cell in state.trees:
		var data: Dictionary = state.trees[cell]
		if data.has("planet_tree"):
			planet_roots[cell] = PlanetTrees.unpack(data.planet_tree)
			if source != null:
				var root: Transform3D = planet_roots[cell].pose
				root.origin = _rebase(root.origin, source)
				planet_roots[cell].pose = root
		else:
			# Old range saves only contain damage per bond. Recreate the
			# original stem before checking the number of bonds.
			var groups := {}
			builder._cluster(cell,Grove.SIMPLE,groups,true)
			if groups.is_empty():
				return false
			var original: Dictionary = groups[Grove.STAND][0]
			if data.has("range_tree"):
				var saved := PlanetTrees.unpack(data.range_tree)
				original.pose = Transform3D(saved.pose.basis,original.pose.origin)
			_saved_range[cell] = original
		var tree := tree_at(cell)
		if tree.is_empty():
			return false
		var wood := Timber.new(tree)
		if not data.has("range_tree") and _saved_range.has(cell) and data.levels.size() != wood.graph.bonds.size():
			# A transitional PLANET save may already use the new dimensions.
			var regenerated := {}
			builder._cluster(cell,Grove.SIMPLE,regenerated,false,true)
			if regenerated.is_empty():
				return false
			tree = regenerated[Grove.STAND][0]
			_saved_range[cell] = tree
			wood = Timber.new(tree)
		if data.levels.size() != wood.graph.bonds.size():
			return false
		timber[cell] = wood
		if data.has("notch"):
			notches[cell] = data.notch
		for i in data.levels.size():
			if data.levels[i] >= 1:
				wood.strike((i+1)*wood.step,1e8)
			else:
				wood.graph.bonds[i].damage = data.levels[i]
		if data.has("body"):
			_fall(cell,tree.pose,wood,data.direction)
			if source != null:
				data.body.origin = _rebase(data.body.origin,source)
			falling[cell].transform = data.body
			falling[cell].linear_velocity = data.linear
			falling[cell].angular_velocity = data.angular
			_pause(falling[cell])
	return true


func save() -> void:
	if filename.is_empty():
		return
	var trees := {}
	for cell in timber:
		var data := tree_packet(cell)
		if falling.has(cell):
			data.body = falling[cell].transform
			data.direction = falling[cell].get_meta("push")
			data.linear = falling[cell].get_meta("linear",falling[cell].linear_velocity)
			data.angular = falling[cell].get_meta("angular",falling[cell].angular_velocity)
		trees[cell] = data
	var file := FileAccess.open(filename + ".tmp",FileAccess.WRITE)
	if file == null:
		storage_failed.emit()
		return
	file.store_var({"version":1,"surface":builder._map.relief.key,"litres":litres,"stock":stock,"outbox":outbox,"remainder_ml":remainder_ml,"trees":trees,"logs":logs,"next":next_id,"waste":sawdust},false)
	file.flush()
	var status := file.get_error()
	file.close()
	if status != OK or DirAccess.rename_absolute(filename + ".tmp",filename) != OK:
		storage_failed.emit()


func _pause(body: RigidBody3D) -> void:
	body.set_meta("linear",body.linear_velocity)
	body.set_meta("angular",body.angular_velocity)
	body.freeze = true
	body.collision_layer = 0
	body.collision_mask = 0


func tree_at(cell: Vector2i) -> Dictionary:
	if planet_roots.has(cell):
		return planet_roots[cell]
	if _saved_range.has(cell):
		return _saved_range[cell]
	return super.tree_at(cell)


func _focus_planet(points: Array) -> void:
	if not planet_source.is_valid():
		return
	for cell in planet_roots.keys():
		if not active.has(cell) and not timber.has(cell):
			planet_roots.erase(cell)
	for p: Vector3 in points:
		if p.length() < 1900:
			continue
		var world := builder._map.anchor * (p - Grove.Map.CENTER)
		for rows: Dictionary in planet_source.call(world):
			for cell in rows:
				if active.has(cell):
					continue
				var row: Array = rows[cell]
				var pose: Transform3D = row[2]
				if pose.origin.distance_squared_to(world) > ENTER * ENTER:
					continue
				if not planet_roots.has(cell):
					planet_roots[cell] = PlanetTrees.local_tree(row, builder._map.anchor)
				_spawn(cell, planet_roots[cell].pose)


func update_players(points: Array) -> void:
	nearby = points
	for cell in falling:
		var body: RigidBody3D = falling[cell]
		var awake := _near(body.position, LEAVE)
		if not awake and not body.freeze:
			_pause(body)
		elif awake and body.freeze:
			body.freeze = false
			body.collision_layer = 1
			body.collision_mask = 1
			body.linear_velocity = body.get_meta("linear")
			body.angular_velocity = body.get_meta("angular")
			body.remove_meta("linear")
			body.remove_meta("angular")
			body.sleeping = false
	# A distant log must not keep its own neighbourhood awake.
	focus(points)
	_focus_planet(points)
	var persist := false
	for id in logs:
		var entry: Dictionary = logs[id]
		var body = colliders.get(id)
		if body is RigidBody3D:
			if entry.at != body.transform:
				entry.at = body.transform
				changes.append(packet(id))
				body.set_meta("dirty",true)
			if body.has_meta("dirty") and (body.sleeping or not _near(entry.at.origin,LEAVE)):
				persist = true
				body.remove_meta("dirty")
		if _near(entry.at.origin, LEAVE if colliders.has(id) else ENTER):
			if not colliders.has(id):
				_activate(id)
		elif colliders.has(id):
			_disable(id)
	if persist:
		save()


func _near(p: Vector3, limit: float) -> bool:
	for point: Vector3 in nearby:
		if point.distance_squared_to(p) <= limit * limit:
			return true
	return false


func _activate(id: int) -> void:
	var row: Dictionary = logs[id]
	var body: PhysicsBody3D
	if row.get("wall",false) or row.has("source"):
		body = StaticBody3D.new()
	else:
		var piece := RigidBody3D.new()
		var geo := builder._map.inverse(row.at.origin)
		piece.mass = row.kg
		piece.gravity_scale = 0
		piece.constant_force = -builder._map.basis(geo.x,geo.z).y * 9.81 * piece.mass
		piece.angular_damp = 3.0
		piece.continuous_cd = true
		body = piece
	body.transform = row.at
	body.physics_material_override = Materials.surface("wood")
	body.set_meta("timber_id", id)
	var shape := CollisionShape3D.new()
	var cylinder := CylinderShape3D.new()
	cylinder.height = row.length
	cylinder.radius = row.radius
	if row.get("wall",false):
		shape.shape = BoxShape3D.new()
		shape.shape.size = PANEL
	elif row.board:
		var box := BoxShape3D.new()
		box.size = Vector3(row.radius*2.5,row.length,row.radius*PI/2.5)
		shape.shape = box
	else:
		shape.shape = cylinder
	body.add_child(shape)
	add_child(body)
	colliders[id] = body


func _disable(id: int) -> void:
	colliders[id].free()
	colliders.erase(id)


func _expire(cell: Vector2i) -> void:
	if not falling.has(cell):
		return
	var body: RigidBody3D = falling[cell]
	if body.freeze or (not body.sleeping and (body.linear_velocity.length() > 0.15 or body.angular_velocity.length() > 0.1)):
		get_tree().create_timer(0.5, false, true).timeout.connect(_expire.bind(cell))
		return
	var tree := tree_at(cell)
	var wood: Timber = timber[cell]
	var length := Timber.length_m(tree.pose) - wood.cut
	var species := "oak" if tree.group == Grove.OAK else "pine"
	_add(body.transform, length, wood.detached_kg, species,false,tree.group,cell)
	super._expire(cell)
	save()


static func key(cell: Vector2i) -> String:
	return "tree/%d/%d" % [cell.x,cell.y]


func _add(at: Transform3D, length: float, kg: float, species: String, board := false, bark := -1, source = null) -> int:
	next_id += 1
	var radius := sqrt(kg / (PI * length * float(Parts.STOCK[species][0])))
	logs[next_id] = {"at":at,"length":length,"kg":kg,"species":species,"radius":radius,"board":board}
	if source != null:
		logs[next_id].source = source
	if bark >= 0:
		logs[next_id].bark = bark
	if _near(at.origin, ENTER):
		_activate(next_id)
	changes.append(packet(next_id))
	return next_id


static func pose_data(at: Transform3D) -> Array:
	var q := at.basis.get_rotation_quaternion()
	return [at.origin.x,at.origin.y,at.origin.z,q.x,q.y,q.z,q.w]


func packet(id: int) -> Dictionary:
	var row: Dictionary = logs[id]
	var data := {"id":str(id),"at":pose_data(row.at),"length":row.length,"radius":row.radius,
		"board":row.board,"kg":row.kg}
	if row.get("wall",false):
		data["wall"] = true
	else:
		data["bark"] = row.get("bark",Grove.OAK if row.species == "oak" else Grove.PINE)
	if row.has("source"):
		data["source"] = [row.source.x,row.source.y]
		data["cut"] = timber[row.source].cut
		if planet_roots.has(row.source):
			data["planet_tree"] = PlanetTrees.pack(planet_roots[row.source])
		else:
			data["range_tree"] = PlanetTrees.pack(tree_at(row.source))
	return data


func tree_packet(cell: Vector2i) -> Dictionary:
	var wood: Timber = timber[cell]
	var levels := []
	for edge in wood.graph.bonds:
		levels.append(edge.damage)
	var data := {"id":key(cell),"surface":builder._map.relief.key,"cell":[cell.x,cell.y],"cut":wood.cut,"levels":levels}
	if planet_roots.has(cell):
		data["planet_tree"] = PlanetTrees.pack(planet_roots[cell])
	else:
		data["range_tree"] = PlanetTrees.pack(tree_at(cell))
	if notches.has(cell):
		data["notch"] = notches[cell]
	if falling.has(cell):
		data["at"] = pose_data(falling[cell].transform)
	return data


func snapshot() -> Array:
	var frames := []
	for cell in timber:
		frames.append(tree_packet(cell))
	for id in logs:
		frames.append(packet(id))
	return frames


func act(actor: String, row: Dictionary, pitch: float, serial: int, sight: Array, soil, saw: bool, action := "", players := []) -> String:
	var now := Time.get_ticks_msec()
	var session: String = row.transport_session_id
	# Picking up the freshly cut piece is independent of the axe swing.
	var timers := gather_cooldown if action == "gather" else cooldown
	var interval := 120 if action == "gather" else 530
	if serial <= serials.get(session,0) or now - timers.get(actor,-1000) < interval:
		return ""
	serials[session] = serial
	timers[actor] = now
	var cast := Sight.cast(row,pitch,sight,soil,REACH)
	var end: Vector3 = cast.eye + cast.ray * cast.limit
	var hit := get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(cast.eye,end))
	if action == "wall":
		return build_wall(actor,cast,soil,players,hit)
	if action == "gather" and (hit.is_empty() or not hit.collider.has_meta("timber_id")):
		# Thin planks can be only a few pixels high. Aim assist still casts
		# from the eye, respecting the original reach and intervening bodies.
		var closest := 0.25
		for id in colliders:
			var piece: Dictionary = logs[id]
			if piece.get("wall",false):
				continue
			var axis: Vector3 = piece.at.basis.y * piece.length * 0.5
			var pair := Geometry3D.get_closest_points_between_segments(cast.eye,end,
				piece.at.origin-axis,piece.at.origin+axis)
			var gap := pair[0].distance_to(pair[1])
			if gap >= closest or cast.eye.distance_to(pair[1]) > cast.limit:
				continue
			var test := get_world_3d().direct_space_state.intersect_ray(
				PhysicsRayQueryParameters3D.create(cast.eye,pair[1]))
			if test.get("collider") == colliders[id]:
				hit = test
				closest = gap
	if hit.is_empty():
		return "Подойдите к стволу"
	if soil != null and soil.trace(cast.eye,cast.eye.direction_to(hit.position),cast.eye.distance_to(hit.position)).is_finite():
		return "Цель закрыта грунтом"
	if hit.collider.has_meta("timber_id"):
		var id: int = hit.collider.get_meta("timber_id")
		if logs[id].get("wall",false):
			return "Деревянная стенка"
		if action == "gather":
			return collect(actor,id)
		return process_log(id,hit.collider.to_local(hit.position).y,saw)
	if action == "gather":
		return "Наведите прицел на бревно или доску"
	if saw or not hit.collider.has_meta("cell"):
		return "Для распила нужно бревно"
	var target := strike(cast.eye,cast.ray)
	if target.is_empty():
		return ""
	var pose: Transform3D = tree_at(target.cell).pose
	var face: Vector3 = pose.basis.inverse() * (-cast.ray)
	face.y = 0
	face = face.normalized()
	notches[target.cell] = [target.state.height,face.x,face.z,target.state.damage]
	changes.append(tree_packet(target.cell))
	save()
	return "%s   %.2f м   %.0f Дж/кг" % [target.state.stage,target.state.height,target.state.work]


# Quantity belongs to the same durable snapshot as the consumed pieces.
func collect(actor: String, id: int) -> String:
	if not logs.has(id) or not colliders.has(id) or logs[id].get("wall",false):
		return ""
	var row: Dictionary = logs[id]
	var volume: float = 1000.0 * row.kg / Parts.STOCK[row.species][0]
	_disable(id)
	logs.erase(id)
	changes.append({"gone":str(id)})
	if inventory_graph != null:
		var delta := {}
		_credit(actor, row.species, row.kg, delta)
		Harvest.stage(outbox, actor, "timber", delta)
		save()
		return "Древесина +%.2f л" % volume
	litres[actor] = litres.get(actor,0.0) + volume
	if not stock.has(actor):
		stock[actor] = {}
	stock[actor][row.species] = stock[actor].get(row.species, 0.0) + row.kg
	save()
	return "Древесина +%.2f л   В рюкзаке %.2f л" % [volume,litres[actor]]


func build_wall(actor: String, cast: Dictionary, soil, players: Array, hit: Dictionary) -> String:
	var available: float = _available_ml(actor) / 1000.0 if inventory_graph != null else litres.get(actor,0.0)
	if available < COST_L:
		return "Нужно 40 л древесины"
	var foot: Vector3 = soil.trace(cast.eye,cast.ray,cast.limit)
	if not foot.is_finite() or (not hit.is_empty() and cast.eye.distance_to(hit.position)+0.08 < cast.eye.distance_to(foot)):
		return "Наведите прицел на свободную землю"
	var geo: Vector3 = soil.map.inverse(foot)
	var up: Vector3 = soil.map.basis(geo.x,geo.z).y
	var along: Vector3 = cast.ray.slide(up)
	if along.length_squared() < 0.01:
		return "Посмотрите чуть дальше"
	var at := Transform3D(Basis.looking_at(along.normalized(),up),foot + up * 0.5)
	for player: Vector3 in players:
		var local := at.affine_inverse() * player
		if absf(local.x)<0.8 and absf(local.z)<0.4 and local.y<0.55 and local.y> -2.3:
			return "Здесь стоит игрок"
	var query := PhysicsShapeQueryParameters3D.new()
	var box := BoxShape3D.new()
	box.size = PANEL - Vector3(0,0.10,0)
	query.shape = box
	query.transform = at
	if not get_world_3d().direct_space_state.intersect_shape(query,1).is_empty():
		return "Место занято"
	next_id += 1
	logs[next_id] = {"at":at,"wall":true,"board":false,"length":1.0,"radius":0.02,"kg":_consume_panel(actor)}
	_activate(next_id)
	changes.append(packet(next_id))
	save()
	return "Стенка   −40 л   Осталось %.2f л" % (available - COST_L)


func process_log(id: int, offset: float, saw: bool) -> String:
	if not logs.has(id) or logs[id].board:
		return "Готовые доски"
	var row: Dictionary = logs[id]
	var length: float = row.length
	if length < 0.52:
		return "Слишком короткое бревно"
	var mark := length * 0.5 if saw else clampf(length * 0.5 + offset,0.25,length-0.26)
	var area: float = row.kg / (length * Parts.STOCK[row.species][0])
	var blank := Parts.part(id,id,row.species,length,area)
	var pieces := Parts.cut(blank,mark)
	if pieces.size() != 3:
		return ""
	var at: Transform3D = colliders[id].transform
	var bark: int = packet(id).bark
	if row.has("source") and not row.has("bark"):
		bark = tree_at(row.source).group
	_disable(id)
	logs.erase(id)
	changes.append({"gone":str(id)})
	sawdust += pieces[2].mass
	var shift := -length * 0.5
	for i in 2:
		var piece: Dictionary = pieces[i]
		var center := at.translated_local(Vector3.UP * (shift + piece.length * 0.5))
		if saw:
			# Four boards per blank, preserving total volume after the kerf.
			var r := sqrt(area / (4.0 * PI))
			for j in 4:
				var delta := Vector3((j % 2 - 0.5) * 2.55*r,0,(floori(j/2.0)-0.5)*1.32*r)
				_add(center.translated_local(delta),piece.length,piece.mass/4.0,row.species,true,bark)
		else:
			_add(center,piece.length,piece.mass,row.species,false,bark)
		shift += piece.length + Parts.KERF
	save()
	return ("8 досок" if saw else "Брёвна") + "   %.2f + %.2f кг" % [pieces[0].mass,pieces[1].mass]


# The movement service operates in terrain chart coordinates. Use short
# spans so a diagonal log does not block its entire bounding rectangle.
func obstacles(chart) -> Array:
	var result := []
	for body in active.values():
		var shape: CylinderShape3D = body.get_child(0).shape
		var half := Vector3(shape.radius+0.25,shape.height*0.5,shape.radius+0.25)
		var center: Vector3 = chart.inverse(body.position)
		if planet_source.is_valid():
			# The x coordinate is measured along the spawn parallel.
			var latitude: float = Grove.Map.LAT - center.z / Grove.Map.SEA_R
			half.x *= cos(Grove.Map.LAT) / maxf(0.0001, absf(cos(latitude)))
		result.append(AABB(center-half,half*2))
	for id in colliders:
		var row: Dictionary = logs[id]
		if row.get("wall",false):
			var bounds: AABB = row.at * AABB(-PANEL*0.5,PANEL)
			bounds.position = chart.inverse(row.at.origin)-bounds.size*0.5
			result.append(bounds.grow(0.25))
			continue
		var count := ceili(row.length / 0.5)
		var half: Vector3 = Vector3.ONE * (row.radius + 0.25)
		for i in count:
			var p: Vector3 = row.at * (Vector3.UP * row.length * ((i+0.5)/count-0.5))
			result.append(AABB(chart.inverse(p)-half,half*2))
	return result
