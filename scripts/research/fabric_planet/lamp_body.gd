extends Node3D
const Circuit = preload("lamp_circuit.gd")
var circuit := Circuit.new()
var solid := StaticBody3D.new()
var modules := {}
var detached := {}
var lights := {}
var lenses := {}
var rocker: MeshInstance3D
var gauge := []
var active := {}
var parked := {}
var contacts := 0
signal settled


static func paint(hex: String,glow := 0.0) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(hex)
	mat.roughness = 0.53
	if glow>0:
		mat.emission_enabled = true
		mat.emission = Color(hex)
		mat.emission_energy_multiplier = glow
	return mat


static func block(parent: Node3D,at: Vector3,size: Vector3,hex: String,glow := 0.0) -> MeshInstance3D:
	var m := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = size
	m.mesh = mesh
	m.material_override = paint(hex,glow)
	m.position = at
	parent.add_child(m)
	return m


static func disc(parent: Node3D,at: Vector3,r: float,depth: float,hex: String) -> MeshInstance3D:
	var m := MeshInstance3D.new()
	var mesh := CylinderMesh.new()
	mesh.top_radius = r
	mesh.bottom_radius = r
	mesh.height = depth
	m.mesh = mesh
	m.material_override = paint(hex)
	m.rotation.x = PI/2
	m.position = at
	parent.add_child(m)
	return m


func _ready() -> void:
	add_child(solid)
	for id in circuit.parts:
		var p: Dictionary = circuit.parts[id]
		var col := CollisionShape3D.new()
		col.name = id
		col.position = p.at
		col.shape = BoxShape3D.new()
		col.shape.size = p.size
		solid.add_child(col)
		modules[id] = col
		_build(id,p,col)
	refresh()
	set_physics_process(false)


func _build(id: String,p: Dictionary,m: Node3D) -> void:
	match p.kind:
		"frame":
			block(m,Vector3.ZERO,p.size,"344958")
			if id=="head":
				block(m,Vector3(0,0.275,0),Vector3(2.17,0.065,0.48),"8da7af")
				block(m,Vector3(0,-0.235,0.195),Vector3(2.02,0.025,0.018),"f2a24c")
				for led in Circuit.LEDS:
					disc(m,Vector3(circuit.parts[led].at.x,0,0.19),0.145,0.02,"101921")
			elif id=="post":
				for y in [-0.88,0.75,1.43]:
					block(m,Vector3(0,y,0),Vector3(0.43,0.068,0.32),"77919d")
			else:
				block(m,Vector3(0,0.08,0),Vector3(0.96,0.05,0.80),"86979c")
		"source":
			block(m,Vector3.ZERO,p.size,"18252d")
			for side in [-1,1]:
				block(m,Vector3(side*0.37,0,0),Vector3(0.075,0.64,0.44),"d28135")
				block(m,Vector3(side*0.20,0.21,0.21),Vector3(0.094,0.022,0.012),"f7edd5")
				block(m,Vector3(-0.095 if side<0 else 0.15,0.32,-0.08),Vector3(0.1,0.07,0.12),"e87046" if side<0 else "48bace")
			block(m,Vector3(-0.20,0.21,0.21),Vector3(0.022,0.094,0.012),"f7edd5")
			for i in 7:
				gauge.append(block(m,Vector3((i-3)*0.072,-0.024,0.21),Vector3(0.05,0.116,0.012),"44e7be",0.7))
			for y in [-0.19,-0.23]:
				block(m,Vector3(0,y,0.208),Vector3(0.52,0.014,0.01),"647885")
		"wire":
			block(m,Vector3.ZERO,p.size,"45bed5" if id=="return" else "ff8046",0.18)
		"contact":
			block(m,Vector3.ZERO,p.size,"ed9d3a")
			block(m,Vector3(0,0,0.103),Vector3(0.235,0.31,0.032),"121d24")
			rocker = block(m,Vector3(0,0,0.145),Vector3(0.167,0.233,0.08),"eae6d7")
			block(rocker,Vector3(0,0.069,0.042),Vector3(0.086,0.02,0.006),"232c37")
		"led":
			disc(m,Vector3.ZERO,0.185,0.14,"13212b")
			disc(m,Vector3(0,0,0.071),0.157,0.026,"bbc5c3")
			lenses[id] = disc(m,Vector3(0,0,0.087),0.138,0.025,"fff4cd")
			var light := OmniLight3D.new()
			light.position = Vector3(0,-0.23,0.44)
			light.light_color = Color("ffdb94")
			light.omni_range = 5.5
			light.omni_attenuation = 1.25
			m.add_child(light)
			lights[id] = light


func refresh() -> void:
	var branches: Dictionary = circuit.output().branches
	rocker.rotation.x = 0.34 if circuit.closed else -0.34
	for id in lights:
		var amps: float = branches.get(id,0.0)
		lights[id].light_energy = amps*3.8
		lights[id].visible = amps>0
		lenses[id].material_override = paint("ffeaac",amps*8.0) if amps>0 else paint("536370")
	update_gauge()


func update_gauge() -> void:
	for i in gauge.size():
		gauge[i].visible = i*Circuit.CAPACITY_J < circuit.energy*gauge.size()


func pick(origin: Vector3,ray: Vector3) -> String:
	var result := ""
	var nearest := INF
	for id in modules:
		if not circuit.parts[id].intact:
			continue
		var p: Dictionary = circuit.parts[id]
		var box := AABB(p.at-p.size*0.5,p.size)
		if p.kind=="wire":
			box = box.grow(0.026)
		var hit = box.intersects_ray(origin,ray)
		if hit!=null and origin.distance_squared_to(hit)<nearest:
			result = id
			nearest = origin.distance_squared_to(hit)
	return result


func damage(id: String) -> bool:
	if not circuit.set_intact(id,false):
		return false
	var p: Dictionary = circuit.parts[id]
	var body := RigidBody3D.new()
	body.position = p.at
	body.mass = p.kg
	body.gravity_scale = 0.0
	body.constant_force = Vector3.DOWN*9.81*body.mass
	body.max_contacts_reported = 4
	body.continuous_cd = true
	body.linear_damp = 0.7
	body.angular_damp = 2.5
	add_child(body)
	modules[id].reparent(body)
	body.linear_velocity = Vector3(signf(p.at.x)*0.65,0.34,1.45)
	body.angular_velocity = Vector3(1.5,0.3,-0.8)
	detached[id] = body
	active[id] = {"stable":0,"age":0}
	set_physics_process(true)
	refresh()
	return true


func repair(id: String) -> bool:
	if not detached.has(id) or not circuit.set_intact(id,true):
		return false
	var m: CollisionShape3D = modules[id]
	m.reparent(solid,false)
	m.transform = Transform3D(Basis.IDENTITY,circuit.parts[id].at)
	detached[id].free()
	detached.erase(id)
	active.erase(id)
	parked.erase(id)
	set_physics_process(not active.is_empty())
	refresh()
	return true


func _physics_process(_dt: float) -> void:
	for id in active.keys():
		contacts += 1
		var body: RigidBody3D = detached[id]
		var g: Dictionary = active[id]
		g.age += 1
		if g.age==150:
			body.linear_damp = 12
			body.angular_damp = 24
		if g.age==220:
			body.linear_damp = 19
			body.angular_damp = 39
		if not g.stable:
			g.anchor = body.transform
		var at: Transform3D = g.anchor
		if body.position.distance_to(at.origin)>0.024 or body.quaternion.angle_to(at.basis.get_rotation_quaternion())>(0.35 if g.age>=220 else 0.18):
			g.stable = 0
			continue
		g.stable += 1
		if g.stable>=32 and body.get_contact_count()>0:
			var debris := StaticBody3D.new()
			debris.transform = body.transform
			add_child(debris)
			modules[id].reparent(debris,false)
			body.free()
			detached[id] = debris
			parked[id] = true
			active.erase(id)
	set_physics_process(not active.is_empty())
	if active.is_empty():
		settled.emit()
