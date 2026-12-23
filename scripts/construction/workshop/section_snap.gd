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
