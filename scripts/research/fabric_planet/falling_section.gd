extends RigidBody3D
## Save contact data only. The structure may be edited on the next game tick,
## never while the physics server is flushing contacts.
var contacts := []
var previous := Vector3.ZERO
var spin := Vector3.ZERO
var struck := {}


func _integrate_forces(state: PhysicsDirectBodyState3D) -> void:
	if previous.length_squared()>4.0 or spin.length_squared()>0.25:
		for j in state.get_contact_count():
			var other := state.get_contact_collider_object(j)
			if not other is StaticBody3D and not other is RigidBody3D:
				continue
			var offset := state.get_contact_local_position(j)-state.transform.origin
			var normal := state.get_contact_local_normal(j)
			var speed := -(previous+spin.cross(offset)).dot(normal)
			if speed<2.0:
				continue
			if not other is StaticBody3D or other.has_meta("rubble"):
				if mass>=100 and not struck.has(-1) and state.get_contact_local_normal(j).y>0.5:
					contacts.append([-1,0.5*mass*speed*speed,state.get_contact_collider_position(j)])
					struck[-1] = true
				continue
			var owner: int = other.shape_find_owner(state.get_contact_collider_shape(j))
			var shape: Object = other.shape_owner_get_owner(owner)
			if shape==null or not shape.has_meta("part"):
				continue
			var id: int = shape.get_meta("part")
			if struck.has(id):
				continue
			struck[id] = true
			contacts.append([id,0.5*mass*speed*speed,state.get_contact_collider_position(j)])
	previous = state.linear_velocity
	spin = state.angular_velocity
