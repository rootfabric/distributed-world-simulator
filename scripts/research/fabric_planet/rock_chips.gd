extends "mono_debris.gd"
## Same FABRIC sleep and static recompilation cycle as panel debris.
const Surface = preload("rock_surface.gd")
var rock: RefCounted


func _node(parts: Array,at: Transform3D,dynamic: bool,_tint: Color) -> PhysicsBody3D:
	var obj: PhysicsBody3D = RigidBody3D.new() if dynamic else StaticBody3D.new()
	obj.transform = at
	var group: Dictionary = parts[0]
	var surface := Surface.new()
	surface.build(rock,group.ids,group.center,true)
	var view := MeshInstance3D.new()
	view.mesh = surface.mesh(group.center)
	obj.add_child(view)
	for id in group.ids:
		var cell: Dictionary = rock.cells[id]
		var points := PackedVector3Array()
		for f in cell.faces:
			for p in f.poly:
				var local: Vector3 = p.lerp(cell.center,0.025)-group.center
				if not points.has(local):
					points.append(local)
		var shape := ConvexPolygonShape3D.new()
		shape.points = points
		shape.margin = 0.001
		var col := CollisionShape3D.new()
		col.shape = shape
		obj.add_child(col)
	add_child(obj)
	return obj


func launch(parts: Array,at: Transform3D,kick: Vector3,tint := color) -> void:
	var body: RigidBody3D = _node(parts,at,true,tint)
	body.mass = parts[0].kg
	body.max_contacts_reported = 8
	body.physics_material_override = PhysicsMaterial.new()
	body.physics_material_override.rough = true
	body.gravity_scale = 0.0
	body.constant_force = Vector3.DOWN*9.81*body.mass
	body.linear_velocity = kick
	body.angular_velocity = kick.cross(Vector3(0.3,1.3,-0.6))
	body.linear_damp = 0.35
	body.angular_damp = 1.4
	body.continuous_cd = true
	active.append({"body":body,"parts":parts,"kg":body.mass,"color":tint,"age":0,"stable":0})
	quiet = 0
	frames = 0


# A rocking piece must not hold an entire scree pile awake. Bound the
# drift over a continuous contact window, including small solver jitter.
func tick() -> void:
	for i in range(active.size()-1,-1,-1):
		var g: Dictionary = active[i]
		var body: RigidBody3D = g.body
		g.age += 1
		if g.age==100:
			body.linear_damp = 8.0
			body.angular_damp = 15.0
		if g.age==220:
			body.linear_damp = 19.0
			body.angular_damp = 39.0
		if not g.stable:
			g.anchor = body.transform
		var at: Transform3D = g.anchor
		var swing := body.quaternion.angle_to(at.basis.get_rotation_quaternion())
		if body.get_contact_count()==0 or body.position.distance_to(at.origin)>rest_distance or swing>0.25:
			g.stable = 0
			continue
		g.stable += 1
		if g.stable>=32:
			park(g)
			active.remove_at(i)
			baked += 1


func detach(ids: Array, direction: Vector3, energy: float) -> void:
	var mass := 0.0
	var moment := Vector3.ZERO
	for id in ids:
		var cell: Dictionary = rock.cells[id]
		mass += cell.volume*rock.RHO
		moment += cell.volume*rock.RHO*cell.center
	var center := moment/mass
	var kick := direction.normalized()*minf(4.0,sqrt(2*energy/mass))
	launch([{"ids":ids,"center":center,"kg":mass}],Transform3D(Basis.IDENTITY,center),kick)


func split(_id := -1) -> bool:
	# Detached rock pieces have no rectangular subparts to bisect.
	return false
