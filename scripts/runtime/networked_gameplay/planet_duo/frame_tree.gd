extends RefCounted

# Spatial ancestry, coordinates and the assignment of a writer are distinct.
# Volumes are expressed in their parent's frame. A sibling overlap is ambiguous
# and is rejected on registration (including conservative rotated bounds).
var root_id := ""
var nodes := {}


func add(id: String, parent: String, pose: Transform3D, bounds: AABB, server: String) -> bool:
	if id.is_empty() or nodes.has(id) or server.is_empty() or not bounds.has_volume() or not bounds.is_finite():
		return false
	if not pose.is_finite() or not pose.basis.is_equal_approx(pose.basis.orthonormalized()):
		return false
	var frame3 := pose
	if not nodes.is_empty():
		if not nodes.has(parent) or not _fits(parent, pose * bounds, ""):
			return false
		nodes[parent].children.append(id)
		frame3 = nodes[parent].frame3 * pose
	elif not parent.is_empty():
		return false
	else:
		root_id = id
	nodes[id] = {"parent": parent, "children": [], "pose": pose, "bounds": bounds,
		"frame3": frame3, "inverse": frame3.affine_inverse(), "server": server}
	return true


func _fits(parent: String, extent: AABB, ignore: String) -> bool:
	if not nodes[parent].bounds.encloses(extent):
		return false
	for sibling in nodes[parent].children:
		var n: Dictionary = nodes[sibling]
		if sibling != ignore and extent.intersects(n.pose * n.bounds):
			return false
	return true


# Carry descendants with a moving frame, preserving all child-local poses.
func relocate(id: String, parent: String, pose: Transform3D) -> bool:
	if id == root_id or not nodes.has(id) or not nodes.has(parent) or not pose.is_finite():
		return false
	var ancestor := parent
	while ancestor != "":
		if ancestor == id:
			return false
		ancestor = nodes[ancestor].parent
	if not pose.basis.is_equal_approx(pose.basis.orthonormalized()) or not _fits(parent, pose * nodes[id].bounds, id):
		return false
	nodes[nodes[id].parent].children.erase(id)
	nodes[parent].children.append(id)
	nodes[id].parent = parent
	nodes[id].pose = pose
	var pending := [id]
	while not pending.is_empty():
		var n: Dictionary = nodes[pending.pop_back()]
		n.frame3 = nodes[n.parent].frame3 * n.pose
		n.inverse = n.frame3.affine_inverse()
		pending.append_array(n.children)
	return true


func resolve(point: Vector3) -> String:
	if not nodes.has(root_id) or not point.is_finite() or not nodes[root_id].bounds.has_point(nodes[root_id].inverse * point):
		return ""
	var id := root_id
	while true:
		var next := ""
		for child in nodes[id].children:
			var n: Dictionary = nodes[child]
			if n.bounds.has_point(n.inverse * point):
				next = child
				break
		if next == "":
			break
		id = next
	return id


func remove_leaf(id: String) -> bool:
	if not nodes.has(id) or id == root_id or not nodes[id].children.is_empty():
		return false
	nodes[nodes[id].parent].children.erase(id)
	nodes.erase(id)
	return true


func convert(point: Vector3, source: String, target: String) -> Vector3:
	return nodes[target].inverse * (nodes[source].frame3 * point)
