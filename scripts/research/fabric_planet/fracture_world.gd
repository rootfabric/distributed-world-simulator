extends "rock_chips.gd"
## Bind a bond graph to posed, independently hittable FABRIC components.
const Volume = preload("fracture_volume.gd")
const Graph = preload("fracture_graph.gd")
var graph: Graph
var material: Dictionary
var pieces := {}
var serial := 0
var scan := false
var hits := 0
var last_us := 0
var build_us := 0


func start(source: Volume,profile: int) -> void:
	var start_us := Time.get_ticks_usec()
	rock = source
	material = Graph.MATERIALS[profile]
	graph = source.compile_graph(material)
	var item := _compile(range(graph.parts.size()))
	var at := Transform3D(Basis.IDENTITY,item.center)
	var body := _node([item],at,false,Color.WHITE)
	parked.append({"body":body,"parts":[item],"kg":item.kg,"color":color})
	build_us = Time.get_ticks_usec()-start_us


func _compile(ids: Array) -> Dictionary:
	var mass := 0.0
	var moment := Vector3.ZERO
	for id in ids:
		var p: Dictionary = graph.parts[id]
		mass += p.kg
		moment += p.kg*p.center
	var center := moment/mass
	var surface := Surface.new()
	surface.build(rock,ids,center,true)
	var mesh := surface.mesh(center)
	var paint: ShaderMaterial = mesh.surface_get_material(0)
	paint.set_shader_parameter("pigment",material.tint)
	paint.set_shader_parameter("scan",scan)
	serial += 1
	var item := {"ids":ids,"center":center,"kg":mass,"uid":serial,
		"surface":surface,"mesh":mesh,"bounds":mesh.get_aabb()}
	pieces[serial] = item
	return item


func _node(parts: Array,at: Transform3D,dynamic: bool,_tint: Color) -> PhysicsBody3D:
	var body: PhysicsBody3D = RigidBody3D.new() if dynamic else StaticBody3D.new()
	var item: Dictionary = parts[0]
	body.transform = at
	item.body = body
	var view := MeshInstance3D.new()
	view.mesh = item.mesh
	body.add_child(view)
	if dynamic:
		for id in item.ids:
			var col := CollisionShape3D.new()
			col.shape = rock.convex(id)
			col.position = rock.cells[id].center-item.center
			body.add_child(col)
	else:
		var col := CollisionShape3D.new()
		var shape := ConcavePolygonShape3D.new()
		shape.set_faces(item.surface.points)
		col.shape = shape
		body.add_child(col)
	item.cracks = MeshInstance3D.new()
	body.add_child(item.cracks)
	_draw_damage(item)
	add_child(body)
	return body


func _draw_damage(item: Dictionary) -> void:
	# Only interfaces still inside this component can show a hairline crack.
	var membership := {}
	for id in item.ids:
		membership[id] = true
	var lines := PackedVector3Array()
	for id in item.ids:
		for index in graph.adjacent[id]:
			var e: Dictionary = graph.bonds[index]
			if e.a!=id or e.damage<=0 or not membership.has(e.b):
				continue
			var prev: Vector3 = e.ring[-1]
			for p in e.ring:
				lines.append(prev-item.center)
				lines.append(p-item.center)
				prev = p
	if lines.is_empty():
		item.cracks.mesh = null
		return
	var mesh := ArrayMesh.new()
	var data := []
	data.resize(Mesh.ARRAY_MAX)
	data[Mesh.ARRAY_VERTEX] = lines
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_LINES,data)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color("ffab38") if scan else Color("211810")
	mat.no_depth_test = scan
	mat.render_priority = 3
	mesh.surface_set_material(0,mat)
	item.cracks.mesh = mesh


func inspect_damage(enabled: bool) -> void:
	scan = enabled
	for item in pieces.values():
		item.mesh.surface_get_material(0).set_shader_parameter("scan",scan)
		_draw_damage(item)


func busy() -> bool:
	return not active.is_empty()


func step(_dt: float) -> void:
	tick()


func pick(origin: Vector3,ray: Vector3) -> Dictionary:
	var best := INF
	var selected := {}
	for item in pieces.values():
		var inv: Transform3D = item.body.global_transform.affine_inverse()
		var local: Vector3 = inv*origin
		var direction: Vector3 = inv.basis*ray
		if item.bounds.intersects_ray(local,direction)==null:
			continue
		var hit: Dictionary = item.surface.cast(local,direction)
		if hit:
			var d := local.distance_squared_to(hit.point)
			if d<best:
				best = d
				selected = hit
				selected.uid = item.uid
				selected.point += item.center
	return selected


func largest() -> Dictionary:
	var result := {}
	for item in pieces.values():
		if item.ids.size()>1 and (not result or result.kg<item.kg):
			result = item
	return result


func central(item: Dictionary,horizontal := true) -> Dictionary:
	# Drive from the top along a median plane of the component in material space.
	var axis := Vector3.RIGHT if horizontal else Vector3.UP
	var extent: Vector3 = item.bounds.size
	if extent.x<0.67*maxf(extent.y,extent.z) and horizontal:
		axis = Vector3.BACK if extent.z>=extent.y else Vector3.UP
	var entry := Vector3.BACK if absf(axis.y)>0.5 else Vector3.UP
	var location: Vector3 = item.center
	var hit: Dictionary = item.surface.cast(entry*5,-entry)
	if hit:
		location += hit.point
	return {"uid":item.uid,"point":location,"axis":axis,"normal":entry,"id":-1}


func strike(hit: Dictionary,work: float,local_chip := false) -> Dictionary:
	var start_us := Time.get_ticks_usec()
	if not hit or not pieces.has(hit.uid):
		return {}
	var item: Dictionary = pieces[hit.uid]
	var axis: Vector3 = hit.normal if local_chip else hit.axis
	if local_chip and (hit.id<0 or not hit.id in item.ids):
		return {}
	# The tool budget reserves additional work for opening a finished crack.
	var result := graph.load_front(item.ids,hit.point,axis,work,hit.id if local_chip else -1)
	if not result:
		return {}
	hits += 1
	if result.groups.size()>1:
		_release(item,result.groups,axis.normalized(),work,hit.id if local_chip else -1)
	else:
		_draw_damage(item)
	last_us = Time.get_ticks_usec()-start_us
	return result


func _release(parent: Dictionary,groups: Array,axis: Vector3,work: float,chip: int) -> void:
	var body: PhysicsBody3D = parent.body
	var at := body.transform
	var velocity := Vector3.ZERO
	var spin := Vector3.ZERO
	if body is RigidBody3D:
		velocity = body.linear_velocity
		spin = body.angular_velocity
	var region: AABB = (at*parent.bounds).grow(0.04)
	for pool in [parked,active]:
		for i in range(pool.size()-1,-1,-1):
			if pool[i].body==body:
				pool.remove_at(i)
				break
	pieces.erase(parent.uid)
	body.free()
	# A neighbouring piece may have rested on this one.
	for i in range(parked.size()-1,-1,-1):
		var other: Dictionary = parked[i].parts[0]
		if region.intersects(other.body.transform*other.bounds):
			unpark(i)
	var children := []
	var mean := Vector3.ZERO
	for group in groups:
		var part := _compile(group)
		part.offset = at.basis*(part.center-parent.center)
		var sign_ := signf(axis.dot(part.center-parent.center))
		if chip>=0:
			sign_ = 1.0 if chip in group else -1.0
		part.kick = at.basis*axis*sign_
		mean += part.kick*part.kg
		children.append(part)
	mean /= parent.kg
	var weighted := 0.0
	for part in children:
		part.kick -= mean
		weighted += part.kg*part.kick.length_squared()
	# The tool provides opposite impulses with zero net momentum.
	var speed := minf(1.8,sqrt(2.0*(0.08 if chip>=0 else 1.85)*work/maxf(weighted,0.001)))
	for part in children:
		var child_at := Transform3D(at.basis,at.origin+part.offset)
		launch([part],child_at,velocity+spin.cross(part.offset)+speed*part.kick)
		part.body.angular_velocity = spin
		part.body.physics_material_override.rough = false
		part.body.physics_material_override.friction = 0.32
