extends RefCounted
## Earth logging uses chart-space transforms. Generated trees use body coordinates.
const Chart = preload("res://scripts/world/earth/earth_voxel_map.gd")
const KINDS := ["spruce", "pine", "birch", "oak"]


static func local_tree(row: Array, anchor: Basis) -> Dictionary:
	var world: Transform3D = row[2]
	var inverse := anchor.transposed()
	return {"group": KINDS.find(row[0]), "pose": Transform3D(inverse * world.basis,
		Chart.CENTER + inverse * world.origin)}


static func pack(tree: Dictionary) -> Array:
	var pose: Transform3D = tree.pose
	var q := pose.basis.orthonormalized().get_rotation_quaternion()
	var scale := pose.basis.get_scale()
	return [tree.group, pose.origin.x, pose.origin.y, pose.origin.z, q.x,q.y,q.z,q.w, scale.x,scale.y,scale.z]


static func unpack(row: Array) -> Dictionary:
	var basis := Basis(Quaternion(row[4],row[5],row[6],row[7]).normalized())
	return {"group": int(row[0]), "pose": Transform3D(basis.scaled_local(Vector3(row[8],row[9],row[10])),
		Vector3(row[1],row[2],row[3]))}
