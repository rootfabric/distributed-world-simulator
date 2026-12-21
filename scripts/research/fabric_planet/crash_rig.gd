extends Node3D
const Stock = preload("crash_stock.gd")
const Chunk = preload("crash_body.gd")
const PUSH_TIME := 0.2
const GRAVITY := 9.81
const WALL_X := 6.0
const Payload = preload("crash_payload.gd")
var payload: Payload
var stock: Stock
var bodies := []
var wear := []
var hits := []
var lost := 0
var ticks := 0
var flying := false
var start_speed := Vector3.ZERO
var height := 0.0
var visuals := []
var anchors := []
var supported := []
var old_iterations: float
var grounded_steps := 0
var ground: StaticBody3D
var wall: StaticBody3D


static func preset(mode: int, level: int) -> Dictionary:
	var speed: float = [6,15,33][level]
	var velocities := [Vector3.ZERO,Vector3(speed,0,0),Vector3(speed,-speed*0.4,speed*0.35)]
	var angles := [Vector3.ZERO,Vector3(0,90,0),Vector3(-18,12,-22)]
	return {"height":[0.35,6,35][level] if mode==0 else (5.0 if mode==1 else 2.0),
		"v":velocities[mode],"tilt":angles[mode],"barrier":mode!=0}


func _exit_tree() -> void:
	if stock:
		PhysicsServer3D.space_set_param(get_world_3d().space,PhysicsServer3D.SPACE_PARAM_SOLVER_ITERATIONS,old_iterations)


func _surface(title: String, at: Vector3, size: Vector3) -> StaticBody3D:
	var b := StaticBody3D.new()
	b.name = title
	var col := CollisionShape3D.new()
	col.shape = BoxShape3D.new()
	col.shape.size = size
	b.add_child(col)
	b.position = at
	add_child(b)
	return b


func setup(kind: int, altitude: float, force: Vector3, tilt: Vector3, barrier: bool) -> void:
	stock = Stock.new(kind)
	if payload:
		payload.install(stock)
	old_iterations = PhysicsServer3D.space_get_param(get_world_3d().space,PhysicsServer3D.SPACE_PARAM_SOLVER_ITERATIONS)
	PhysicsServer3D.space_set_param(get_world_3d().space,PhysicsServer3D.SPACE_PARAM_SOLVER_ITERATIONS,32)
	height = altitude
	start_speed = force*PUSH_TIME/stock.kg
	var field := Area3D.new()
	field.gravity_space_override = Area3D.SPACE_OVERRIDE_REPLACE
	field.gravity = GRAVITY
	field.gravity_direction = Vector3.DOWN
	var col := CollisionShape3D.new()
	col.shape = BoxShape3D.new()
	col.shape.size = Vector3(2000,1000,2000)
	field.add_child(col)
	add_child(field)
	ground = _surface("Ground",Vector3(0,-10,0),Vector3(2000,20,2000))
	if barrier:
		wall = _surface("Barrier",Vector3(WALL_X+4,39,0),Vector3(8,80,2000))
	wear.resize(stock.parts.size())
	wear.fill(0.0)
	var rot := Basis.from_euler(tilt*PI/180)
	var low := INF
	for p in stock.parts:
		low = minf(low,(rot*p.at).y-0.5*Vector3(
			absf(rot.x.y),absf(rot.y.y),absf(rot.z.y)).dot(p.size))
	_spawn(range(wear.size()),Transform3D(rot,Vector3.UP*(altitude-low)),Vector3.ZERO,Vector3.ZERO,true)


func _spawn(ids: Array, frame: Transform3D, velocity: Vector3, omega: Vector3, frozen: bool) -> void:
	var b := Chunk.new()
	b.freeze = frozen
	b.ids = ids
	var mass := 0.0
	for id in ids:
		var p: Dictionary = stock.parts[id]
		mass += p.kg
		b.pivot += p.at*p.kg
	if payload and ids[0]==0:
		mass += payload.kg
		b.pivot += stock.parts[0].at*payload.kg+payload.moment
	b.pivot /= mass
	if payload and ids[0]==0:
		_update_inertia(b)
	b.mass = mass
	b.center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	b.center_of_mass = Vector3.ZERO
	b.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	b.transform = frame.translated_local(b.pivot)
	b.linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	b.linear_damp = 0.0
	b.angular_damp = 0.85
	b.continuous_cd = true
	b.max_contacts_reported = 32 if ids.size()>1 else 2
	b.physics_material_override = PhysicsMaterial.new()
	b.physics_material_override.friction = 0.68
	b.physics_material_override.bounce = 0.08
	for id in ids:
		var p: Dictionary = stock.parts[id]
		var c := CollisionShape3D.new()
		if p.style in ["wheel","fan"]:
			# Flat facets let detached tyres and turbine rims settle on the apron.
			var shape := ConvexPolygonShape3D.new()
			var vertices := PackedVector3Array()
			var wheel: bool = p.style=="wheel"
			var half: float = (p.size.z if wheel else p.size.y)*0.5
			for i in 16:
				var angle := TAU*i/16
				for side in [-1,1]:
					var point := Vector3(cos(angle)*p.size.x*0.5,side*half,sin(angle)*p.size.x*0.5)
					vertices.append(Vector3(point.x,point.z,point.y) if wheel else point)
			shape.points = vertices
			shape.margin = 0.002
			c.shape = shape
		else:
			c.shape = BoxShape3D.new()
			c.shape.size = p.size
			c.shape.margin = 0.002
		c.position = p.at-b.pivot
		b.add_child(c)
		if not visuals.is_empty():
			var node: Node3D = visuals[id]
			node.get_parent().remove_child(node)
			b.add_child(node)
			node.position = c.position
	b.incoming = velocity+omega.cross(b.position-frame.origin)
	b.spin = omega
	b.linear_velocity = b.incoming
	b.angular_velocity = omega
	add_child(b)
	bodies.append(b)


func _update_inertia(b: Chunk) -> void:
	var diagonal := payload.about(b.pivot-stock.parts[0].at)
	for id in b.ids:
		var p: Dictionary = stock.parts[id]
		diagonal += Payload.box_inertia(p.kg,p.size,p.at-b.pivot)
	b.inertia = diagonal


func launch() -> void:
	if flying or ticks>0:
		return
	var b: Chunk = bodies[0]
	b.freeze = false
	b.incoming = start_speed
	b.apply_central_impulse(start_speed*b.mass)
	flying = true


func busy() -> bool:
	return flying


func step(_dt: float) -> void:
	ticks += 1
	var quiet := true
	for b in bodies.duplicate():
		if not b.impacts.is_empty():
			_impact(b)
			quiet = false
		elif not b.sleeping:
			quiet = false
	if quiet or (not hits.is_empty() and _resting()):
		flying = false
		for b in bodies:
			b.freeze = true


func _resting() -> bool:
	if anchors.size()!=bodies.size():
		anchors.clear()
		grounded_steps = 0
		supported.resize(bodies.size())
		supported.fill(0)
		for b in bodies:
			anchors.append(b.transform)
	for i in bodies.size():
		var b: Chunk = bodies[i]
		var t: Transform3D = anchors[i]
		supported[i] += int(b.sleeping or b.touching)
		if b.position.distance_to(t.origin)>0.055 or \
				b.quaternion.angle_to(t.basis.get_rotation_quaternion())>0.22:
			anchors.clear()
			return false
	grounded_steps += 1
	if grounded_steps<60:
		return false
	if supported.min()<42:
		anchors.clear()
		return false
	return true


func _impact(b: Chunk) -> void:
	# Use the dominant normal once per manifold. Spread finite work around
	# the loaded parts, including the opposite side on a flat landing.
	var main: Dictionary = b.impacts[0]
	for hit in b.impacts:
		if hit.speed>main.speed:
			main = hit
	var spread := stock.span*0.26
	var weights := {}
	var total := 0.0
	for id in b.ids:
		if id==b.ids[0]:
			continue
		var p: Dictionary = stock.parts[id]
		var w := 0.0
		for hit in b.impacts:
			if hit.surface!=main.surface:
				continue
			var local: Vector3 = (hit.point-p.at).abs()-p.size*0.5
			var d := local.max(Vector3.ZERO).length()/spread
			var factor := 2.0 if hit.id==id else 1.0
			w = maxf(w,factor*pow(hit.speed/main.speed,2)/(1+d*d*4))
		weights[id] = w
		total += w
	b.impacts.clear()
	var work: float = 0.5*b.mass*main.speed*main.speed*0.55
	var broken := []
	for id in b.ids.slice(1):
		var p: Dictionary = stock.parts[id]
		wear[id] = minf(1.0,wear[id]+work*weights[id]/total/p.work)
		if wear[id]>=1.0:
			broken.append(id)
	hits.append({"tick":ticks,"surface":main.surface,"part":main.id,"speed":main.speed,
		"work":work,"broken":broken})
	if not broken.is_empty():
		_separate(b,main,broken)


func _separate(b: Chunk, main: Dictionary, broken: Array) -> void:
	var groups := {b.ids[0]:[b.ids[0]]}
	var roots := {b.ids[0]:b.ids[0]}
	for id in b.ids.slice(1):
		if wear[id]>=1.0:
			groups[id] = [id]
			roots[id] = id
		else:
			roots[id] = roots[stock.parts[id].parent]
			groups[roots[id]].append(id)
	lost += broken.size()
	var rest := b.transform.translated_local(-b.pivot)
	var v := b.linear_velocity-b.angular_velocity.cross(b.basis*b.pivot)
	# Convert a small fraction of lost translational energy into relative
	# separation. Radial velocities about the old COM preserve total momentum.
	var release := maxf(0.0,minf(main.energy_v2,main.speed*main.speed)-b.linear_velocity.length_squared())
	var expansion := minf(3.0,sqrt(release*0.08)/stock.span)
	for ids in groups.values():
		_spawn(ids,rest,v,b.angular_velocity,false)
		var chunk: Chunk = bodies.back()
		chunk.linear_velocity += (chunk.position-b.position)*expansion
		chunk.incoming = chunk.linear_velocity
	bodies.erase(b)
	b.free()
