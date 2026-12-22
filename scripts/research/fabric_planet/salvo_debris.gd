extends "mono_debris.gd"
## Each fragment gets its own settling window. Launching another round
## cannot reset the damping of older fragments.
func launch(parts: Array,at: Transform3D,kick: Vector3,tint := color) -> void:
	super.launch(parts,at,kick,tint)
	var g: Dictionary = active.back()
	g.body.max_contacts_reported = 4
	g.age = 0
	g.stable = 0


func tick() -> void:
	for i in range(active.size()-1,-1,-1):
		var g: Dictionary = active[i]
		var b: RigidBody3D = g.body
		g.age += 1
		if g.age==100:
			b.linear_damp = 8.0
			b.angular_damp = 15.0
		if g.age==220:
			b.linear_damp = 19.0
			b.angular_damp = 39.0
		if not g.stable:
			g.anchor = b.transform
		var at: Transform3D = g.anchor
		var swing := b.quaternion.angle_to(at.basis.get_rotation_quaternion())
		if b.position.distance_to(at.origin)>rest_distance or swing>(0.35 if g.kg<8.0 or g.age>=220 else 0.13):
			g.stable = 0
			continue
		g.stable += 1
		if g.stable>=32 and b.get_contact_count()>0:
			park(g)
			active.remove_at(i)
			baked += 1
