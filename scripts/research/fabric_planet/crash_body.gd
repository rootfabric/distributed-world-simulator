extends RigidBody3D
## One connected component. Solver callbacks only collect observations.
var ids := []
var pivot := Vector3.ZERO
var incoming := Vector3.ZERO
var prior := Vector3.ZERO
var spin := Vector3.ZERO
var deformable := false
var loading := {}
var part_by_owner := {}
var touching := false
var impacts := []


func _integrate_forces(state: PhysicsDirectBodyState3D) -> void:
	touching = state.get_contact_count()>0
	var current := {}
	if deformable or ids.size()>1:
		for i in state.get_contact_count():
			var wall := state.get_contact_collider_object(i) as StaticBody3D
			if wall==null:
				continue
			var index := state.get_contact_local_shape(i)
			var id: int = ids[index]
			if deformable:
				id = part_by_owner[shape_find_owner(index)]
				var pair := Vector2i(id,int(wall.name=="Ground"))
				current[pair] = true
				if loading.has(pair):
					continue
			var n := state.get_contact_local_normal(i)
			var point := state.get_contact_local_position(i)
			# CCD can clip the last free step to the remaining separation.
			var speed := maxf(-n.dot(prior),-n.dot(incoming))-n.dot(spin.cross(point-state.transform.origin))
			if speed>1.5:
				impacts.append({"speed":speed,"id":id,"surface":wall.name,
					"normal":state.transform.basis.inverse()*n,
					"point":state.transform.affine_inverse()*point+pivot,
					"energy_v2":maxf(prior.length_squared(),incoming.length_squared())})
	loading = current
	prior = incoming if state.get_contact_count()==0 else Vector3.ZERO
	incoming = state.linear_velocity
	spin = state.angular_velocity
