extends RefCounted
## Resolve an M4 release point against the same body-fixed CSG as footsteps.
## Y is relative to the natural surface. Probe from this floor, never from
## sea level: there may be another cavern separated by a solid ceiling.
const Movement = preload("res://scripts/runtime/networked_gameplay/services/player_movement_service.gd")


const Moon = preload("res://scripts/world/moon_range/site.gd")


static func soil_at(x: float):
	return Movement.moon_floor if Moon.contains(x) else Movement.earth_floor


# X/Z are angular addresses on the wire. Reach, launch and aim use real
# metres in the actor's tangent frame, including across longitude seams.
static func release_pose(eye: Vector3, pose: Transform3D) -> Transform3D:
	var map = soil_at(eye.x).map
	var axes: Basis = map.basis(eye.x,eye.z)
	var start: Vector3 = map.point(eye.x,eye.y,eye.z)
	var p: Vector3 = map.inverse(start + axes * (pose.origin - eye))
	var rotation: Basis = map.basis(p.x,p.z).transposed() * axes * pose.basis
	return Transform3D(rotation.orthonormalized(),p)


# The same release is hashed by M4 and persisted after a JSON network hop.
# Quantise once, then retain the number read identically by both JSON codecs.
static func release_dto(pose: Transform3D) -> Dictionary:
	var dto := Movement.StateCodec.create_transform_dto(pose)
	for field in ["position_m","rotation_xyzw"]:
		var numbers: Array = dto[field]
		for i in numbers.size():
			var value := snappedf(float(numbers[i]),.00001 if field == "position_m" else .00000001)
			for pass_index in 8:
				var wire := float(JSON.parse_string(JSON.stringify(value)))
				var canonical := float(JSON.parse_string(JSON.stringify(wire,"",true,true)))
				if wire == value and canonical == value:
					break
				value = canonical
			numbers[i] = value
	return dto


static func relative_target(eye: Vector3, p: Vector3) -> Vector3:
	var map = soil_at(eye.x).map
	var axes: Basis = map.basis(eye.x,eye.z)
	var start: Vector3 = map.point(eye.x,eye.y,eye.z)
	return axes.transposed() * (map.point(p.x,p.y,p.z) - start)


static func center_y(anchor: Transform3D, bounds: Vector3, releasing := false) -> float:
	var soil = Movement.earth_floor
	var p := anchor.origin
	if soil == null:
		return p.y
	var frame: Basis = soil.map.basis(p.x, p.z)
	var base: Vector3 = soil.map.point(p.x, 0.0, p.z)
	var half := bounds * 0.5
	var y := p.y - half.y
	var start := base + frame.y * y
	if not soil.near(start):
		return half.y if releasing else p.y
	var highest := -INF
	var axes := frame * anchor.basis
	# A level object can bridge a narrow cut. Its underside contacts the
	# first solid sample under the centre or one of its rotated corners.
	for sx in [-1, 0, 1]:
		for sz in [-1, 0, 1]:
			if (sx == 0) != (sz == 0):
				continue
			var sample: Vector3 = start + axes.x * half.x * sx + axes.z * half.z * sz
			var drop := 0.0
			var gap: float = soil.distance(sample)
			if releasing and gap < -0.005:
				return INF
			while gap > 0.001 and y - drop > highest:
				drop += gap
				gap = soil.distance(sample - frame.y * drop)
			highest = maxf(highest, y - drop)
	return snappedf(highest, 0.001) + half.y


static func clear_segment(a: Vector3, b: Vector3, target := "") -> bool:
	if Moon.contains(a.x) != Moon.contains(b.x):
		return false
	var soil = soil_at(a.x)
	if soil == null:
		return false
	var start: Vector3 = soil.map.point(a.x, a.y, a.z)
	var end: Vector3 = soil.map.point(b.x, b.y, b.z)
	if soil.item_line_clear.is_valid() and not soil.item_line_clear.call(start,end,target):
		return false
	var steps := maxi(1, ceili(start.distance_to(end) / 0.08))
	for i in range(1, steps + 1):
		if soil.distance(start.lerp(end, float(i) / steps)) < -0.005:
			return false
	return true
