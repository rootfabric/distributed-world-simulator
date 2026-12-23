extends Node3D
## Physical fragments are compounds. Keep their local geometry so a second
## impact can bisect even a previously compiled fragment.
var pile: RefCounted
var active := []
var parked := []
var splits := 0
var baked := 0
var color := Color("9f927d")
var material_id := ""
var density := 2400.0
var quiet := 0
var rest_distance := 0.024
var frames := 0


func _formed_body(form,at: Transform3D,dynamic: bool) -> PhysicsBody3D:
	var body: PhysicsBody3D = RigidBody3D.new() if dynamic else StaticBody3D.new()
	body.transform = at
	form.attach(body)
	add_child(body)
	return body


func _node(parts: Array,at: Transform3D,dynamic: bool,tint: Color) -> PhysicsBody3D:
	var body: PhysicsBody3D = RigidBody3D.new() if dynamic else StaticBody3D.new()
	body.transform = at
	var mesh := MultiMeshInstance3D.new()
	var batch := MultiMesh.new()
	batch.transform_format = MultiMesh.TRANSFORM_3D
	var cube := BoxMesh.new()
	var mat := StandardMaterial3D.new()
	mat.albedo_color = tint
	cube.material = mat
	batch.mesh = cube
	batch.instance_count = parts.size()
	for i in parts.size():
		var box: AABB = parts[i]
		var hit := CollisionShape3D.new()
		var shape := BoxShape3D.new()
		shape.size = box.size*0.985
		hit.shape = shape
		hit.position = box.get_center()
		body.add_child(hit)
		batch.set_instance_transform(i,Transform3D(Basis.IDENTITY.scaled(box.size),hit.position))
	mesh.multimesh = batch
	body.add_child(mesh)
	add_child(body)
	return body


func launch(parts: Array,at: Transform3D,kick: Vector3,tint := color) -> void:
	launch_piece(parts,at,kick,tint,null)


func launch_piece(parts: Array,at: Transform3D,kick: Vector3,tint: Color,form,torn := false,id := material_id,rho := density) -> void:
	var volume := 0.0
	var centroid := Vector3.ZERO
	for b in parts:
		volume += b.get_volume()
		centroid += b.get_center()*b.get_volume()
	centroid /= volume
	var local := []
	for b in parts:
		local.append(AABB(b.position-centroid,b.size))
	if form!=null and form.mesh==null:
		form = form.compile_piece(local,centroid,tint,torn)
	var pose := at.translated_local(centroid)
	var body: RigidBody3D = _node(local,pose,true,tint) if form==null else _formed_body(form,pose,true)
	body.mass = rho*volume
	body.gravity_scale = 0
	body.constant_force = Vector3.DOWN*9.81*body.mass
	body.linear_velocity = kick
	body.angular_velocity = Vector3(0.8,0.27,-0.65)
	body.linear_damp = 0.9
	body.angular_damp = 1.7
	body.continuous_cd = true
	active.append({"body":body,"parts":local,"kg":rho*volume,"color":tint,"material_id":id,
		"rho":rho,"form":form,"damage_j":0.0})
	if pile!=null:
		active.back().tag = body.get_instance_id()
	if not id.is_empty():
		body.set_meta("fragment",active.back())
	frames = 0
	quiet = 0


func tick() -> void:
	if active.is_empty():
		return
	frames += 1
	for g in active:
		var b: RigidBody3D = g.body
		if frames==100:
			b.linear_damp = 8.0
			b.angular_damp = 15.0
		if frames==220:
			b.linear_damp = 19.0
			b.angular_damp = 39.0
		if quiet==0:
			g.anchor = b.transform
	var stable := true
	for g in active:
		var b: RigidBody3D = g.body
		var at: Transform3D = g.anchor
		var swing := b.quaternion.angle_to(at.basis.get_rotation_quaternion())
		if b.position.distance_to(at.origin)>rest_distance or swing>(0.35 if g.kg<8.0 else 0.13):
			stable = false
	quiet = quiet+1 if stable else 0
	if quiet<32:
		return
	# Snapshot all contacts before replacing the first rigid body. Its
	# neighbours still need the original shape indices and support links.
	if pile!=null:
		for g in active:
			pile._supports(g)
			g.prepared = true
	for g in active:
		park(g)
	active.clear()
	baked += 1


func park(g: Dictionary) -> void:
	if pile!=null:
		pile.park(self,g)
		parked.append(g)
		return
	var at: Transform3D = g.body.transform
	g.body.free()
	g.body = _formed_body(g.form,at,false) if g.get("form")!=null else _node(g.parts,at,false,g.color)
	if not g.get("material_id","").is_empty():
		g.body.set_meta("fragment",g)
	parked.append(g)


# A parked fragment can lose its seat when a lower deck gives way.
func unpark(id: int) -> void:
	var g: Dictionary = parked.pop_at(id)
	if pile!=null:
		pile.remove(g)
	var pose: Transform3D = g.body.transform
	g.body.free()
	if not g.get("material_id","").is_empty():
		launch_piece(g.parts,pose,Vector3.ZERO,g.color,g.form,false,g.material_id,g.rho)
	else:
		launch(g.parts,pose,Vector3.ZERO,g.color)
	if g.has("panel"):
		active.back().panel = g.panel
	if g.has("damage_j"):
		active.back().damage_j = g.damage_j
	if g.has("job"):
		active.back().job = g.job
		g.job.body = active.back().body
		g.erase("job")
	active.back().body.angular_velocity = Vector3.ZERO


func split(id := -1) -> bool:
	if not active.is_empty() or parked.is_empty() or id>=parked.size():
		return false
	if id<0:
		id = 0
		for i in parked.size():
			if parked[i].kg>parked[id].kg:
				id = i
	var g: Dictionary = parked[id]
	var bounds: AABB = g.parts.front()
	for box in g.parts:
		bounds = bounds.merge(box)
	var axis := bounds.size.max_axis_index()
	if bounds.size[axis]<0.065:
		return false
	var mid := bounds.get_center()[axis]
	var halves := [[],[]]
	for box in g.parts:
		if box.end[axis]<=mid or box.position[axis]>=mid:
			halves[int(box.position[axis]>=mid)].append(box)
		else:
			var a: AABB = box
			var b: AABB = box
			a.size[axis] = mid-box.position[axis]
			b.position[axis] = mid
			b.size[axis] = box.end[axis]-mid
			halves[0].append(a)
			halves[1].append(b)
	if halves[0].is_empty() or halves[1].is_empty():
		return false
	var at: Transform3D = g.body.transform
	g.body.free()
	parked.remove_at(id)
	for i in 2:
		launch(halves[i],at,Vector3.UP*1.8+at.basis[axis]*(1.3 if i else -1.3),g.color)
	splits += 1
	return true


func total() -> float:
	var kg := 0.0
	for g in active+parked:
		kg += g.kg
	return kg
