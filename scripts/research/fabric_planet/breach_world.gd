extends "rock_chips.gd"
## A structural section keeps its own plate coordinates. The same M1-M7
## triangle stream is used for picking, rendering and the parked collider.
const Plate = preload("breach_slab.gd")
const PlateSurface = preload("mono_surface.gd")
const Target = preload("mono_target.gd")
const Debris = preload("salvo_debris.gd")
const MIN_KG := 50.0
var sections := {}
var debris := Debris.new()
var serial := 0
var dust := 0.0
var shots := 0
var blows := 0
var debug := false
var elapsed := 0
var last_breaks := 0
var last_spent := 0.0
var last_groups := 0


func _ready() -> void:
	add_child(debris)
	debris.color = Color("958d83")
	var slab := _new_slab()
	_install(slab,Transform3D.IDENTITY,false,Vector3.ZERO,Vector3.ZERO)


func _new_slab() -> Plate:
	return Plate.new()


func _node(parts: Array,at: Transform3D,dynamic: bool,_tint: Color) -> PhysicsBody3D:
	var item: Dictionary = parts[0]
	var body: PhysicsBody3D = RigidBody3D.new() if dynamic else StaticBody3D.new()
	body.transform = at
	item.body = body
	var model := MeshInstance3D.new()
	model.mesh = item.mesh
	model.position = -item.center
	body.add_child(model)
	item.lines = MeshInstance3D.new()
	item.lines.position = -item.center
	body.add_child(item.lines)
	_lines(item)
	if dynamic:
		for box in item.slab.boxes:
			var col := CollisionShape3D.new()
			col.position = box.get_center()-item.center
			var shape := BoxShape3D.new()
			shape.size = box.size*0.995
			col.shape = shape
			body.add_child(col)
	else:
		body.add_child(_static_collider(item))
	add_child(body)
	return body


func _static_collider(item: Dictionary) -> CollisionShape3D:
	var col := CollisionShape3D.new()
	col.position = -item.center
	var shape := ConcavePolygonShape3D.new()
	shape.backface_collision = true
	shape.set_faces(item.skin.vertices)
	col.shape = shape
	return col


func _lines(item: Dictionary) -> void:
	var points: PackedVector3Array = item.skin.lines(debug)
	item.lines.mesh = Target._mesh(points,Color("ff8e29" if debug else "211a1a")) if points else null


func overlay(on: bool) -> void:
	debug = on
	for item in sections.values():
		_lines(item)


func _install(slab: Plate,frame: Transform3D,moving: bool,v: Vector3,w: Vector3) -> void:
	var skin := PlateSurface.new()
	var mesh := Target._mesh(skin.build(slab),Color.WHITE)
	mesh.surface_set_material(0,_finish())
	serial += 1
	var item := {"uid":serial,"kg":slab.mass,"center":slab.center,"slab":slab,"skin":skin,"mesh":mesh,"fixed":not moving}
	sections[serial] = item
	var at := frame.translated_local(slab.center)
	if moving:
		launch([item],at,v)
		item.body.angular_velocity = w
		item.body.physics_material_override.rough = false
		item.body.physics_material_override.friction = 0.35
	else:
		var body := _node([item],at,false,color)
		parked.append({"body":body,"parts":[item],"kg":item.kg,"color":color})


func _finish() -> ShaderMaterial:
	var paint := ShaderMaterial.new()
	paint.shader = preload("mono_finish.gdshader")
	paint.set_shader_parameter("base",Color("a8a49c"))
	paint.set_shader_parameter("local_plate",true)
	return paint


func frame_of(item: Dictionary) -> Transform3D:
	return item.body.transform.translated_local(-item.center)


func pick(origin: Vector3,ray: Vector3,reach := INF) -> Dictionary:
	var hit := {}
	var best := (reach+0.000001)**2
	for item in sections.values():
		var inv: Transform3D = frame_of(item).affine_inverse()
		var start := inv*origin
		var direction := inv.basis*ray
		var bounds: AABB = item.mesh.get_aabb()
		if is_finite(reach):
			if bounds.intersects_segment(start,start+direction*reach)==null:
				continue
		elif bounds.intersects_ray(start,direction)==null:
			continue
		var pts: PackedVector3Array = item.skin.vertices
		for i in range(0,pts.size(),3):
			var p = Geometry3D.ray_intersects_triangle(start,direction,pts[i],pts[i+1],pts[i+2])
			if p==null or start.distance_squared_to(p)>=best:
				continue
			var xy := Vector2(p.x,p.y)
			var id := Plate.cell(xy)
			if id<0 or item.slab.surface(id)<=0:
				# A side or bore rim can lie exactly on the excluded grid edge.
				# Keep the visual contact and move the sample into the solid.
				var normal := (pts[i+2]-pts[i]).cross(pts[i+1]-pts[i]).normalized()
				var q: Vector3 = p-normal*(0.35*Plate.P)
				xy = Vector2(q.x,q.y).clamp(Vector2.ZERO,Vector2(6,3)-Vector2.ONE*Plate.MARGIN)
				id = Plate.cell(xy)
				if item.slab.surface(id)<=0:
					q = (pts[i]+pts[i+1]+pts[i+2])/3.0
					xy = Vector2(q.x,q.y)
					id = Plate.cell(xy)
					if id<0 or item.slab.surface(id)<=0:
						continue
			best = start.distance_squared_to(p)
			hit = {"uid":item.uid,"point":xy,"world":frame_of(item)*p}
	return hit


func busy() -> bool:
	return not active.is_empty() or not debris.active.is_empty()


func step(_dt: float) -> void:
	tick()
	debris.tick()


func accounted() -> float:
	return total()+debris.total()+dust


func largest() -> Dictionary:
	var result := {}
	for item in sections.values():
		if not result or item.kg>result.kg:
			result = item
	return result


func _retire(item: Dictionary) -> void:
	for pool in [active,parked]:
		for i in range(pool.size()-1,-1,-1):
			if pool[i].body==item.body:
				pool.remove_at(i)
				break
	sections.erase(item.uid)
	item.body.free()


func _fixed_base() -> bool:
	return false


func _replace(item: Dictionary,children: Array,axis: Vector3) -> void:
	var frame := frame_of(item)
	var moving := item.body is RigidBody3D
	var v: Vector3 = item.body.linear_velocity if moving else Vector3.ZERO
	var w: Vector3 = item.body.angular_velocity if moving else Vector3.ZERO
	var region: AABB = (frame*item.mesh.get_aabb()).grow(0.03)
	_retire(item)
	# Only a nearby piece may lose support when the parent disappears.
	for i in range(parked.size()-1,-1,-1):
		var other: Dictionary = parked[i].parts[0]
		if _fixed_base() and other.fixed:
			continue
		if region.intersects(frame_of(other)*other.mesh.get_aabb()):
			unpark(i)
	for i in range(debris.parked.size()-1,-1,-1):
		var rubble: Dictionary = debris.parked[i]
		for box in rubble.parts:
			if region.intersects(rubble.body.transform*box):
				debris.unpark(i)
				break
	var large := []
	var kg := 0.0
	var moment := Vector3.ZERO
	for child in children:
		if child.mass<3.0*Plate.VOX*Plate.RHO[0]:
			dust += child.mass
		elif child.mass<MIN_KG:
			debris.launch(child.boxes,frame.translated_local(Vector3.FORWARD*0.34),v+frame.basis*Vector3.FORWARD)
		else:
			large.append(child)
			kg += child.mass
			moment += child.center*child.mass
	last_groups = large.size()
	var mean := Vector3.ZERO
	var kicks := []
	for child in large:
		var kick := frame.basis*axis*signf(axis.dot(child.center-moment/kg))
		kicks.append(kick)
		mean += kick*(child.mass/kg)
	for i in large.size():
		var child: Plate = large[i]
		var velocity := v+w.cross(frame.basis*(child.center-item.center))
		velocity += (kicks[i]-mean)*1.38
		var on_base := child.boxes.any(func(box):return box.position.y==0)
		var released := moving or large.size()>1 or not on_base
		if _fixed_base():
			released = not item.fixed or not on_base
			if released and item.fixed:
				# Clear the joint while gravity takes over. The foundation absorbs recoil.
				velocity = frame.basis*Vector3(0,0.16,2.35)
		_install(child,frame,released,velocity,w)


func impact(hit: Dictionary,_ray: Vector3,energy: float,spread: float) -> bool:
	return fire(hit.uid,hit.point,energy,spread)


func fire(uid: int,at: Vector2,energy: float,spread := 1.0) -> bool:
	if not sections.has(uid):
		return false
	var start := Time.get_ticks_usec()
	var item: Dictionary = sections[uid]
	var slab: Plate = item.slab
	var frame := frame_of(item)
	var prior := slab.broken
	var fines := slab.dust_kg
	var old_mass := slab.mass
	if not slab.strike(at,energy,spread):
		return false
	shots += 1
	last_breaks = slab.broken-prior
	last_spent = 0.0
	dust += slab.dust_kg-fines
	for group in slab.chips:
		var offset: Vector3 = group.front().get_center()-Vector3(at.x,at.y,0)
		var kick := Vector3(2.5 if offset.x>0 else -2.5,1.1+offset.y,2.2)
		debris.launch(group,frame.translated_local(Vector3.BACK*0.34),frame.basis*kick)
	slab.chips.clear()
	var pieces: Array = slab.resolve().sections if last_breaks or old_mass!=slab.mass else [slab]
	if old_mass!=slab.mass or pieces.size()!=1:
		_replace(item,pieces,Vector3.RIGHT)
	else:
		last_groups = 1
		_lines(item)
	elapsed = Time.get_ticks_usec()-start
	return true


func wedge(uid: int,point: Vector2,vertical: bool,work: float) -> Dictionary:
	if not sections.has(uid) or not point.is_finite() or not is_finite(work) or work<=0:
		return {}
	var start := Time.get_ticks_usec()
	var item: Dictionary = sections[uid]
	var plane := roundi((point.x if vertical else point.y)/Plate.P)
	var entry := point.y if vertical else point.x
	var result: Dictionary = item.slab.resolve(plane,vertical,work,entry)
	if not result:
		return {}
	blows += 1
	last_breaks = result.severed
	last_spent = result.spent
	last_groups = 1
	if result.sections.size()>1:
		_replace(item,result.sections,Vector3.RIGHT if vertical else Vector3.UP)
	else:
		_lines(item)
	elapsed = Time.get_ticks_usec()-start
	return result
