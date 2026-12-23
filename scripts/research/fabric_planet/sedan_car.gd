extends "ev_car.gd"
const Sedan = preload("sedan_model.gd")
const Coach = preload("sedan_skin.gd")
const Door = preload("door_bench.gd")
const BodySheet = preload("door_panel.gd")
const MeshTools = preload("shell_mesh.gd")
const PIVOT := Vector3(0.82,0.95,0)
const Glass = preload("blender_glass.gd")
const Lyra = preload("blender_body.gd")
const B2 = preload("blender_b2.gd")
var b2 := false
var lyra := false
var hit_faces := 0
var local_bakes := 0
var impact_label := ""
var spec: Sedan
var gates := {}
var panels := {}
var hulls := {}
var relaxing := {}
var scrap := []
var loose_kg := 0.0
var delta_ids := {}
var impact_count := 0
var last_step_us := 0
var crash := preload("sedan_crash.gd").new()
var history := []
var replaying := false
var tick_origin := 0


func _init(count := 10000,heavy := false,custom := false,triangles := false) -> void:
	b2 = triangles
	lyra = custom or triangles
	super(Sedan.new(false,count,heavy,B2 if b2 else (Lyra if lyra else null)))
	spec = model


func body_hash() -> String:
	return B2.asset_hash if b2 else (Lyra.asset_hash if lyra else "")


func _skin(id: int,p: Dictionary) -> Node3D:
	var skin := Glass.new() if lyra and p.style=="screen" else CarSkin.SkinPanel.new()
	if id in spec.doors:
		var door := Door.new()
		door.mounted = true
		door.reinforced = spec.reinforced
		door.reverse_window = p.center.x*p.side>0
		if lyra:
			Lyra.mount(door,p)
		gates[id] = door
		door.pose_changed.connect(_pose.bind(id))
		skin.add_child(door)
	elif spec.shells.has(id):
		panels[id] = B2.shape(skin,p) if b2 else (Lyra.shape(skin,p) if lyra else Coach.shape(skin,p,spec.shells[id]))
		if spec.shells[id]=="wing":
			var rim := BoxShape3D.new()
			rim.size = Vector3(1.32,0.19,0.14)
			forms[id].shape = rim
	elif lyra and Lyra.pieces.has(p.key):
		var custom_shape := Lyra.fit(skin,p,spec.cells[id])
		if skin is Glass:
			skin.install(spec.cells[id])
		if custom_shape:
			if p.key not in ["front","rear"]:
				forms[id].shape = custom_shape
			hulls[id] = custom_shape.get_meta("faces")
	elif id in spec.posts or id in spec.sills or id in spec.lamps or p.style in ["screen","sheet","deck","wire"]:
		var hull := Coach.fit(skin,p,spec.cells[id])
		if hull:
			forms[id].shape = hull
			hulls[id] = hull.get_meta("faces")
	else:
		skin.free()
		return super._skin(id,p)
	return skin


func _ready() -> void:
	super._ready()
	tick_origin = Engine.get_physics_frames()
	_lighting()


func _install(uid: int,at: Transform3D,v: Vector3,w: Vector3) -> void:
	super._install(uid,at,v,w)
	var b: RigidBody3D = bodies[uid]
	for id in spec.groups[uid].ids:
		if gates.has(id):
			_pose(id)
		if spec.shells.get(id)=="wing":
			forms[id].position.y += 0.25
			skins[id].position.y = -0.25
	if spec.owner[spec.battery]==uid:
		b.inertia += spec.pack.recipe.inertia-Model.Payload.box_inertia(spec.parts[spec.battery].kg,spec.Pack.SIZE,Vector3.ZERO)


func _pose(id: int) -> void:
	var d: Door = gates[id]
	var p: Dictionary = spec.parts[id]
	var axis := Basis(Vector3.UP,PI if p.side<0 else 0.0)
	var base := Transform3D(axis,-(axis*PIVOT))
	var home := Transform3D(Basis.IDENTITY,p.center-spec.groups[spec.owner[id]].center)
	# Move the single collision proxy with the hinge. The render leaf already
	# carries the hinge transform, so cancel that transform on its parent.
	var swing := d.leaf.transform
	forms[id].transform = home*base*swing*base.affine_inverse()
	d.transform = base*swing.affine_inverse()


func _use_box(id: int) -> bool:
	return not gates.has(id) and not panels.has(id)


func _box_hit(id: int,p: Dictionary,local: Vector3,direction: Vector3):
	if hulls.has(id):
		var points: PackedVector3Array = hulls[id]
		if lyra and skins[id].has_meta("ray_state"):
			var state := Lyra.refit(skins[id],spec.cells[id])
			if state.bounds.intersects_ray(local,direction)==null:
				return null
			points = state.faces
		var closest = null
		for i in range(0,points.size(),3):
			var h = Geometry3D.ray_intersects_triangle(local,direction,points[i],points[i+1],points[i+2])
			if h!=null and (closest==null or local.distance_squared_to(h)<local.distance_squared_to(closest)):
				closest = h
		return closest
	return super._box_hit(id,p,local,direction)


func pick(origin: Vector3,ray: Vector3,reach := INF) -> Dictionary:
	var best := super.pick(origin,ray,reach)
	var limit: float = origin.distance_to(best.world) if best else reach+0.000001
	for id in gates:
		var h: Dictionary = gates[id].pick(origin,ray,limit)
		if h and h.distance<limit:
			h.id = id
			best = h
			limit = h.distance
	for id in panels:
		var pose: Transform3D = skins[id].global_transform
		var inv := pose.affine_inverse()
		var h: Dictionary = panels[id].hit(inv*origin,inv.basis*ray,limit)
		if h:
			h.id = id
			h.world = pose*h.point
			best = h
			limit = h.distance
	return best


func _lighting() -> void:
	for lamp in spec.lamps:
		for mat in skins[lamp].paints:
			mat.set_shader_parameter("glow",2.8 if lamp in spec.lit else 0.0)
	for mat in skins[spec.cable].paints:
		mat.set_shader_parameter("paint",Color("4edace" if spec.wire_ok else "7b2420"))


func _shed(id: int,kg: float) -> void:
	if kg<=0:
		return
	var part: Dictionary = spec.parts[id]
	var uid: int = spec.owner[id]
	var g: Dictionary = spec.groups[uid]
	var b: RigidBody3D = bodies[uid]
	var removed := minf(kg,part.kg-0.01)
	var arm: Vector3 = part.center-g.center
	var old_com := b.center_of_mass
	var next: Vector3 = (old_com*g.kg-arm*removed)/(g.kg-removed)
	var inertia := b.inertia-Model.Payload.box_inertia(removed,part.size,arm-old_com)
	inertia -= Model.Payload.box_inertia(g.kg-removed,Vector3.ZERO,next-old_com)
	part.kg -= removed
	g.kg -= removed
	b.mass = g.kg
	b.inertia = inertia.max(Vector3.ONE*0.001)
	b.center_of_mass = next
	loose_kg += removed


func release(id: int) -> bool:
	var uid: int = spec.owner[id]
	var old: RigidBody3D = bodies[uid]
	var pose := frame(uid)
	if not spec.release(id):
		return false
	_repartition(uid,old,pose,old.position,old.linear_velocity,old.angular_velocity)
	_wake()
	delta_ids[id] = true
	return true


func operate(id: int,lock := false) -> void:
	var d: Door = gates[id]
	if d.released or spec.owner[id]!=spec.owner[0]:
		return
	if lock:
		d.toggle_lock()
	else:
		d.toggle_door()
	if d.released:
		release(id)
	last_hit = d.last
	delta_ids[id] = true


func _loose(piece: RigidBody3D,id: int,base: Transform3D) -> void:
	var b: RigidBody3D = bodies[spec.owner[id]]
	var local_velocity := piece.linear_velocity
	if piece.get_parent():
		piece.reparent(self)
	else:
		piece.transform = base*piece.transform
		add_child(piece)
	piece.collision_layer = 2
	piece.collision_mask = 1
	piece.linear_velocity = b.linear_velocity+b.angular_velocity.cross(piece.position-b.position)+base.basis*local_velocity
	scrap.append(piece)


func _panel_hit(id: int,h: Dictionary,ray: Vector3,joules: float,spread: float) -> void:
	if b2:
		var sheet: B2.Sheet = panels[id]
		var before_kg := sheet.mass
		var direction: Vector3 = skins[id].global_basis.inverse()*ray
		var n := sheet.lost
		if sheet.strike(h,direction,joules,spread<1):
			_shed(id,before_kg-sheet.mass)
			hit_faces += sheet.lost-n
			local_bakes += sheet.updated
			impact_label = "%s  •  %.1f мм  •  %d / %d участков"%[sheet.last,sheet.depth*1000,sheet.updated,sheet.tiles.size()]
			last_hit = impact_label
			if sheet.lost==sheet.live.size():
				forms[id].disabled = true
				if spec.owner[id]==0:
					release(id)
		return
	var panel: BodySheet = panels[id]
	var s := panel.sheet
	var pose: Transform3D = skins[id].global_transform
	var before := s.mass
	var dir := pose.basis.inverse()*ray
	s.strike(h.point,dir,joules,spread<1)
	# Keep the largest released island on the existing body proxy. Only
	# smaller islands need extra bodies. Never leave an empty carrier.
	if not s.anchor_count and s.releases:
		s.releases.sort_custom(func(a,b):return a.mass>b.mass)
		var keep: Dictionary = s.releases.pop_front()
		for cell in keep.cells:
			s.live[cell] = 1
		s.mass += keep.mass
		s.shed -= keep.mass
	for group in s.releases:
		_loose(MeshTools.piece_for(s,panel.paint,group),id,pose)
	s.releases.clear()
	_shed(id,before-s.mass)
	panel.flush()
	if s.spring:
		relaxing[id] = true
	if not s.anchor_count and spec.owner[id]==0:
		release(id)
	last_hit = s.last


func impact(hit: Dictionary,ray: Vector3,joules: float,spread: float) -> bool:
	if not hit or not is_finite(joules) or joules<=0 or ray.is_zero_approx() or not ray.is_finite():
		return false
	var start := Time.get_ticks_usec()
	var id: int = hit.id
	if gates.has(id) and (not hit.has("part") or gates[id].released):
		return false
	if not replaying:
		var info := hinge_state(id) if gates.has(id) else {}
		var relative: Vector3 = (gates[id].leaf.global_basis if gates.has(id) else skins[id].global_basis).inverse()*ray
		history.append([Engine.get_physics_frames()-tick_origin,hit.duplicate(),relative,joules,spread,info,spec.reserve(spec.battery)])
	if gates.has(id):
		var d: Door = gates[id]
		var before := d.mass()
		if not d.impact(hit,ray,joules,spread):
			return false
		_shed(id,before-d.mass())
		for piece in d.fragments:
			_loose(piece,id,d.global_transform)
		d.fragments.clear()
		if d.released:
			release(id)
		last_hit = d.last
	elif panels.has(id):
		_panel_hit(id,hit,ray,joules,spread)
	else:
		var previous := {}
		var direct := {}
		if lyra:
			for pane in spec.layers.panes:
				previous[pane] = spec.layers.records[pane].glass
			if id in previous:
				var state := Lyra.refit(skins[id],spec.cells[id])
				direct = Glass.anchor(hit.point-spec.parts[id].center,state.faces,state.rest)
		if not super.impact(hit,ray,joules,spread):
			return false
		for pane in previous:
			var work: float = spec.layers.records[pane].glass
			if work<=previous[pane] and not (id==pane and joules>=9.0*spec.parts[id].kg and work>0):
				continue
			var mark := direct
			if pane!=id:
				var rest: PackedVector3Array = hulls[pane]
				mark = Glass.anchor(hit.point-spec.parts[pane].center,rest,rest)
			if mark:
				Glass.mark(skins[pane].paints[0],mark.point,mark.axis,work)
		_lighting()
	delta_ids[id] = true
	impact_count += 1
	if gates.has(id) or panels.has(id):
		var b: RigidBody3D = bodies[spec.owner[id]]
		if b==main:
			_wake()
		b.sleeping = false
		var momentum: float = hit.get("momentum",sqrt(joules*2.0))
		b.apply_impulse(ray*minf(momentum*0.54,b.mass*4),hit.world-b.position)
		set_physics_process(true)
	last_us = Time.get_ticks_usec()-start
	return true


func set_heat(on: bool) -> void:
	super.set_heat(on)
	for p in panels.values():
		p.paint.set_shader_parameter("heat",on)
	for d in gates.values():
		d.outer.paint.set_shader_parameter("heat",on)
		d.inner.paint.set_shader_parameter("heat",on)


func _physics_process(dt: float) -> void:
	var start := Time.get_ticks_usec()
	crash.observe(self)
	var powered := spec.watts>0
	if parked and powered:
		spec.consume(dt)
	super._physics_process(dt)
	if powered and spec.watts==0:
		_lighting()
	if parked and spec.watts>0:
		set_physics_process(true)
	for id in relaxing.keys():
		var p: BodySheet = panels[id]
		p.sheet.relax(dt)
		p.flush()
		if not p.sheet.spring:
			relaxing.erase(id)
	if relaxing or crash.pending:
		set_physics_process(true)
	last_step_us = Time.get_ticks_usec()-start

func _traction_idle() -> bool:
	return spec.watts<spec.MOTOR_W


func controls(demand: float,turn: float,stop: bool) -> void:
	if demand==throttle and turn==steering and stop==brake:
		return
	super.controls(demand,turn,stop)


func power_changed() -> void:
	_lighting()
	if spec.watts>0:
		set_physics_process(true)
		if spec.watts>=spec.MOTOR_W and parked:
			_wake()


func service(command: String) -> bool:
	match command:
		"wire":
			spec.circuit(not spec.wire_ok)
			delta_ids[spec.cable] = true
			last_hit = "Кабель восстановлен" if spec.wire_ok else "Кабель разомкнут"
		"lights":
			spec.headlamps(not spec.lights)
			for id in spec.lamps:
				delta_ids[id] = true
			last_hit = "Свет включён" if spec.lights else "Свет выключен"
		"unload":
			if not parked or spec.owner[spec.cargo]!=spec.owner[0]:
				last_hit = "Остановитесь и проверьте наличие груза"
				return false
			var axes := main.basis
			var pos := main.position
			release(spec.cargo)
			var crate: RigidBody3D = bodies[spec.owner[spec.cargo]]
			crate.position = pos-axes.x*4
			crate.position.y = 0.33
			last_hit = "Ящик выгружен за машиной"
		_:
			return false
	power_changed()
	return true


func hinge_state(id: int) -> Dictionary:
	var d: Door = gates[id]
	return {"angle":d.joint.angle,"speed":d.joint.speed,"locked":d.joint.locked,
		"latched":d.latched,"target":d.target,"sag":d.sag,"released":d.released,"pose":d.leaf.transform}


func set_hinge(id: int,state: Dictionary) -> void:
	var d: Door = gates[id]
	d.joint.angle = state.angle
	d.joint.speed = state.speed
	d.joint.locked = state.locked
	d.latched = state.latched
	d.target = state.target
	d.sag = state.sag
	d.leaf.transform = state.pose
	if state.released and not d.released:
		d.released = true
		release(id)
	_pose(id)
	# A closed latch stops the joint but not the elastic return of either skin.
	var recovering := not d.outer.sheet.spring.is_empty() or not d.inner.sheet.spring.is_empty()
	var moving := d.target>=0 or d.joint.speed!=0 or not d.latched or d.hinges()==0
	d.set_physics_process(not d.released and (moving or recovering))
