class_name QuaterniusAvatarAdapter
extends "res://scripts/characters/avatar/avatar_presenter.gd"

const QuaterniusEngine = preload(
	"res://scripts/characters/providers/quaternius_avatar_engine.gd"
)

var _engine
var _last_action_sequence := -1

func configure(
	definition_value: Dictionary,
	appearance_value: Dictionary,
	is_local_player: bool
) -> Dictionary:
	var base := super.configure(
		definition_value,
		appearance_value,
		is_local_player
	)
	if not bool(base.get("success", false)):
		return base
	_engine = QuaterniusEngine.new()
	_engine.name = "QuaterniusAvatarEngine"
	add_child(_engine)
	var options: Dictionary = definition.get(
		"provider_options",
		{}
	).duplicate(true)
	var setup_result: Dictionary = _engine.setup(options)
	if not bool(setup_result.get("success", false)):
		return setup_result
	_apply_first_person_visibility()
	return Contract.success(create_report())

func apply_motion_state(state: Dictionary) -> Dictionary:
	var base := super.apply_motion_state(state)
	if not bool(base.get("success", false)):
		return base
	var velocity_data: Dictionary = state.get("velocity", {})
	var velocity := Vector3(
		float(velocity_data.get("x", 0.0)),
		float(velocity_data.get("y", 0.0)),
		float(velocity_data.get("z", 0.0))
	)
	var yaw := float(state.get("facing_yaw", 0.0))
	var facing := Vector3(sin(yaw), 0.0, cos(yaw))
	return _engine.apply_motion(velocity, Vector3.UP, facing, bool(state.get("grounded", true)))

func set_body_pose(pose: Dictionary) -> void:
	_engine.set_body_pose(pose)

func reset_body_pose() -> void:
	_engine.body_pose.reset()

func view_offset() -> Vector3:
	return _engine.body_pose.view_offset

func apply_action_state(state: Dictionary) -> Dictionary:
	var base := super.apply_action_state(state)
	if bool(base.get("success", false)):
		_last_action_sequence = int(
			state.get("action_sequence", _last_action_sequence)
		)
	return base

func set_first_person_mode(enabled: bool) -> void:
	super.set_first_person_mode(enabled)
	_apply_first_person_visibility()

func get_socket(socket_id: StringName) -> Node3D:
	var sockets: Dictionary = definition.get("sockets", {})
	if _engine == null or not sockets.has(socket_id):
		return null
	return _engine.get_bone_socket(StringName(sockets[socket_id]))

func _apply_first_person_visibility() -> void:
	if _engine == null:
		return
	_engine.set_head_suppressed(first_person_mode)
	_set_visual_visibility(_engine, false, _engine.has_first_person_body_mesh())

func _set_visual_visibility(
	node: Node,
	inherited_head: bool,
	preserve_head_shadow: bool
) -> void:
	var token := String(node.name).to_lower()
	var head_branch := (
		inherited_head
		or token.contains("head")
		or token.contains("hair")
		or token.contains("face")
		or token.contains("eye")
		or token.contains("visor")
	)
	if node is GeometryInstance3D and head_branch:
		var geometry := node as GeometryInstance3D
		if preserve_head_shadow:
			geometry.visible = true
			geometry.cast_shadow = (
				GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
				if first_person_mode
				else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
			)
		else:
			geometry.visible = not first_person_mode
	for child in node.get_children():
		_set_visual_visibility(child, head_branch, preserve_head_shadow)

func create_visual_observation() -> Dictionary:
	return _engine.create_visual_observation() if _engine != null else {}


func create_report() -> Dictionary:
	var report := super.create_report()
	report["schema"] = "planet_simulator.quaternius_avatar_adapter.v1"
	report["engine"] = _engine.create_report() if _engine != null else {}
	report["action_sequence"] = _last_action_sequence
	return report
