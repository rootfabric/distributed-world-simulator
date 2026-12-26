extends Node3D
## One authority for free objects. Inventory owns existence, FABRIC owns the
## compound shape. Regional M4 leases select the single solver for each body.
const Compiler = preload("res://scripts/world/earth/earth_fabric_compiler.gd")
const Materials = preload("earth_item_materials.gd")
const Grips = preload("res://scripts/characters/grip_profiles.gd")
const Soil = preload("res://scripts/world/earth/earth_excavation.gd")
const Section = preload("res://scripts/research/fabric_planet/falling_section.gd")
const Rock = preload("hill/rock_body.gd")
const Field = Soil.Field
const G := 9.81
const Station = preload("earth_station.gd")
const MoonSite = preload("res://scripts/world/moon_range/site.gd")
var station: Station
var planet_center := Field.CENTER
var gravity := G
var soil: Soil
var ground: StaticBody3D
var bodies := {}
var regional = null
var query_only := false
var solver_only := false
var _last := {}
var _frame := 0
signal changed(packet: Dictionary)
signal support_removed(center: Vector3, radius: float)


func setup(source: Soil, collider: StaticBody3D) -> void:
	soil = source
	if soil.field.lunar_chart != null:
		planet_center = soil.map.center
		gravity = MoonSite.G
	elif OS.get_environment("DWS_EARTH_MVP") == "1":
		var area := preload("earth_mvp_range.gd").new()
		add_child(area)
		area.setup_server(soil.map)
		station = area.station
		station.lost_support.connect(_wake)
		station.lost_support.connect(support_removed.emit)
	ground = collider
	soil.rigid_items = true
	soil.item_line_clear = line_clear
	soil.excavated.connect(_wake)


func watch_supports(solid: StaticBody3D) -> void:
	# A sleeping object does not necessarily receive shape-exited when the
	# static body survives. Catch removal before Godot invalidates the RID.
	solid.child_exiting_tree.connect(_removed_shape)


func _removed_shape(node: Node) -> void:
	if is_inside_tree() and node is CollisionShape3D and node.shape is BoxShape3D:
		_wake(node.global_position,node.shape.size.length()*0.5)


func _wake(center: Vector3, radius: float) -> void:
	for entry in bodies.values():
		var body: RigidBody3D = entry.body
		if body.freeze:
			continue
		if body.position.distance_to(center) < radius + 1.5:
			body.sleeping = false
			entry.quiet = 0
			entry.erase("settle_pose")


func restore_contacts(scope: String, previous: Dictionary) -> void:
	const Movement = preload("res://scripts/runtime/networked_gameplay/services/player_movement_service.gd")
	for entry in bodies.values():
		var body: RigidBody3D = entry.body
		if body.freeze:
			continue
		var p: Vector3 = soil.map.inverse(body.position)
		var radius: float = entry.radius
		var restored := p
		var size: Vector3 = Materials.bounds(entry.release.key)
		var bounds: AABB = body.transform*AABB(-size*0.5,size)
		var up: Vector3 = soil.map.basis(p.x,p.z).y
		var extent := up.abs().dot(bounds.size)*0.5
		if scope != "buildings" and p.y < extent-0.015 and Soil.overlaps_cut(bounds,previous):
			restored.y = extent + 0.05
		elif scope == "voxels":
			continue
		# The movement boxes include a 25 cm player margin. Test the actual
		# item's extents with a small tolerance for normal resting contacts.
		var feet := restored - Vector3.UP*extent
		var margin := Vector2(bounds.size.x,bounds.size.z)*0.5 - Vector2.ONE*0.265
		var clear := Movement.clear_of_walls(feet,2*extent,margin)
		if clear != feet:
			restored = clear + Vector3.UP*(radius+0.05)
		if restored != p:
			body.position = soil.map.point(restored.x,restored.y,restored.z)
			body.linear_velocity = Vector3.ZERO
			body.angular_velocity = Vector3.ZERO
		body.sleeping = false
		entry.quiet = 0


func update_release(id: String, next: Dictionary) -> void:
	var entry: Dictionary = bodies[id]
	entry.release = next
	var body: RigidBody3D = entry.body
	var kg: float = entry.dry_kg + next.get("extra_kg", 0.0)
	if kg != body.mass:
		body.constant_force *= kg / body.mass
		body.mass = kg
		entry.model.kg = kg
		body.sleeping = false
		entry.quiet = 0


func reconcile(items: Dictionary) -> void:
	# Called only with a committed M4 world set, never a pending transaction.
	for id in bodies.keys():
		var entry: Dictionary = bodies[id]
		if items.has(id) and items[id] == entry.release:
			continue
		var body: RigidBody3D = entry.body
		# A cargo change must not replay a throw or teleport a moving body.
		if items.has(id):
			var next: Dictionary = items[id]
			var prior: Dictionary = entry.release
			if next.key == prior.key and next.at == prior.at and next.launch == prior.launch:
				update_release(id, next)
				continue
		var center := body.position
		if regional != null:
			regional.revoke(id)
		body.free()
		bodies.erase(id)
		soil.item_poses.erase(id)
		# Godot can keep neighbours asleep after a static or sleeping
		# support is freed. Wake the stack explicitly, including upper tiers.
		_wake(center,entry.radius)
		support_removed.emit(center,entry.radius)
	for id in items:
		if not bodies.has(id):
			_spawn(id,items[id])
			if regional != null and bodies.has(id):
				regional.release_item(id)


func _spawn(id: String, item: Dictionary) -> void:
	var body := RigidBody3D.new()
	var model := Compiler.build(item.key,body)
	if not model.success:
		body.free()
		push_error("FABRIC_COMPILE_FAILED " + id)
		return
	var dry_kg := body.mass
	body.mass += float(item.get("extra_kg", 0.0))
	model.kg = body.mass
	var at: Transform3D = item.at
	var p := at.origin
	var basis: Basis = soil.map.basis(p.x,p.z)
	body.transform = Transform3D(basis*at.basis,soil.map.point(p.x,p.y,p.z))
	body.gravity_scale = 0
	body.constant_force = -basis.y * gravity * body.mass
	body.continuous_cd = true
	body.linear_damp = 0.12
	body.angular_damp = 1.05
	body.contact_monitor = true
	body.max_contacts_reported = 24
	body.set_meta("earth_item",id)
	if item.launch > 0:
		var speed: float = (Grips.PROFILES[item.key].range-0.55)/0.55
		body.linear_velocity = -body.basis.z*speed + basis.y*1.1
		body.angular_velocity = body.basis.x * -4.0
	var size: Vector3 = Materials.bounds(item.key)
	bodies[id] = {"body":body,"dry_kg":dry_kg,"release":item,"radius":size.length()*0.5,"quiet":0,
		"terrain":0,"wall":0,"debris":0,"other":0,"strikes":0,"model":model,
		"anchor":body.position,"stack":false}
	if query_only:
		body.freeze = true
		body.contact_monitor = false
		soil.item_poses[id] = at
	body.body_entered.connect(_contact.bind(id))
	body.body_shape_exited.connect(_lost_contact.bind(id))
	add_child(body)


func _lost_contact(_rid: RID, _other: Node, _index: int, _local: int, id: String) -> void:
	# A compacted pile can lose one shape while retaining its StaticBody.
	# Never mutate the solver while it is flushing its contact callbacks.
	if bodies.has(id):
		bodies[id].lost_contact = true


func _contact(other: Node, id: String) -> void:
	if not bodies.has(id) or not is_instance_valid(other):
		return
	var entry: Dictionary = bodies[id]
	if other == ground:
		entry.terrain += 1
	elif other.has_meta("earth_item") or other.has_meta("earth_cube"):
		entry.other += 1
	elif other is Section or other.has_meta("earth_pile"):
		entry.debris += 1
		entry.stack = true
	elif other.has_meta("earth_wall"):
		entry.wall += 1


func line_clear(from: Vector3, to: Vector3, target: String) -> bool:
	# Sweep a grip rather than a zero-width line through a mortar seam.
	var query := PhysicsShapeQueryParameters3D.new()
	var grip := SphereShape3D.new()
	grip.radius = 0.025
	query.shape = grip
	query.transform.origin = from
	query.motion = to-from
	# Soil is checked analytically by Support.clear_segment. The shaft
	# of a resting shovel is thinner than this clearance radius.
	var ignored: Array[RID] = [ground.get_rid()]
	if bodies.has(target):
		ignored.append(bodies[target].body.get_rid())
	if station != null and target.begins_with(Station.PREFIX):
		station.exclude_target(target, ignored)
	query.exclude = ignored
	var space := get_world_3d().direct_space_state
	var fractions := space.cast_motion(query)
	return fractions.size() == 2 and fractions[0] >= 1.0


# Identify the nearest physical collider once for both tools. A probe also
# compares this contact with terrain and the detailed FABRIC house plans.
func trace_object(from: Vector3, to: Vector3) -> Dictionary:
	var ray := PhysicsRayQueryParameters3D.create(from,to)
	ray.hit_from_inside = true
	var result := get_world_3d().direct_space_state.intersect_ray(ray)
	if result.is_empty():
		return {}
	var body: Node = result.collider
	if body is Rock:
		return {"id":"rock/"+body.key,"target":"rock","point":result.position,"body":body}
	for tag in ["earth_fixture","earth_chest","earth_item"]:
		if not body.has_meta(tag):
			continue
		var id: String = body.get_meta(tag)
		var target := "item"
		if tag == "earth_fixture":
			target = id.get_slice("/",0)
		elif tag == "earth_chest":
			target = "chest"
		return {"id":id,"target":target,"point":result.position}
	return {}


func apply_hit(contact: Dictionary, direction: Vector3, damage: int, mass := 0.0, speed := 0.0) -> void:
	var id: String = contact.id
	if contact.target == "chest":
		return # The item graph owns storage and the lifetime of the chest.
	if contact.target == "rock":
		# Hill owns extraction and its material ledger. A shot transfers
		# momentum without creating any mining yield.
		if mass > 0:
			if query_only:
				regional.physics.hit(contact,direction,damage,mass,speed)
			else:
				_push_round(contact.body,direction,mass,speed,contact.point)
		return
	if contact.target != "item":
		station.strike(id,damage)
		return
	if not bodies.has(id):
		return
	var entry: Dictionary = bodies[id]
	var body: RigidBody3D = entry.body
	if regional != null and body.freeze:
		regional.forward_hit(contact,direction,damage,mass,speed)
		return
	body.sleeping = false
	if mass > 0:
		_push_round(body,direction,mass,speed,contact.point)
	else:
		body.apply_impulse((direction+Vector3.UP*0.27)*4.2*body.mass,contact.point-body.position)
	entry.strikes += 1
	entry.quiet = 0


func _push_round(body: RigidBody3D, direction: Vector3, mass: float, speed: float, point: Vector3) -> void:
	var velocity := minf(mass*speed/(mass+body.mass),12.0)
	body.apply_impulse(direction*velocity*body.mass,point-body.position)


func hit(from: Vector3, direction: Vector3, reach: float) -> String:
	var contact := trace_object(from,from+direction*reach)
	if contact.is_empty() or soil.trace(from,direction,from.distance_to(contact.point)).is_finite():
		return ""
	apply_hit(contact,direction,1)
	return contact.id


var logging = null


func project_body(id: String) -> void:
	var body: RigidBody3D = bodies[id].body
	var geo: Vector3 = soil.map.inverse(body.position)
	var axes: Basis = soil.map.basis(geo.x,geo.z)
	soil.item_poses[id] = Transform3D(axes.transposed()*body.basis,geo)


func _physics_process(_delta: float) -> void:
	_frame += 1
	var points := []
	for id in bodies:
		var entry: Dictionary = bodies[id]
		var body: RigidBody3D = entry.body
		if body.freeze:
			continue
		var p := body.position
		if entry.erase("lost_contact"):
			body.sleeping = false
			entry.quiet = 0
		points.append(p)
		if entry.stack and p.distance_to(entry.anchor) > 0.10:
			support_removed.emit(entry.anchor,entry.radius)
			entry.stack = false
		if not entry.stack:
			entry.anchor = p
		if not body.sleeping:
			var up := (p-planet_center).normalized()
			if (up + body.constant_force.normalized()).length_squared() > 1e-12:
				body.constant_force = -up*gravity*body.mass
			var slow := body.linear_velocity.length_squared() < 0.0004 and body.angular_velocity.length_squared() < 0.004
			entry.quiet = entry.quiet+1 if slow and body.get_contact_count() > 0 else 0
			# A compound resting on a voxel seam can alternate between two
			# contact normals. Measure drift as well as instantaneous speed.
			if regional!=null and body.get_contact_count()>0 and body.linear_velocity.length_squared()<0.01:
				var anchor: Transform3D = entry.get("settle_pose",body.transform)
				if (anchor.origin.distance_squared_to(p)>0.000016
						or anchor.basis.get_rotation_quaternion().angle_to(body.basis.get_rotation_quaternion())>0.04):
					entry.erase("settle_pose")
				if not entry.has("settle_pose"):
					entry["settle_pose"] = body.transform
					entry["settle_frame"] = _frame
				elif _frame-entry.settle_frame>=90 and body.angular_velocity.length_squared()<0.09:
					entry.quiet = 45
			else:
				entry.erase("settle_pose")
			if entry.quiet >= 45:
				entry.erase("settle_pose")
				body.sleeping = true
		if body.sleeping and entry.get("rest_at") == body.transform:
			continue
		entry["rest_at"] = body.transform if body.sleeping else null
		project_body(id)
	if logging != null:
		for piece in logging.colliders.values():
			if piece is RigidBody3D:
				points.append(piece.position)
		for log_body in logging.falling.values():
			if not log_body.freeze:
				points.append(log_body.position)
	if regional != null:
		regional.step(points)
	ground.focus_bodies(points,soil)
	if _frame % 3 == 0:
		var packet := snapshot()
		if packet != _last:
			soil.update_item_obstacles(packet.objects,soil.item_poses)
			_last = packet
			changed.emit(packet)


func snapshot() -> Dictionary:
	var rows := {}
	for id in bodies:
		if not soil.item_poses.has(id):
			continue
		var entry: Dictionary = bodies[id]
		var body: RigidBody3D = entry.body
		if body.freeze and entry.has("projection"):
			rows[id] = entry.projection
			continue
		var at: Transform3D = soil.item_poses[id]
		var p := (at.origin * 1000.0).round()
		var q := at.basis.get_rotation_quaternion()
		var model: Dictionary = entry.model
		rows[id] = {"key":entry.release.key,"mm":[int(p.x),int(p.y),int(p.z)],"q":[roundi(q.x*100000),roundi(q.y*100000),
			roundi(q.z*100000),roundi(q.w*100000)],"rest":body.sleeping,"speed_mm":roundi(body.linear_velocity.length()*1000),
			"ground":entry.terrain,"wall":entry.wall,"debris":entry.debris,"other":entry.other,
			"strikes":entry.strikes,"material":model.material,"parts":model.parts,"bonds":model.bonds,"grams":roundi(model.kg*1000)}
		if regional != null:
			rows[id]["owner"] = "A" if body.freeze and not query_only else regional.role
			rows[id]["lease"] = regional.epochs.get(id,0)
	return {"objects":rows,"fixtures":station.damage if station != null else {}}
