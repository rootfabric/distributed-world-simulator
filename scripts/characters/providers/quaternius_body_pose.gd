extends RefCounted

const Lamp = preload("res://scripts/characters/providers/hand_lamp.gd")
const CROUCH_DROP := 0.40
const BLEND_SECONDS := 0.18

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
	if lamp != null:
		lamp.visible = false
		lamp.set_lit(false)

func bind(rig: Skeleton3D) -> void:
	skeleton = rig
	for bone in ["spine_01", "spine_03", "neck_01", "Head", "upperarm_r", "lowerarm_r", "hand_r", "middle_01_r"]:
		var index := rig.find_bone(bone)
		if index >= 0:
			bones[bone] = index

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
	var held := lit or bool(targets.get("held", false))
	draw_weight = move_toward(draw_weight, float(held), delta / 0.24)
	root.position.y = -CROUCH_DROP * crouch
	# Applied to the freshly retargeted pose, so additive angles never accumulate.
	_rotate("spine_01", Vector3.BACK, lean * 0.20)
	_rotate("spine_03", Vector3.BACK, lean * 0.17)
	_rotate("neck_01", Vector3.RIGHT, -pitch * 0.52)
	var forward := 0.0
	if bones.has("Head"):
		var point := root.to_local(skeleton.to_global(_joint("Head")))
		forward = clampf((point.z - 0.045) * 1.2, 0.0, 0.52)
	forward *= 1.0 - crouch * 0.32
	# Clear a fast torso lean quickly, damp the return from each stride.
	_forward = lerpf(_forward, forward, 1.0 - exp(-delta * (42.0 if forward > _forward else 12.0)))
	view_offset = Vector3(-lean * 0.19, -0.69 * crouch - _landing - absf(lean) * 0.032, _forward)
	if not bones.has_all(["upperarm_r", "lowerarm_r", "hand_r", "middle_01_r"]):
		return
	if draw_weight > 0.0 and lamp == null:
		var hand: Node3D = mount.call(&"hand_r")
		if hand != null:
			lamp = Lamp.new()
			hand.add_child(lamp)
	if lamp != null:
		lamp.visible = draw_weight > 0.0
		lamp.set_lit(lit)
		if lamp.visible:
			_reach_lamp()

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

func _reach_lamp() -> void:
	# Two-link reach. Clamp the wrist goal before solving the elbow triangle.
	var shoulder := _joint("upperarm_r")
	var elbow := _joint("lowerarm_r")
	var wrist := _joint("hand_r")
	var upper := elbow.distance_to(shoulder)
	var lower := wrist.distance_to(elbow)
	var aim := Vector3(0, sin(pitch), cos(pitch))
	var goal := Vector3(-0.035 - 0.065 * crouch, 0.135 + 0.32 * aim.y - 0.05 * crouch, 0.48 - 0.08 * absf(aim.y))
	var reach := clampf(goal.length(), absf(upper - lower) + 0.001, upper + lower - 0.001)
	var axis := goal.normalized()
	var along := (upper * upper - lower * lower + reach * reach) / (2.0 * reach)
	var bend := Vector3(-0.55, -1.0, 0).slide(axis).normalized()
	_align("upperarm_r", "lowerarm_r", axis * along + bend * sqrt(maxf(0.0, upper * upper - along * along)))
	_align("lowerarm_r", "hand_r", shoulder + axis * reach - _joint("lowerarm_r"))
	_align("hand_r", "middle_01_r", aim)
	var palm := skeleton.get_bone_global_pose(bones["hand_r"])
	var grip := (_joint("middle_01_r") - palm.origin) * 0.67 + Vector3(0.024, 0.0, 0.0)
	var facing := Basis.looking_at(-aim, Vector3.UP)
	lamp.transform = palm.affine_inverse() * Transform3D(facing, palm.origin + grip)

func report() -> Dictionary:
	var result := {"crouch": crouch, "lean": lean, "pitch": pitch,
		"held": lamp != null and lamp.is_visible_in_tree(),
		"light": lamp != null and lamp.beam.is_visible_in_tree()}
	if lamp != null and lamp.is_visible_in_tree():
		var axis: Vector3 = -lamp.beam.global_basis.z
		result["beam_direction"] = [axis.x, axis.y, axis.z]
		result["grip_distance_m"] = lamp.global_position.distance_to(lamp.get_parent().global_position)
	return result
