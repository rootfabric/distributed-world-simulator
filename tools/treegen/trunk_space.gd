extends Node3D
## Local experiment only. All distances are in Earth Cartesian metres.
const Grove = preload("res://scripts/world/earth/earth_grove.gd")
const Timber = preload("trunk_wood.gd")
const Materials = preload("res://scripts/world/earth/earth_item_materials.gd")
const ENTER := 24.0
const LEAVE := 32.0
const REACH := 3.3
const SPAN := 4 # Four 8 m cells either side, including jitter and chart distortion.
const LIFETIME := 6.0

var builder := Grove.Builder.new()
var active := {}
var timber := {}
var falling := {}
var _cache := {}
var _last := []
var spawned := 0
var removed := 0


func tree_at(cell: Vector2i) -> Dictionary:
	# SIMPLE is the full tree lattice, without shrubs, grass or LOD thinning.
	var groups := {}
	builder._cluster(cell, Grove.SIMPLE, groups)
	return {} if groups.is_empty() else groups[Grove.STAND][0]


func focus(points: Array) -> void:
	# Call before motion. Include moving logs until they leave the trial.
	var sources := points.duplicate()
	for log_body in falling.values():
		if not log_body.freeze:
			sources.append(log_body.position)
	if sources == _last:
		return
	_last = sources
	var keep := {}
	var visited := {}
	for p: Vector3 in sources:
		var geo := builder._map.inverse(p)
		var center := Vector2i(((Vector2(geo.x, geo.z) - Grove.CENTER) / Grove.STEP).floor())
		for x in range(center.x - SPAN, center.x + SPAN + 1):
			for z in range(center.y - SPAN, center.y + SPAN + 1):
				var cell := Vector2i(x, z)
				if keep.has(cell):
					continue
				if not _cache.has(cell):
					_cache[cell] = tree_at(cell)
				var tree: Dictionary = _cache[cell]
				visited[cell] = tree
				if tree.is_empty():
					continue
				var pose: Transform3D = tree.pose
				var top := pose.origin + pose.basis.y.normalized() * _height(cell, pose)
				var nearest := Geometry3D.get_closest_point_to_segment(p, pose.origin, top)
				if p.distance_squared_to(nearest) <= ENTER * ENTER:
					keep[cell] = true
					if not active.has(cell):
						_spawn(cell, pose)
	_cache = visited
	for cell in active.keys():
		if keep.has(cell):
			continue
		var body: StaticBody3D = active[cell]
		var half: Vector3 = body.basis.y * body.get_meta("half_height")
		var retain := false
		for p: Vector3 in sources:
			var point := Geometry3D.get_closest_point_to_segment(p, body.position - half, body.position + half)
			if point.distance_squared_to(p) <= LEAVE * LEAVE:
				retain = true
				break
		if not retain:
			_remove(cell)


func _height(cell: Vector2i, pose: Transform3D) -> float:
	var wood: Timber = timber.get(cell)
	return wood.cut if wood != null and wood.cut > 0 else Timber.length_m(pose)


func _spawn(cell: Vector2i, pose: Transform3D) -> void:
	var body := StaticBody3D.new()
	var trunk := CylinderShape3D.new()
	trunk.height = _height(cell, pose)
	trunk.radius = Timber.radius(pose)
	var shape := CollisionShape3D.new()
	shape.shape = trunk
	body.add_child(shape)
	body.physics_material_override = Materials.surface("wood")
	body.basis = pose.basis.orthonormalized()
	body.position = pose.origin + body.basis.y * trunk.height * 0.5
	body.set_meta("half_height", trunk.height * 0.5)
	if not timber.has(cell) or timber[cell].cut == 0.0:
		body.set_meta("cell", cell)
	add_child(body)
	active[cell] = body
	spawned += 1


func _remove(cell: Vector2i) -> void:
	active[cell].free()
	active.erase(cell)
	removed += 1


func aim(eye: Vector3, direction: Vector3) -> Dictionary:
	var query := PhysicsRayQueryParameters3D.create(eye, eye + direction.normalized() * REACH)
	var result := get_world_3d().direct_space_state.intersect_ray(query)
	if result.is_empty() or not result.collider.has_meta("cell"):
		return {}
	var body: StaticBody3D = result.collider
	var h: float = body.to_local(result.position).y + body.get_meta("half_height")
	return {"cell":body.get_meta("cell"), "point":result.position, "height":h}


func strike(eye: Vector3, direction: Vector3, joules := Timber.TOOL_J) -> Dictionary:
	if not is_finite(joules) or joules <= 0:
		return {}
	var target := aim(eye, direction)
	if target.is_empty():
		return {}
	var cell: Vector2i = target.cell
	var tree := tree_at(cell)
	if not timber.has(cell):
		timber[cell] = Timber.new(tree)
	var wood: Timber = timber[cell]
	target.state = wood.strike(target.height, joules)
	if wood.cut > 0:
		_remove(cell)
		_spawn(cell, tree.pose)
		_fall(cell, tree.pose, wood, direction)
	return target


func _fall(cell: Vector2i, pose: Transform3D, wood: Timber, direction: Vector3) -> void:
	var log_body := RigidBody3D.new()
	var trunk := CapsuleShape3D.new()
	trunk.height = Timber.length_m(pose) - wood.cut
	trunk.radius = minf(Timber.radius(pose) * 0.86, trunk.height * 0.4)
	var half := trunk.height * 0.5
	log_body.basis = pose.basis.orthonormalized()
	log_body.position = pose.origin + log_body.basis.y * (wood.cut + half + 0.008)
	log_body.mass = wood.detached_kg
	# The crown is a contact proxy. Its volume must not shift the wood mass.
	log_body.center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	log_body.center_of_mass = Vector3.UP * (wood.log_center - wood.cut - half)
	log_body.physics_material_override = Materials.surface("wood")
	log_body.gravity_scale = 0
	log_body.constant_force = -log_body.basis.y * 9.81 * log_body.mass
	var capsule := CollisionShape3D.new()
	capsule.shape = trunk
	log_body.add_child(capsule)
	var crown := CollisionShape3D.new()
	var ball := SphereShape3D.new()
	ball.radius = half * 0.28
	crown.shape = ball
	crown.position.y = half * 0.75
	log_body.add_child(crown)
	add_child(log_body)
	var push := direction.slide(log_body.basis.y).normalized()
	if push.is_zero_approx():
		push = log_body.basis.z
	var axis := log_body.basis.y.cross(push).normalized()
	# The last fibres guide the initial rotation, then release the log.
	var lever := half - trunk.radius
	var pivot := HingeJoint3D.new()
	pivot.position = log_body.position - log_body.basis.y * lever
	pivot.basis = Basis.looking_at(-axis, log_body.basis.y)
	add_child(pivot)
	pivot.node_a = pivot.get_path_to(log_body)
	get_tree().create_timer(0.95, false, true).timeout.connect(pivot.queue_free)
	log_body.angular_velocity = axis * 0.65
	log_body.linear_velocity = push * (lever + log_body.center_of_mass.y) * 0.65
	log_body.set_meta("push",push)
	falling[cell] = log_body
	get_tree().create_timer(LIFETIME, false, true).timeout.connect(_expire.bind(cell))


func _expire(cell: Vector2i) -> void:
	if not falling.has(cell):
		return
	falling[cell].queue_free()
	falling.erase(cell)
