extends RefCounted
## Partition the actual solid intervals of a fragment about a local hit.
## Keep cut planes away from the last few centimetres at either tip.
static func bounds(parts: Array) -> AABB:
	var box: AABB = parts.front()
	for part in parts:
		box = box.merge(part)
	return box


static func bisect(parts: Array,point: Vector3,roughness := 0.0) -> Array:
	var box := bounds(parts)
	var axis := box.size.max_axis_index()
	if box.size[axis]<0.15:
		return []
	var margin := box.size[axis]*0.23
	var cut := clampf(point[axis],box.position[axis]+margin,box.end[axis]-margin)
	var groups := [[],[]]
	# One complementary stepped edge on a broad, solid slab. Do not
	# multiply intervals on each subsequent cut of a compound.
	var across := (axis+1)%3
	if box.size[(axis+2)%3]>box.size[across]:
		across = (axis+2)%3
	if roughness>0 and parts.size()==1 and box.size[across]>=0.75:
		var edge := [-0.6,0.3,0.0,1.0,-0.25]
		for k in edge.size():
			var strip := box
			strip.size[across] /= edge.size()
			strip.position[across] += k*strip.size[across]
			var split_at := point
			split_at[axis] = cut+edge[k]*minf(margin*0.5,roughness)
			var pair := bisect([strip],split_at)
			for i in 2:
				groups[i].append_array(pair[i])
		return groups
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


static func partition(parts: Array,point: Vector3,strong: bool,roughness := 0.0) -> Array:
	var groups := bisect(parts,point,roughness)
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
