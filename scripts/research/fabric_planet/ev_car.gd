extends Node3D
const Model = preload("ev_model.gd")
const CarSkin = preload("ev_skin.gd")
const GRAVITY := 9.81
const REST := 0.052
var model: Model
var forms := {}
var skins := {}
var bodies := {}
var debris := {}
var spins := {}
var steering := 0.0
var throttle := 0.0
var brake := false
var parked := true
var quiet := 0
var visits := 0
var rebuilds := 0
var last_us := 0
var last_hit := ""
var heat := false
var contacts := 0
var main: RigidBody3D


func _init(spec: Model = null) -> void:
	model = spec if spec else Model.new()


func _skin(id: int,p: Dictionary) -> Node3D:
	return CarSkin.make(p,model.cells[id])


func _ready() -> void:
	for id in model.ids.values():
		var p: Dictionary = model.parts[id]
		var col := CollisionShape3D.new()
		col.set_meta("part_id",id)
		col.shape = model.cells[id].surface
		forms[id] = col
		skins[id] = _skin(id,p)
		col.add_child(skins[id])
		spins[id] = 0.0
	_install(0,Transform3D.IDENTITY,Vector3.ZERO,Vector3.ZERO)
	main.freeze = true
	set_physics_process(false)


func frame(uid: int) -> Transform3D:
	return bodies[uid].transform.translated_local(-model.groups[uid].center)


func _install(uid: int,at: Transform3D,v: Vector3,w: Vector3) -> void:
	var g: Dictionary = model.groups[uid]
	var car: bool = model.owner[model.ids.core]==uid
	var b := RigidBody3D.new()
	b.transform = at.translated_local(g.center)
	b.mass = g.kg
	var inertia := Vector3.ZERO
	for id in g.ids:
		var p: Dictionary = model.parts[id]
		inertia += Model.Payload.box_inertia(p.kg,p.size,p.center-g.center)
	b.inertia = inertia
	b.center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	b.center_of_mass = Vector3.ZERO
	b.max_contacts_reported = 6
	b.continuous_cd = true
	b.linear_damp = 0.06 if car else 0.75
	b.angular_damp = 0.95
	b.physics_material_override = PhysicsMaterial.new()
	b.physics_material_override.friction = 0.58
	add_child(b)
	bodies[uid] = b
	if car:
		main = b
		b.sleeping_state_changed.connect(_support_changed)
	else:
		debris[uid] = {"age":0,"stable":0}
	for id in g.ids:
		var col: CollisionShape3D = forms[id]
		if col.get_parent():
			col.reparent(b,false)
		else:
			b.add_child(col)
		col.position = model.parts[id].center-g.center+model.cells[id].shift
		if id in model.wheels:
			# The rolling contact handles tread travel, the smaller convex
			# core limits suspension bottoming. Free wheels use their full hull.
			if car:
				var hull := ConvexPolygonShape3D.new()
				var pts: PackedVector3Array = model.cells[id].rim.duplicate()
				for i in pts.size():
					pts[i] *= Vector3(0.65,0.65,1)
				hull.points = pts
				col.shape = hull
			else:
				col.shape = model.cells[id].surface
				skins[id].position = Vector3.ZERO
	b.linear_velocity = v
	b.angular_velocity = w
	rebuilds += 1


func controls(demand: float,turn: float,stop: bool) -> void:
	throttle = demand
	steering = turn
	brake = stop
	model.throttle(absf(demand)>0.01 and not stop)
	if parked and (model.watts>0 or absf(turn)>0.01):
		_wake()


# When the chassis rests on loose parts it must wake if they move away.
func _support_changed() -> void:
	if parked and not main.freeze and not main.sleeping:
		_wake()


func _wake() -> void:
	main.freeze = false
	main.sleeping = false
	parked = false
	quiet = 0
	set_physics_process(true)


func speed() -> float:
	return main.linear_velocity.dot(main.basis.x)


func _wheel(id: int,dt: float) -> void:
	var p: Dictionary = model.parts[id]
	var r: Dictionary = model.layers.records[id]
	var flat: bool = r.pressure==0
	var radius := Model.FLAT_RADIUS if flat else Model.RADIUS
	var steering_angle := steering*0.48/(1+absf(speed())*0.065) if p.at.x>0 else 0.0
	var basis_wheel := main.basis*Basis(Vector3.UP,steering_angle)
	var heading := basis_wheel.x.slide(Vector3.UP).normalized()
	var side := heading.cross(Vector3.UP)
	var hub: Vector3 = main.basis*(p.center-model.groups[model.owner[id]].center)
	var height: float = main.position.y+hub.y
	var arm := hub-Vector3.UP*radius
	var v := main.linear_velocity+main.angular_velocity.cross(arm)
	var longitudinal := v.dot(heading)
	var travel := radius+REST-height
	var normal := clampf(travel*30000.0-v.y*2600.0,0,12000)
	if travel>0 and normal>0 and main.basis.y.y>0.35:
		contacts += 1
		var motor: int = model.axle[id]
		var power := model.shaft_w(motor)*minf(1.0,model.deadline/dt)
		var drive := signf(throttle)*minf(890.0,power/maxf(1.0,absf(longitudinal))) if power>0 else 0.0
		var resistance := 1350.0 if brake else (94.0 if flat else 11.0)
		var fx := drive-clampf(longitudinal*resistance,-normal,normal)
		var fy := -v.dot(side)*2850
		var grip := (0.34 if flat else 1.08)*clampf(1.0-r.hub*0.02-r.shaft*0.018,0.36,1.0)
		var friction := (heading*fx+side*fy).limit_length(grip*normal)
		main.apply_force(Vector3.UP*normal+friction,arm)
		spins[id] -= longitudinal*dt/radius
	var skin: Node3D = skins[id]
	skin.position.y = clampf(radius-height,-REST,0.105)-r.stroke
	skin.basis = Basis(Vector3.UP,steering_angle)*Basis(Vector3.RIGHT,r.camber)*Basis(Vector3.BACK,spins[id])


func _physics_process(dt: float) -> void:
	if not parked:
		visits += 1
		contacts = 0
		for id in model.wheels_live:
			_wheel(id,dt)
		model.consume(dt)
		if _traction_idle() and main.linear_velocity.length()<0.075 and main.angular_velocity.length()<0.055 and (contacts>=3 or main.get_contact_count()>0):
			quiet += 1
			if quiet>=45:
				main.linear_velocity = Vector3.ZERO
				main.angular_velocity = Vector3.ZERO
				if contacts>=3:
					main.freeze = true
				else:
					main.sleeping = true
				parked = true
		else:
			quiet = 0
	for id in model.elastic.keys():
		var cell: Model.Cage = model.cells[id]
		if not cell.relax(dt):
			model.elastic.erase(id)
		if cell.update_compression():
			if id not in model.wheels:
				forms[id].shape = cell.active_surface
			skins[id].apply_spring(cell.compression)
	model.layers.advance(dt,func(_id): pass)
	for uid in debris.keys():
		var b: RigidBody3D = bodies[uid]
		var g: Dictionary = debris[uid]
		g.age += 1
		if g.age==180:
			b.linear_damp = 2.5
			b.angular_damp = 5.0
		if not g.stable:
			g.anchor = b.transform
		var at: Transform3D = g.anchor
		if b.position.distance_to(at.origin)>0.025 or b.quaternion.angle_to(at.basis.get_rotation_quaternion())>0.22:
			g.stable = 0
			continue
		g.stable += 1
		if (g.stable>=32 and b.get_contact_count()>0) or b.position.y < -12:
			b.linear_velocity = Vector3.ZERO
			b.angular_velocity = Vector3.ZERO
			b.sleeping = true
			debris.erase(uid)
	if parked and not debris and not model.elastic and not model.layers.moving:
		set_physics_process(false)


func set_heat(on: bool) -> void:
	heat = on
	for id in skins:
		skins[id].apply_cage(model.cells[id],heat)


func _use_box(_id: int) -> bool:
	return true


func pick(origin: Vector3,ray: Vector3,reach := INF) -> Dictionary:
	var best := reach+0.00001
	var result := {}
	for id in forms:
		if not _use_box(id):
			continue
		var p: Dictionary = model.parts[id]
		var inv: Transform3D = skins[id].global_transform.affine_inverse()
		var local := inv*origin
		var direction := inv.basis*ray
		var hit = _box_hit(id,p,local,direction)
		if hit==null:
			continue
		var rubber := false
		if id in model.wheels:
			# Intersect the round tread or sidewall, not the corners of its box.
			var r := Model.RADIUS if model.layers.records[id].pressure>0 else Model.FLAT_RADIUS
			var a := Vector2(direction.x,direction.y)
			var q := Vector2(local.x,local.y)
			var d := q.dot(a)
			var disc := d*d-a.length_squared()*(q.length_squared()-r*r)
			if disc<0:
				continue
			var distance: float = local.distance_to(hit)
			if a.length_squared()>0.000001:
				distance = maxf(distance,(-d-sqrt(disc))/a.length_squared())
			hit = local+direction*distance
			if absf(hit.z)>p.size.z/2+0.001 or Vector2(hit.x,hit.y).length()>r+0.001:
				continue
			rubber = Vector2(hit.x,hit.y).length()>0.30
		var length := local.distance_to(hit)
		if length>=best:
			continue
		best = length
		result = {"id":id,"point":p.center+hit,"world":origin+ray*length,"rubber":rubber,"normal":direction}
	return result


func impact(hit: Dictionary,ray: Vector3,joules: float,_spread: float) -> bool:
	var start := Time.get_ticks_usec()
	var id: int = hit.id
	var uid: int = model.owner[id]
	var old: RigidBody3D = bodies[uid]
	var pose := frame(uid)
	var origin := old.position
	var v := old.linear_velocity
	var w := old.angular_velocity
	var result := model.damage(id,hit.point,hit.normal,joules,hit.rubber)
	if not result:
		return false
	var cell: Model.Cage = model.cells[id]
	for pane in model.layers.panes:
		if model.layers.records[pane].glass>0:
			skins[pane].crack(model.parts[pane])
	skins[id].apply_cage(cell,heat)
	if id in model.wheels and old!=main:
		forms[id].shape = cell.surface
	if id not in model.wheels:
		forms[id].shape = cell.surface
		forms[id].position += cell.shift-forms[id].get_meta("shift",Vector3.ZERO)
		forms[id].set_meta("shift",cell.shift)
	_repartition(uid,old,pose,origin,v,w)
	var target: RigidBody3D = bodies[model.owner[id]]
	if target==main:
		_wake()
	else:
		target.freeze = false
		target.sleeping = false
		debris[model.owner[id]] = {"age":0,"stable":0}
		set_physics_process(true)
	# New bodies may not yet have inverse mass in the physics server.
	# Use the compiled mass and diagonal inertia, with a bounded transfer.
	var momentum: float = hit.get("momentum",sqrt(joules*12))
	var impulse := ray*minf(momentum*0.54,target.mass*8.0)
	var torque: Vector3 = (hit.world-target.position).cross(impulse)
	target.linear_velocity += impulse/target.mass
	target.angular_velocity += (target.basis*((target.basis.inverse()*torque)/target.inertia)).limit_length(9.0)
	if id==model.battery and model.pack_failed:
		for mat in skins[id].paints:
			mat.set_shader_parameter("glow",0.0)
			mat.set_shader_parameter("paint",Color("593730"))
	last_hit = "%s   /   %.0f Дж   /   %.0f мм   /   разрывов %d"%[result.material,joules,1000*result.depth,result.severed]
	last_us = Time.get_ticks_usec()-start
	return true


func _repartition(uid: int,old: RigidBody3D,pose: Transform3D,origin: Vector3,v: Vector3,w: Vector3) -> void:
	var split: bool = not model.groups.has(uid) or model.groups[uid].ids.size()!=old.get_child_count()
	if split:
		if old==main:
			parked = false
			quiet = 0
		debris.erase(uid)
		bodies.erase(uid)
		var children := {}
		for col in old.get_children():
			children[model.owner[col.get_meta("part_id")]] = true
		for child in children:
			var g: Dictionary = model.groups[child]
			var offset: Vector3 = pose*g.center-origin
			_install(child,pose,v+w.cross(offset),w)
		old.free()


func _traction_idle() -> bool:
	return model.watts==0


func _box_hit(_id: int,p: Dictionary,local: Vector3,direction: Vector3):
	return AABB(-p.size*0.5,p.size).intersects_ray(local,direction)
