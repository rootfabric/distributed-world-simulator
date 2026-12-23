extends RefCounted

# The animated first-person eye can lean, crouch or move ahead of the feet.
# Only a bounded offset in the avatar frame travels over the wire. Direction,
# range, obstruction and the target remain server decisions.
const DEFAULT := Vector3(0,1.65,0)


static func valid(mm: Variant) -> bool:
	if not mm is Array:
		return false
	if mm.is_empty():
		return true
	if mm.size() != 3:
		return false
	for v in mm:
		if typeof(v) not in [TYPE_FLOAT,TYPE_INT] or not is_finite(v) or absf(v)>1800 or v!=int(v):
			return false
	return absf(mm[0]) <= 200 and mm[1] >= 950 and mm[2] >= -770 and mm[2] <= 15


static func cast(row: Dictionary, pitch: float, mm: Array, soil, reach: float) -> Dictionary:
	var p = row.position
	var feet := Vector3(p.x,p.y,p.z)
	var axes := Basis.IDENTITY
	if soil != null:
		feet = soil.map.point(p.x,p.y,p.z)
		axes = soil.map.basis(p.x,p.z)
	var facing := axes * Basis(Vector3.UP,float(row.orientation_yaw))
	var ray := -(facing * Basis(Vector3.RIGHT,pitch)).z
	var start := feet + axes * DEFAULT
	var eye := start
	if not mm.is_empty():
		var point := feet + facing * (Vector3(mm[0],mm[1],mm[2])*0.001)
		var delta := point-start
		# Never let the viewpoint skip a wall, a tabletop or terrain.
		if soil == null or (not soil.trace(start,delta.normalized(),delta.length()).is_finite()
				and (not soil.item_line_clear.is_valid() or soil.item_line_clear.call(start,point,""))):
			eye = point
	var offset := eye-start
	# Clip the shifted ray to the original reach sphere.
	var limit := sqrt(reach*reach-offset.slide(ray).length_squared()) - offset.dot(ray)
	return {"eye":eye,"ray":ray,"limit":minf(limit,reach)}
