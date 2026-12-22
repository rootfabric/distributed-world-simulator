extends RefCounted
## Partition the actual solid intervals of a fragment about a local hit.
## Keep cut planes away from the last few centimetres at either tip.
static func bounds(parts: Array) -> AABB:
	var box: AABB = parts.front()
	for part in parts:
		box = box.merge(part)
	return box


static func bisect(parts: Array,point: Vector3) -> Array:
	var box := bounds(parts)
	var axis := box.size.max_axis_index()
	if box.size[axis]<0.15:
		return []
	var margin := box.size[axis]*0.23
	var cut := clampf(point[axis],box.position[axis]+margin,box.end[axis]-margin)
	var groups := [[],[]]
	for part: AABB in parts:
		if part.position[axis]>=cut-0.00001:
			groups[1].append(part)
		elif part.end[axis]<=cut+0.00001:
			groups[0].append(part)
		else:
			var left := part
			var right := part
			left.size[axis] = cut-part.position[axis]
			right.size[axis] = part.end[axis]-cut
			right.position[axis] = cut
			groups[0].append(left)
			groups[1].append(right)
	return groups


static func partition(parts: Array,point: Vector3,strong: bool) -> Array:
	var groups := bisect(parts,point)
	if not strong:
		return groups
	var result := []
	for group in groups:
		var sub := bisect(group,point)
		if sub.is_empty():
			result.append(group)
		else:
			result.append_array(sub)
	return result
