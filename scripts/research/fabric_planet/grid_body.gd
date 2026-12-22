extends Node3D
const Model = preload("grid_assembly.gd")
const MeshParts = preload("lamp_body.gd")
const TINT := ["237e77","ff9752","87a1ff","ff7287","ffd466","bd91ef","83dd70"]
signal settled
var model := Model.new()
var shapes := {}
var shells := {}
var lenses := {}
var lights := {}
var rocker: MeshInstance3D
var objects := {}
var active := {}
var ticks := 0
var overlay := true
var impact_us := 0


func setup(wood: bool) -> void:
	model.lamp(wood)
	_create_shapes()


func _create_shapes() -> void:
	for id in model.ids.values():
		var p: Dictionary = model.graph.parts[id]
		var col := CollisionShape3D.new()
		col.name = p.key
		col.shape = BoxShape3D.new()
		col.shape.size = p.size*0.988
		shapes[id] = col
		_draw_part(col,id,p)
	_assemble()
	set_physics_process(false)


func _draw_part(m: Node3D,id: int,p: Dictionary) -> void:
	var key: String = p.key
	var s: Vector3 = p.size
	var hex: String = ["455f72","ad7042","172332","415664","828e91"][p.stock]
	if key=="battery":
		hex = "182633"
	elif key=="switch":
		hex = "eca34d"
	if p.load>0:
		shells[id] = MeshParts.disc(m,Vector3.ZERO,0.185,0.16,hex)
		lenses[id] = MeshParts.disc(m,Vector3(0,0,0.082),0.142,0.018,"bbc6ca")
		var light := OmniLight3D.new()
		light.position = Vector3(0,-0.18,0.52)
		light.light_color = Color("ffdb94")
		light.omni_range = 5.5
		m.add_child(light)
		lights[id] = light
	else:
		shells[id] = MeshParts.block(m,Vector3.ZERO,s-Vector3.ONE*0.004,hex)
	shells[id].set_meta("base",hex)
	if key.begins_with("left") or key.begins_with("right"):
		for x in [-0.086,0.086]:
			MeshParts.block(m,Vector3(x,0,0.146),Vector3(0.012,0.375,0.006),"243242")
		MeshParts.disc(m,Vector3(0,0.116,0.146),0.022,0.015,"a6b6c8")
	elif key.begins_with("head"):
		MeshParts.block(m,Vector3(0,0.253,0),Vector3(0.468,0.045,0.43),"829ba9")
		MeshParts.disc(m,Vector3(0,0,0.19),0.138,0.014,"0a1620")
	elif key=="switch":
		MeshParts.block(m,Vector3(0,0,0.11),Vector3(0.235,0.31,0.032),"121d24")
		rocker = MeshParts.block(m,Vector3(0,0,0.15),Vector3(0.167,0.233,0.08),"eae6d7")
		MeshParts.block(rocker,Vector3(0,0.069,0.042),Vector3(0.086,0.02,0.006),"232c37")
	elif key=="battery":
		for x in [-0.36,0.36]:
			MeshParts.block(m,Vector3(x,0,0),Vector3(0.08,0.595,0.34),"dc9247")
			MeshParts.block(m,Vector3(x*0.51,0.12,0.164),Vector3(0.10,0.024,0.01),"fff1ce")
		MeshParts.block(m,Vector3(-0.184,0.12,0.164),Vector3(0.024,0.10,0.01),"fff1ce")
		for y in [-0.10,-0.16]:
			MeshParts.block(m,Vector3(0,y,0.165),Vector3(0.44,0.025,0.012),"627887")


func _assemble() -> void:
	for uid in model.groups:
		_install(uid,Transform3D.IDENTITY,Vector3.ZERO,Vector3.ZERO)
	refresh()


func _install(uid: int,frame: Transform3D,v: Vector3,w: Vector3,park := false) -> void:
	var g: Dictionary = model.groups[uid]
	var fixed: bool = g.anchored or park
	var body: PhysicsBody3D = StaticBody3D.new() if fixed else RigidBody3D.new()
	body.transform = frame.translated_local(g.center)
	objects[uid] = body
	add_child(body)
	for id in g.ids:
		var shape: CollisionShape3D = shapes[id]
		if shape.get_parent():
			shape.reparent(body,false)
		else:
			body.add_child(shape)
		shape.position = model.graph.parts[id].center-g.center
	if not fixed:
		var rigid := body as RigidBody3D
		rigid.mass = g.kg
		rigid.center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
		rigid.center_of_mass = Vector3.ZERO
		rigid.gravity_scale = 0
		rigid.constant_force = Vector3.DOWN*9.81*g.kg
		rigid.max_contacts_reported = 6
		rigid.continuous_cd = true
		rigid.physics_material_override = PhysicsMaterial.new()
		rigid.physics_material_override.friction = 0.10
		rigid.linear_damp = 0.64
		rigid.angular_damp = 1.25
		rigid.linear_velocity = v
		rigid.angular_velocity = w
		active[uid] = {"age":0,"stable":0}
		set_physics_process(true)


func refresh() -> void:
	rocker.rotation.x = 0.34 if model.closed else -0.34
	for id in lights:
		var on := model.lit.has(id)
		lights[id].visible = on
		lights[id].light_energy = 0.84 if on else 0.0
		lenses[id].material_override = MeshParts.paint("ffe9b1",2.0) if on else MeshParts.paint("495764")
	for id in shells:
		var shell: MeshInstance3D = shells[id]
		var hex: String = shell.get_meta("base")
		if overlay:
			hex = color_of(model.owner[id])
		shell.material_override = MeshParts.paint(hex,0.08 if overlay else 0.0)


func color_of(uid: int) -> String:
	if model.owner[model.source]==uid:
		return TINT[0]
	return TINT[1+uid%(TINT.size()-1)]


func pick(origin: Vector3,ray: Vector3) -> int:
	var best := INF
	var found := -1
	for id in shapes:
		var col: CollisionShape3D = shapes[id]
		var inv := col.global_transform.affine_inverse()
		var size: Vector3 = col.shape.size
		var point = AABB(-size*0.5,size).intersects_ray(inv*origin,inv.basis*ray)
		if point!=null:
			var d := origin.distance_squared_to(col.global_transform*point)
			if d<best:
				found = id
				best = d
	return found


func strike(id: int,work: float) -> Dictionary:
	return _break_grid(id,work,Vector3.ZERO,Vector3.ZERO)


func _break_grid(id: int,work: float,point: Vector3,normal: Vector3) -> Dictionary:
	if not model.owner.has(id):
		return {}
	var start := Time.get_ticks_usec()
	var uid: int = model.owner[id]
	var old: PhysicsBody3D = objects[uid]
	var before: Dictionary = model.groups[uid]
	var frame := old.transform.translated_local(-before.center)
	var slicing := not normal.is_zero_approx()
	var hit := model.cut(id,point,normal,work) if slicing else model.strike(id,work)
	if not hit:
		return {}
	var p: Dictionary = model.graph.parts[id]
	if not slicing:
		_mark(id,p,hit)
	if hit.groups.size()>1:
		var v: Vector3 = old.linear_velocity if old is RigidBody3D else Vector3.ZERO
		var w: Vector3 = old.angular_velocity if old is RigidBody3D else Vector3.ZERO
		active.erase(uid)
		objects.erase(uid)
		for group in hit.groups:
			var child: int = model.owner[group[0]]
			var offset: Vector3 = frame.basis*(model.groups[child].center-before.center)
			var impulse := Vector3(0.78,0.2,0.25)
			var spin := Vector3(0.48,0,-1.4)
			if slicing:
				impulse = frame.basis*normal*1.35
				spin = Vector3.ZERO
			elif group.has(id):
				# Push a severed segment out across its section. Twisting it
				# between flush neighbours wedges it back into the frame.
				impulse = frame.basis*Vector3(3.4*signf(p.center.x),0,1.45) if p.key.begins_with("left") or p.key.begins_with("right") else frame.basis*Vector3(0,0,2.3)
				spin = Vector3.ZERO
			_install(child,frame,v+w.cross(offset)+impulse,w+spin)
		old.free()
		refresh()
	impact_us = Time.get_ticks_usec()-start
	return hit


func _mark(id: int,p: Dictionary,hit: Dictionary) -> void:
	var previous_mark := shapes[id].get_node_or_null("Fracture") as MeshInstance3D
	if previous_mark:
		previous_mark.free()
	var mark := MeshParts.block(shapes[id],Vector3(0,-0.04,p.size.z*0.5+0.011),Vector3(p.size.x*0.82,0.025,0.014),"36221e")
	mark.name = "Fracture"
	mark.rotation.z = 0.27 if hit.severed else -0.24


func restore() -> void:
	var previous := objects.values()
	objects.clear()
	active.clear()
	for col in shapes.values():
		for m in col.get_children():
			if str(m.name).begins_with("Fracture"):
				m.free()
	model.restore()
	_assemble()
	for old in previous:
		old.free()
	set_physics_process(false)


func _physics_process(_dt: float) -> void:
	for uid in active.keys():
		ticks += 1
		var body: RigidBody3D = objects[uid]
		var g: Dictionary = active[uid]
		g.age += 1
		if g.age==12:
			body.physics_material_override.friction = 0.72
		if g.age==120 or g.age==220:
			body.linear_damp = 12 if g.age==120 else 19
			body.angular_damp = 24 if g.age==120 else 39
		if not g.stable:
			g.anchor = body.transform
		var at: Transform3D = g.anchor
		if body.position.distance_to(at.origin)>0.024 or body.quaternion.angle_to(at.basis.get_rotation_quaternion())>0.18:
			g.stable = 0
			continue
		g.stable += 1
		if g.stable>=32 and body.get_contact_count()>0:
			active.erase(uid)
			_install(uid,body.transform.translated_local(-model.groups[uid].center),Vector3.ZERO,Vector3.ZERO,true)
			body.free()
	if not active:
		set_physics_process(false)
		settled.emit()
