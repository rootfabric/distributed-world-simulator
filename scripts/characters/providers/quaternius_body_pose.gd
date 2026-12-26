extends RefCounted

const Visual = preload("res://scripts/characters/providers/grip_visual.gd")
const Grips = preload("res://scripts/characters/grip_profiles.gd")
const Shovel = preload("res://scripts/characters/earth_shovel_motion.gd")
var _visuals := {}
var _active := ""
var _contacts := {}
var _finger_count := 0
const CROUCH_DROP := 0.40
const BLEND_SECONDS := 0.18
const FIRST_PERSON_STEADY_FORWARD := 0.35

var skeleton: Skeleton3D
var bones := {}
var lamp
var lean := 0.0
var crouch := 0.0
var pitch := 0.0
var draw_weight := 0.0
var view_offset := Vector3.ZERO
var targets := {}
var _forward := 0.0
var _landing := 0.0
var _airborne := false

func reset() -> void:
	targets = {}
	_forward = 0.0
	_landing = 0.0
	_airborne = false
	pitch = 0.0
	lean = 0.0
	draw_weight = 0.0
	crouch = 0.0
	view_offset = Vector3.ZERO
	for visual in _visuals.values():
		visual.visible = false
	_active = ""
	_contacts.clear()
	if lamp != null:
		lamp.set_lit(false)

func bind(rig: Skeleton3D) -> void:
	skeleton = rig
	bones.clear()
	for index in rig.get_bone_count():
		bones[String(rig.get_bone_name(index))] = index

func advance(delta: float, root: Node3D, airborne: bool, crouched: bool, mount: Callable) -> void:
	if _airborne and not airborne:
		_landing = 0.055
	_airborne = airborne
	_landing = move_toward(_landing, 0.0, delta * 0.31)
	var blend := 1.0 - exp(-delta * 14.0)
	crouch = move_toward(crouch, float(crouched), delta / BLEND_SECONDS)
	lean = lerpf(lean, float(targets.get("lean", 0)), blend)
	pitch = lerpf(pitch, float(targets.get("pitch", 0.0)), blend)
	var lit := bool(targets.get("light", false))
	var key: String = targets.get("grip", "")
	if key.is_empty() and (lit or targets.get("held", false)):
		key = "lamp"
	if key != _active:
		# Never linger in the old owner's hand after an atomic handoff.
		reset_grip()
		if Grips.PROFILES.has(key):
			_active = key
	draw_weight = move_toward(draw_weight, float(not _active.is_empty()), delta / 0.19)
	root.position.y = -CROUCH_DROP * crouch
	if targets.has("kart"):
		root.position.y = 0
		_seated(targets.grips)
		return
	# Applied to the freshly retargeted pose, so additive angles never accumulate.
	_rotate("spine_01", Vector3.BACK, lean * 0.20)
	_rotate("spine_03", Vector3.BACK, lean * 0.17)
	_rotate("neck_01", Vector3.RIGHT, -pitch * 0.52)
	var forward := 0.0
	if targets.get("steady_view", false):
		# Clear the shoulders throughout the run cycle without following
		# the head bone through every idle breath, stride and blend.
		forward = FIRST_PERSON_STEADY_FORWARD
	elif bones.has("Head"):
		var point := root.to_local(skeleton.to_global(_joint("Head")))
		forward = clampf((point.z - 0.045) * 1.2, 0.0, 0.52)
	forward *= 1.0 - crouch * 0.32
	# Clear a fast torso lean quickly, damp the return from each stride.
	_forward = lerpf(_forward, forward, 1.0 - exp(-delta * (42.0 if forward > _forward else 12.0)))
	view_offset = Vector3(-lean * 0.19, -0.69 * crouch - _landing - absf(lean) * 0.032, _forward - (0.115 - crouch * 0.045) * draw_weight)
	view_offset.y += crouch * draw_weight * 0.13
	if _active.is_empty():
		return
	if not _visuals.has(_active):
		var hand: Node3D = mount.call(&"hand_r")
		if hand == null:
			return
		var visual := Visual.build(_active)
		hand.add_child(visual)
		_visuals[_active] = visual
		if _active == "lamp":
			lamp = visual
	if _active == "lamp":
		lamp.set_lit(lit)
	elif _active == "shovel":
		var ms := int(targets.get("shovel_ms", Shovel.CYCLE_MS))
		if ms < Shovel.CYCLE_MS:
			_dig_stance(root, Shovel.stance(ms))
	_solve_grip(_visuals[_active])

# Dip at the knees without moving the camera, the body owner, or the feet.
func _dig_stance(root: Node3D, dig: float) -> void:
	var weight := dig * (1.0 - crouch) * smoothstep(0.9, 1.0, draw_weight)
	if weight <= 0.0 or _airborne or not bones.has_all(["upperarm_r", "upperarm_l"]):
		return
	_rotate("spine_01", Vector3.RIGHT, 0.21 * weight)
	_rotate("neck_01", Vector3.RIGHT, -0.12 * weight)
	if not bones.has_all(["thigh_l", "calf_l", "foot_l", "thigh_r", "calf_r", "foot_r"]):
		return
	var height := (_joint("upperarm_r").y + _joint("upperarm_l").y) * 0.5
	var drop := clampf(height - 1.06, 0.0, CROUCH_DROP) * weight
	root.position.y -= drop
	for side: String in ["r", "l"]:
		var thigh := "thigh_" + side
		var calf := "calf_" + side
		var foot := "foot_" + side
		var saved := skeleton.get_bone_global_pose(bones[foot])
		var axis := (saved.origin - _joint(thigh)).normalized()
		var pole := (_joint(calf) - _joint(thigh)).slide(axis)
		_bend_limb(thigh, calf, foot, saved.origin + Vector3.UP * drop, pole + Vector3.BACK * drop)
		var parent := skeleton.get_bone_global_pose(bones[calf]).basis
		skeleton.set_bone_pose_rotation(bones[foot], (parent.inverse() * saved.basis).get_rotation_quaternion())

func reset_grip() -> void:
	if lamp != null:
		lamp.set_lit(false)
	if _visuals.has(_active):
		_visuals[_active].visible = false
	_active = ""
	draw_weight = 0.0
	_contacts.clear()
	_finger_count = 0

func _joint(bone: String) -> Vector3:
	return skeleton.get_bone_global_pose(bones[bone]).origin

func _rotate(bone: String, axis: Vector3, angle: float) -> void:
	if not bones.has(bone) or absf(angle) < 0.00001:
		return
	var index: int = bones[bone]
	var parent := skeleton.get_bone_global_pose(skeleton.get_bone_parent(index)).basis
	var local_axis := (parent.inverse() * axis).normalized()
	skeleton.set_bone_pose_rotation(index, Quaternion(local_axis, angle) * skeleton.get_bone_pose_rotation(index))

func _align(bone: String, child: String, goal: Vector3) -> void:
	var current := (_joint(child) - _joint(bone)).normalized()
	var turn := Quaternion(current, goal.normalized())
	if turn.get_angle() > 0.0001:
		_rotate(bone, turn.get_axis(), turn.get_angle() * draw_weight)

func _solve_grip(visual: Node3D) -> void:
	var profile: Dictionary = Grips.PROFILES[_active]
	for side in profile.hands:
		for name in ["upperarm", "lowerarm", "hand", "index_01", "pinky_01"]:
			if not bones.has(name + "_" + side):
				visual.visible = false
				return
	var origin := _joint("upperarm_r") + Vector3(0.21, 0, 0)
	if profile.hands.size() > 1:
		origin = (_joint("upperarm_r") + _joint("upperarm_l")) * 0.5
	var offset: Vector3 = profile.carry
	var facing := Basis.IDENTITY
	if _active == "lamp":
		facing = Basis(Vector3.RIGHT, -pitch)
		offset += Vector3(-0.065 * crouch, 0.31 * sin(pitch) - 0.04 * crouch, -0.08 * absf(sin(pitch)))
	elif _active == "shovel":
		var ms := int(targets.get("shovel_ms", Shovel.CYCLE_MS))
		var stroke := Shovel.sample(offset, pitch, ms)
		offset = stroke.origin
		facing = stroke.basis
		var dig := Shovel.thrust(ms)
		if dig > 0.0:
			# Slide both gloves along the wood, keeping the blade rigid.
			var slide := lerpf(0.25, 0.09, crouch) * dig
			profile = profile.duplicate(true)
			for contact in profile.hands.values():
				contact[0].x -= slide
			offset += facing.x * slide
	# Fit the common rigid transform to BOTH reach spheres before solving.
	if profile.hands.size() > 1:
		for side in profile.hands:
			var contact: Array = profile.hands[side]
			var arm := _joint("upperarm_" + side)
			var elbow := _joint("lowerarm_" + side)
			var limit := arm.distance_to(elbow) + elbow.distance_to(_joint("hand_" + side)) - 0.005
			var wrist := origin + offset + facing * _wrist_offset(contact, side) - arm
			if _active == "shovel":
				# Reserve 16 cm of forward reach even at the bottom of a stroke.
				var y := sqrt(maxf(0.0, limit * limit - wrist.x * wrist.x - 0.16 * 0.16))
				offset.y += maxf(0.0, -y - wrist.y)
				wrist.y = maxf(wrist.y, -y)
			var z := sqrt(maxf(0.0, limit * limit - wrist.x * wrist.x - wrist.y * wrist.y))
			offset.z -= maxf(0.0, wrist.z - z)
	var object_pose := Transform3D(facing, origin + offset)
	_finger_count = 0
	for side in profile.hands:
		var contact: Array = profile.hands[side]
		var axis: Vector3 = facing * contact[1]
		var normal: Vector3 = facing * contact[2]
		var reach := axis.cross(normal) * (1.0 if side == "r" else -1.0)
		var radius: float = contact[3]
		var center: Vector3 = object_pose * contact[0]
		var wrist := object_pose * _wrist_offset(contact, side)
		_reach_hand(side, wrist, reach, axis)
		var actual := _joint("hand_" + side)
		_contacts[side] = actual.distance_to(wrist)
		if profile.hands.size() == 1:
			object_pose.origin += actual - wrist
			center += actual - wrist
		_wrap_fingers(side, center, reach, normal, axis, radius)
	var palm := skeleton.get_bone_global_pose(bones.hand_r)
	visual.transform = palm.affine_inverse() * object_pose
	visual.visible = draw_weight >= 0.65

func _wrist_offset(contact: Array, side: String) -> Vector3:
	var across: Vector3 = contact[1]
	var normal: Vector3 = contact[2]
	var length_axis := across.cross(normal) * (1.0 if side == "r" else -1.0)
	return contact[0] - length_axis * 0.098 - normal * (contact[3] + 0.018)

func _bend_limb(base: String, middle: String, end: String, target: Vector3, pole: Vector3) -> void:
	var origin := _joint(base)
	var upper := _joint(middle).distance_to(origin)
	var lower := _joint(end).distance_to(_joint(middle))
	var goal := target - origin
	var reach := clampf(goal.length(), absf(upper - lower) + 0.001, upper + lower - 0.001)
	var axis := goal.normalized()
	var along := (upper * upper - lower * lower + reach * reach) / (2.0 * reach)
	var bend := pole.slide(axis).normalized()
	_align(base, middle, axis * along + bend * sqrt(maxf(0.0, upper * upper - along * along)))
	_align(middle, end, origin + axis * reach - _joint(middle))

func _reach_hand(side: String, target: Vector3, reach_axis: Vector3, handle_axis: Vector3) -> void:
	var arm := "upperarm_" + side
	var forearm := "lowerarm_" + side
	var hand := "hand_" + side
	_bend_limb(arm, forearm, hand, target, Vector3(-0.55 if side == "r" else 0.55, -1, 0))
	# Align the forearm roll before solving the wrist. Otherwise a large
	# correction on just the hand collapses the skinned wrist.
	var long_axis := (_joint(hand) - _joint(forearm)).normalized()
	var across := _joint("index_01_" + side) - _joint("pinky_01_" + side)
	var from_roll := across.slide(long_axis)
	var to_roll := handle_axis.slide(long_axis)
	if from_roll.length() > 0.01 and to_roll.length() > 0.1:
		var twist := from_roll.signed_angle_to(to_roll, long_axis)
		_rotate(forearm, long_axis, twist * draw_weight * 0.72)
	# Two independent axes fix the roll around the wrist as well as its aim.
	var index := _joint("index_01_" + side)
	var little := _joint("pinky_01_" + side)
	var x := ((index + little) * 0.5 - _joint(hand)).normalized()
	var y := (index - little).slide(x).normalized()
	var current := Basis(x, y, x.cross(y))
	var desired := Basis(reach_axis, handle_axis, reach_axis.cross(handle_axis))
	var turn := (desired * current.inverse()).get_rotation_quaternion()
	if turn.w < 0.0:
		turn = -turn
	_rotate(hand, turn.get_axis(), turn.get_angle() * draw_weight)

func _wrap_fingers(side: String, center: Vector3, reach: Vector3, normal: Vector3, axis: Vector3, radius: float) -> void:
	# Traverse chords of the padded cylinder in the handle cross section.
	# Use each actual phalanx length, so narrower handles produce more curl.
	for finger in ["index", "middle", "ring", "pinky", "thumb"]:
		var prefix: String = finger + "_0"
		for segment in range(1, 4):
			var bone := prefix + str(segment) + "_" + side
			var child := prefix + str(segment + 1) + ("_leaf_" if segment == 3 else "_") + side
			if not bones.has_all([bone, child]):
				continue
			var start := _joint(bone)
			var distance := start.distance_to(_joint(child))
			var radial := (start - center).slide(axis)
			var angle := atan2(radial.dot(reach), -radial.dot(normal))
			var step := 2.0 * asin(clampf(0.5 * distance / (radius + 0.012), 0, 0.77))
			var goal := center + axis * (start - center).dot(axis)
			if finger == "thumb":
				angle -= step * 0.78
				goal += axis * (0.015 if segment == 1 else -0.009)
			else:
				angle += step
			goal += (reach * sin(angle) - normal * cos(angle)) * (radius + 0.012)
			_align(bone, child, goal - start)
			if segment == 3:
				_finger_count += 1

func report() -> Dictionary:
	var result := {"crouch": crouch, "lean": lean, "pitch": pitch,
		"held": _visuals.has(_active) and _visuals[_active].is_visible_in_tree(),
		"grip": _active, "wrist_error_m": _contacts.duplicate(), "fingers": _finger_count,
		"light": lamp != null and lamp.beam.is_visible_in_tree()}
	if lamp != null and lamp.is_visible_in_tree():
		var axis: Vector3 = -lamp.beam.global_basis.z
		result["beam_direction"] = [axis.x, axis.y, axis.z]
		result["grip_distance_m"] = lamp.global_position.distance_to(lamp.get_parent().global_position)
	return result


# Solve on the active Quaternius rig, in its own skeleton coordinates.
func _seated(grips: Array) -> void:
	var old := draw_weight
	draw_weight = 1.0
	for side in ["l","r"]:
		var suffix: String = "_"+side
		if bones.has_all(["thigh"+suffix,"calf"+suffix,"foot"+suffix]):
			var hip := _joint("thigh"+suffix)
			_bend_limb("thigh"+suffix,"calf"+suffix,"foot"+suffix,
				hip+Vector3(0,-.20,.61),Vector3.UP)
		var grip = grips[0 if side=="l" else 1]
		if is_instance_valid(grip) and bones.has_all(["upperarm"+suffix,"lowerarm"+suffix,"hand"+suffix]):
			_bend_limb("upperarm"+suffix,"lowerarm"+suffix,"hand"+suffix,
				skeleton.to_local(grip.global_position),Vector3.DOWN)
	draw_weight = old
