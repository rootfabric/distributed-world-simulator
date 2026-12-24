extends RefCounted

const Parts = preload("parts.gd")


# Use exact surfaces of the envelopes. For a corner, the new length runs along
# the old depth. Rotating another half turn switches the side of the joint.
static func join(base: Dictionary, source: Dictionary, hit: Vector3, turn: int) -> Vector3:
	var old := Parts.envelope(base)
	var sample := source.duplicate()
	sample.merge({"x":0,"y":0,"z":0,"t":turn},true)
	var item := Parts.envelope(sample)
	var axis := 0 if base.t%2==0 else 2
	var cross_axis := 2-axis
	var point := old.get_center()-item.get_center()
	point.y = old.position.y-item.position.y
	var positive := hit[axis]>=old.get_center()[axis]
	if turn%2==base.t%2:
		point[axis] = old.end[axis]-item.position[axis] if positive else old.position[axis]-item.end[axis]
	else:
		point[axis] = old.end[axis]-item.end[axis] if positive else old.position[axis]-item.position[axis]
		var along := Parts.rotation(turn).x[cross_axis]
		point[cross_axis] = old.end[cross_axis]-item.position[cross_axis] if along>0 else old.position[cross_axis]-item.end[cross_axis]
	return (point*100).round()


static func grid(at: Vector3, origin: Vector3, turn: int, step: int) -> Vector3:
	var basis := Parts.rotation(turn)
	var local := basis.transposed()*(at*100-origin)
	return (origin+basis*local.snapped(Vector3.ONE*step)).round()


# Place the root's actual rotated envelope on a bearing plane. Snap only the
# two tangential coordinates, never the depth of a wall to the player's grid.
static func mount(root: Dictionary,at: Vector3,normal: Vector3,face: AABB,supports: Array,origin: Vector3,step: int) -> Vector3:
	var item := Parts.envelope(root)
	var axis := normal.abs().max_axis_index()
	var side := normal[axis]
	var point := ((at-item.get_center())*100-origin).snapped(Vector3.ONE*step)+origin
	# The projected face must still contain the cursor after snapping tiny parts.
	for k in 3:
		if k==axis:
			continue
		if point[k]+item.end[k]*100<=face.position[k]*100 or point[k]+item.position[k]*100>=face.end[k]*100:
			point[k] = roundf((at[k]-item.get_center()[k])*100)
	var plane := face.end[axis] if side>0 else face.position[axis]
	var outer := plane
	# A frame, jamb or trim can stand slightly proud of the clicked surface.
	# Rest on that material instead of sinking a wide sign into it.
	for support: AABB in supports:
		var edge := support.end[axis] if side>0 else support.position[axis]
		var gap := (edge-plane)*side
		if gap<=(outer-plane)*side or gap>.21:
			continue
		var overlap := (item.end+point*.01).min(support.end)-(item.position+point*.01).max(support.position)
		if overlap[(axis+1)%3]>.009 and overlap[(axis+2)%3]>.009:
			outer = edge
	var offset := outer-(item.position[axis] if side>0 else item.end[axis])
	point[axis] = side*ceilf(offset*100*side-.00001)
	return point.round()


# Snap the nearest corner, edge midpoint or face centre of the moving footprint.
static func features(point: Vector3, target: AABB, item: AABB, normal: Vector3, radius: float) -> Vector3:
	for axis in 3:
		if normal[axis]!=0:
			point[axis] = (target.end[axis]-item.position[axis])*100 if normal[axis]>0 else (target.position[axis]-item.end[axis])*100
			continue
		var best := radius
		var anchor := point[axis]
		for dest in [target.position[axis],target.get_center()[axis],target.end[axis]]:
			for src in [item.position[axis],item.get_center()[axis],item.end[axis]]:
				var offset := roundf((dest-src)*100)
				var gap := absf(offset-point[axis])
				if gap<best:
					best = gap
					anchor = offset
		point[axis] = anchor
	return point.round()
