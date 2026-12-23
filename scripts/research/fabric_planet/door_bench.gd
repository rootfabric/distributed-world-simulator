extends Node3D
const Glass = preload("blender_glass.gd")
const PanelLayer = preload("door_panel.gd")
const Parts = preload("door_parts.gd")
const Paint = preload("ev_skin.gd")
const Hinge = preload("hinge.gd")
const Graph = preload("fracture_graph.gd")
const Layers = preload("crash_layers.gd")
const ShellMesh = preload("shell_mesh.gd")
const OPEN := 1.12
signal pose_changed
var outer_sample := Callable()
var outer_key := ""
var outer_color := Color.WHITE
var outline := []
var trim := []
var finish: Shader
var mounted := false
var released := false
var reverse_window := false
var reinforced := false
var leaf: Node3D
var outer: PanelLayer
var inner: PanelLayer
var parts: Parts
var joint: Hinge
var mounts := Graph.new()
var glazing := Layers.new()
var free_body: RigidBody3D
var fragments := []
var shards_kg := 0.0
var beam_work := 0.0
var bend := 0.0
var beam_live := true
var latched := true
var jammed := false
var target := -1.0
var sag := 0.0
var visits := 0
var last_us := 0
var last := ""
var cutaway := false
var last_part := ""
var initial_kg := 0.0


func _ready() -> void:
	if mounted:
		leaf = Node3D.new()
	else:
		_stand()
		leaf = AnimatableBody3D.new()
		leaf.sync_to_physics = false
		leaf.collision_layer = 4
		leaf.collision_mask = 0
	add_child(leaf)
	outer = PanelLayer.new(leaf,true,outer_sample,0.0,outer_key if outer_key else ("outer" if mounted else ""))
	if outer_key:
		outer.paint.shader = finish
		outer.paint.set_shader_parameter("tint",outer_color)
	inner = PanelLayer.new(leaf,false,Callable(),0.0,"inner" if mounted else "")
	parts = Parts.new(leaf,reverse_window,outline)
	if finish:
		parts.glass.material_override = Glass.material()
		for item in trim:
			var node := Paint.mesh(leaf,item.mesh,Vector3(Parts.WIDTH/2,0.95,0),item.color)
			node.rotation.y = PI if item.side<0 else 0.0
			parts.bonded_trim(node)
	glazing.records.append({"glass":0.0,"gone":false,"seal_limit":Layers.COEFFICIENTS.seal.seal_limit,
		"fracture":Layers.GLASS_LIMIT})
	initial_kg = mass()
	joint = Hinge.new(Vector2(Parts.WIDTH/2,0),0,{"length":Parts.WIDTH,"mass":initial_kg})
	mounts.add_part(Vector3.ZERO,initial_kg)
	for i in 3:
		var at: Vector3 = parts.pins[i]
		var other := mounts.add_part(at,0.1)
		var strength := 145.0 if i==2 else 210.0
		mounts.connect_parts(0,other,at,Vector3.BACK,1.0,{"opening":strength,"shear":strength*1.2,"grain":0.0})
	last = "E открывает дверь. L блокирует замок. Бирюзовые узлы — петли, жёлтый — защёлка."
	set_physics_process(false)


func _stand() -> void:
	for x in [-0.094,Parts.WIDTH+0.094]:
		Paint.box(self,Vector3(x,0.78,0),Vector3(0.14,1.56,0.15),"405568")
		Paint.box(self,Vector3(x,0.034,0),Vector3(0.30,0.068,0.92),"253748")
		for y in [0.14,1.42]:
			Paint.box(self,Vector3(x,y,0),Vector3(0.151,0.048,0.161),"e09a33")
	for pin in Parts.PINS:
		Paint.box(self,Vector3(pin.x,pin.y,0),Vector3(0.081,0.094,0.132),"1a2c35")
	Paint.box(self,Vector3(0.82,0.099,-0.015),Vector3(1.82,0.11,0.103),"2d3f54")


func _rib_mass() -> float:
	return Parts.RIB_KG+(3.0 if reinforced else 0.0)


func mass() -> float:
	return Parts.FRAME_KG+outer.sheet.mass+inner.sheet.mass+(_rib_mass() if beam_live else 0.0)+Parts.GLASS_KG-shards_kg


func alive(i: int) -> bool:
	return mounts.bonds[i].damage<1.0


func hinges() -> int:
	return int(alive(0))+int(alive(1))


func door_state() -> String:
	if free_body or released:
		return "Отделена"
	if hinges()==0:
		return "На защёлке"
	if jammed:
		return "Заклинило"
	if latched:
		return "Заперта" if joint.locked else "Закрыта"
	if hinges()==1:
		return "Одна петля"
	return "Открыта" if joint.angle>0.02 else "Без фиксации"


func toggle_lock() -> void:
	if free_body or released or not latched or not alive(2):
		last = "Замок можно запереть только при закрытой защёлке."
		return
	joint.locked = not joint.locked
	last = "Замок заперт" if joint.locked else "Замок разблокирован"


func toggle_door() -> void:
	if free_body or released:
		last = "Дверь отделена. H — новая дверь."
		return
	if joint.locked or jammed:
		last = "Снимите блокировку клавишей L." if joint.locked else "Металл зажал защёлку. Выбейте жёлтый узел."
		return
	if not hinges():
		latched = false
		_detach(Vector3.ZERO)
		return
	if target>0 or (target<0 and joint.angle>0.1):
		target = 0.0
		last = "Закрывание"
	else:
		target = OPEN
		latched = false
		last = "Открывание"
	set_physics_process(true)


func show_inside(on: bool) -> void:
	cutaway = on and not free_body
	if not free_body and not released:
		outer.set_visible(not cutaway)


func _mount_hit(i: int,dir: Vector3,energy: float) -> void:
	var link: Dictionary = mounts.bonds[i]
	link.damage = minf(1.0,link.damage+energy/mounts.cost(link,dir))
	last = "Повреждение крепления  %.0f %%"%(100*link.damage)
	if alive(i):
		return
	mounts.broken += 1
	parts.remove(parts.mounts[i])
	if i==2:
		last = "Замок разрушен"
		joint.locked = false
		latched = false
		jammed = false
		target = -1
	else:
		last = "Сорвана верхняя петля" if i==0 else "Сорвана нижняя петля"
	if not hinges() and not latched:
		_detach(dir)
	elif not hinges():
		last += "  /  дверь держится на защёлке"


func _glass_hit(point: Vector3,energy: float) -> void:
	glazing._glass(0,energy/Parts.GLASS_KG)
	if glazing.pending:
		glazing.pending.clear()
		glazing.records[0].gone = true
		shards_kg = Parts.GLASS_KG
		parts.glass.visible = false
		parts.glass_col.disabled = true
		last = "Стекло разбито  /  проём открыт"
		var chips := CPUParticles3D.new()
		chips.position = leaf.transform*point
		chips.amount = 70
		chips.one_shot = true
		chips.lifetime = 0.68
		chips.explosiveness = 1
		chips.spread = 160
		chips.direction = Vector3.DOWN
		chips.initial_velocity_min = 0.45
		chips.initial_velocity_max = 1.65
		chips.gravity = Vector3.DOWN*9.81
		chips.mesh = BoxMesh.new()
		chips.mesh.size = Vector3(0.028,0.042,0.005)
		var tint := StandardMaterial3D.new()
		tint.albedo_color = Color("99ddef")
		chips.mesh.material = tint
		chips.finished.connect(chips.queue_free)
		add_child(chips)
		chips.emitting = true
	elif glazing.records[0].glass>0:
		if finish:
			if energy/Parts.GLASS_KG>=glazing.records[0].seal_limit:
				Glass.mark(parts.glass.material_override,point,Vector3.BACK,glazing.records[0].glass)
		else:
			parts.crack(point)
		last = "Трещина в стекле"
	else:
		last = "Стекло выдержало удар"


func _velocity(at: Vector3) -> Vector3:
	return Vector3.UP.cross(at)*joint.speed


func _beam_hit(dir: Vector3,energy: float) -> void:
	beam_work += energy
	bend = clampf(bend+dir.z*energy*0.00012*Parts.RIB_KG/_rib_mass(),-0.084,0.084)
	parts.bend(bend)
	for panel in [outer,inner]:
		panel.constrain(bend,true,true)
		panel.flush()
	last = "Усилитель  /  прогиб %.0f мм"%(1000*absf(bend))
	if beam_work<1850*_rib_mass()/Parts.RIB_KG:
		return
	beam_live = false
	var piece := RigidBody3D.new()
	piece.mass = _rib_mass()
	piece.transform = leaf.transform
	piece.center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	piece.center_of_mass = Vector3(0.82,Parts.RIB_Y,0.012+bend*0.6)
	# Released internal members can slide out without colliding with their
	# own thin, partially torn shell. They still hit the test floor.
	piece.collision_layer = 2
	piece.collision_mask = 1
	add_child(piece)
	for bar in parts.beam:
		bar.col.reparent(piece,false)
		bar.model.reparent(piece,false)
	piece.linear_velocity = _velocity(piece.transform*piece.center_of_mass)+leaf.basis*dir*0.6
	fragments.append(piece)
	last = "Сорваны опоры усилителя"


func _sheet_hit(panel: PanelLayer,p: Vector3,dir: Vector3,energy: float,compact: bool) -> void:
	# Reserve transmitted work before denting the first layer. It is only
	# applied along the actual ray and cannot be spent again on the next layer.
	var s := panel.sheet
	var rib := parts.pass_through(p,dir,0.25,true) if beam_live else {}
	var reserve := 0.0
	if rib and energy>145:
		reserve = (energy-145)*0.83
	elif compact and energy>320:
		reserve = (energy-320)*0.48
	var holes := s.lost
	s.strike(p,dir,energy-reserve,compact)
	last = ("Обшивка  /  " if panel.outer else "Внутренний лист  /  ")+s.last
	if rib and reserve>0:
		_beam_hit(dir,reserve)
	elif reserve>0 and holes<s.lost:
		var other := inner if panel.outer else outer
		var next := other.hit(p+dir*0.001,dir,0.32)
		if next:
			other.sheet.strike(next.point,dir,reserve,compact)
			last += "  /  удар по второму листу"
			_publish(other,dir)
	_publish(panel,dir)
	if latched and not jammed and alive(2) and (outer.latch_pinched() or inner.latch_pinched()):
		jammed = true
		last += "  /  защёлку зажало"


func _publish(panel: PanelLayer,dir: Vector3) -> void:
	panel.constrain(bend,beam_live,false)
	panel.flush()
	for group in panel.sheet.releases:
		var piece := ShellMesh.piece_for(panel.sheet,panel.paint,group)
		piece.transform = leaf.transform*piece.transform
		piece.collision_layer = 2
		piece.collision_mask = 1
		add_child(piece)
		piece.linear_velocity = _velocity(piece.position)+leaf.basis*dir*0.48
		fragments.append(piece)
	panel.sheet.releases.clear()


func _detach(dir: Vector3) -> void:
	show_inside(false)
	for panel in [outer,inner]:
		panel.sheet.relax(1.0)
		panel.flush()
	if mounted:
		released = true
		set_physics_process(false)
		last = "Дверь отделена от кузова"
		return
	free_body = RigidBody3D.new()
	free_body.transform = leaf.transform
	free_body.mass = mass()
	free_body.center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	free_body.center_of_mass = Vector3(0.82,0.81,0.02)
	free_body.continuous_cd = true
	free_body.angular_damp = 1.35
	add_child(free_body)
	if parts.glass.visible:
		# Approximate the pane with inscribed strips only after detachment.
		for i in 6:
			var x := 0.12+i*0.086
			var col := CollisionShape3D.new()
			col.shape = BoxShape3D.new()
			col.shape.size = Vector3(1.57-x,0.085,0.012)
			col.position = Vector3((1.57+x)/2,1.19+i*0.082,0)
			free_body.add_child(col)
	for child in leaf.get_children():
		if child is CollisionShape3D and (child.disabled or child.shape is ConcavePolygonShape3D or not child.shape):
			continue
		child.reparent(free_body,false)
	for panel in [outer,inner]:
		panel.proxy_shapes(free_body)
	leaf.free()
	free_body.linear_velocity = _velocity(free_body.transform*free_body.center_of_mass)+free_body.basis*dir*0.52
	free_body.angular_velocity = Vector3(0.4,joint.speed,0.15)
	last = "Последняя опора потеряна  /  дверь отделена"
	set_physics_process(false)


func pick(origin: Vector3,ray: Vector3,reach := INF) -> Dictionary:
	if free_body or released:
		return {}
	var inv := leaf.global_transform.affine_inverse()
	var local := inv*origin
	var dir := inv.basis*ray
	var hit := parts.pass_through(local,dir,reach+0.000001)
	for panel in [outer,inner]:
		var skin: Dictionary = panel.hit(local,dir,hit.get("distance",reach+0.000001))
		if skin:
			hit = skin
	if hit:
		hit.world = leaf.to_global(hit.point)
	return hit


func impact(hit: Dictionary,ray: Vector3,joules: float,spread: float) -> bool:
	if free_body or released or not hit or joules<=0 or not is_finite(joules):
		return false
	var start := Time.get_ticks_usec()
	var d := leaf.global_basis.inverse()*ray
	last_part = hit.part
	match hit.part:
		"hinge","lock": _mount_hit(hit.index,d,joules)
		"glass": _glass_hit(hit.point,joules)
		"beam": _beam_hit(d,joules)
		"outer","inner": _sheet_hit(outer if hit.part=="outer" else inner,hit.point,d,joules,spread<1)
		_: last = "Удар в стальную рамку"
	if not free_body and not released:
		joint.inertia = mass()*Parts.WIDTH*Parts.WIDTH/3.0
		if not latched and hinges() and hit.part!="glass":
			var momentum: float = hit.get("momentum",sqrt(2*joules))
			joint.speed = clampf(joint.speed+hit.point.cross(d*momentum).y*(-1.0 if mounted else 1.0)/joint.inertia,-2.0,2.0)
		set_physics_process(true)
	last_us = Time.get_ticks_usec()-start
	return true


func _physics_process(dt: float) -> void:
	visits += 1
	var moving := false
	for panel in [outer,inner]:
		if panel.sheet.spring:
			panel.sheet.relax(dt)
			panel.flush()
			moving = true
	if not latched and hinges():
		var torque := -joint.speed*joint.inertia*2.9
		if target>=0:
			torque = joint.inertia*clampf((target-joint.angle)*47.0-12.0*joint.speed,-9,9)
		joint.advance(torque,dt,[])
		if target>=0 and absf(joint.angle-target)<0.009 and absf(joint.speed)<0.06:
			joint.angle = target
			joint.speed = 0
			if target==0 and alive(2) and hinges()==2:
				latched = true
			target = -1
		moving = moving or target>=0 or joint.speed!=0
	var tilt := 0.0
	var anchor := Vector3.ZERO
	if not hinges():
		tilt = 0.14
		anchor = parts.pins[2]
	elif hinges()==1 and not latched:
		tilt = -0.105
		anchor = parts.pins[0 if alive(0) else 1]
	sag = move_toward(sag,tilt,dt*0.38)
	var lean := Basis(Vector3.BACK,sag)
	var turn := Basis(Vector3.UP,-joint.angle if mounted else joint.angle)
	leaf.transform = Transform3D(turn*lean,turn*(anchor-lean*anchor))
	if mounted:
		pose_changed.emit()
	if not moving and sag==tilt:
		set_physics_process(false)
