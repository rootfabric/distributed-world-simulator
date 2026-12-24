extends Node3D
## Local experiment only. All distances are in Earth Cartesian metres.
const Grove = preload("res://scripts/world/earth/earth_grove.gd")
const ENTER := 24.0
const LEAVE := 32.0
const REACH := 3.3
const SPAN := 4 # Four 8 m cells either side, including jitter and chart distortion.
const LIFETIME := 6.0

var builder := Grove.Builder.new()
var active := {}
var hits := {}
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
				if keep.has(cell) or hits.get(cell, 0) >= 2:
					continue
				if not _cache.has(cell):
					_cache[cell] = tree_at(cell)
				var tree: Dictionary = _cache[cell]
				visited[cell] = tree
				if tree.is_empty():
					continue
				var pose: Transform3D = tree.pose
				var nearest := Geometry3D.get_closest_point_to_segment(p, pose.origin, pose.origin + pose.basis.y)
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


func _spawn(cell: Vector2i, pose: Transform3D) -> void:
	var body := StaticBody3D.new()
	var trunk := CapsuleShape3D.new()
	trunk.height = pose.basis.y.length() * 0.78
	trunk.radius = clampf(trunk.height * 0.034, 0.14, 0.34)
	var shape := CollisionShape3D.new()
	shape.shape = trunk
	body.add_child(shape)
	body.basis = pose.basis.orthonormalized()
	body.position = pose.origin + body.basis.y * trunk.height * 0.5
	body.set_meta("half_height", trunk.height * 0.5)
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
	return {"cell":result.collider.get_meta("cell"), "point":result.position}


func strike(eye: Vector3, direction: Vector3) -> Dictionary:
	var target := aim(eye, direction)
	if target.is_empty():
		return {}
	var cell: Vector2i = target.cell
	hits[cell] = hits.get(cell, 0) + 1
	if hits[cell] == 1:
		return target
	var body: StaticBody3D = active[cell]
	var log_body := RigidBody3D.new()
	log_body.transform = body.transform
	log_body.mass = 150.0
	# Earth applies gravity along the local radial axis. Project gravity is zero.
	log_body.gravity_scale = 0
	log_body.constant_force = -body.basis.y * 9.81 * log_body.mass
	var capsule := body.get_child(0).duplicate() as CollisionShape3D
	log_body.add_child(capsule)
	var half: float = body.get_meta("half_height")
	var crown := CollisionShape3D.new()
	var ball := SphereShape3D.new()
	ball.radius = half * 0.28
	crown.shape = ball
	crown.position.y = half * 0.75
	log_body.add_child(crown)
	_remove(cell)
	add_child(log_body)
	var push := direction.slide(log_body.basis.y).normalized()
	if push.is_zero_approx():
		push = log_body.basis.z
	var axis := log_body.basis.y.cross(push).normalized()
	# Hinge the broken fibres to the ground. Without the pivot the trunk
	# spins about its centre and can land upside down.
	var pivot := HingeJoint3D.new()
	# Pivot above the bottom hemisphere so the cut end clears the ground.
	var lever: float = half - capsule.shape.radius - 0.08
	pivot.position = log_body.position - log_body.basis.y * lever
	pivot.basis = Basis.looking_at(-axis, log_body.basis.y)
	add_child(pivot)
	pivot.node_a = pivot.get_path_to(log_body)
	log_body.tree_exiting.connect(pivot.queue_free)
	log_body.angular_velocity = axis * 0.4
	log_body.linear_velocity = push * lever * 0.4
	falling[cell] = log_body
	get_tree().create_timer(LIFETIME, false, true).timeout.connect(_expire.bind(cell))
	return target


func _expire(cell: Vector2i) -> void:
	if not falling.has(cell):
		return
	falling[cell].queue_free()
	falling.erase(cell)
